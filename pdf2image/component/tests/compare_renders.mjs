// SPDX-License-Identifier: MIT
// Compare existing render fixtures between two committed revisions byte for byte.
import { execFileSync, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { appendFileSync, closeSync, mkdirSync, openSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { parseArgs } from 'node:util'

const SNAPSHOT = String.raw`
#[cfg(test)]
mod render_comparison {
    use super::*;

    #[test]
    fn snapshot_existing_renders() {
        let root = std::path::PathBuf::from(std::env::var_os("RENDER_COMPARISON_ROOT").unwrap());
        for fixture in ["pdf", "text_pdf", "sample"] {
            let pdf = load(std::fs::read(root.join(format!("inputs/{fixture}.pdf"))).unwrap()).unwrap();
            for (page, target) in pdf.pages().iter().enumerate() {
                for scale in [1.0, 2.0833333] {
                    for (background, bg_color) in [("white", WHITE), ("transparent", AlphaColor::TRANSPARENT)] {
                        for (format, name) in [(Format::Png, "png"), (Format::Jpeg, "jpeg"), (Format::Webp, "webp")] {
                            let settings = Settings { scale, format, quality: 90, bg_color };
                            let rs = RenderSettings { x_scale: scale, y_scale: scale, bg_color, ..Default::default() };
                            let bytes = encode(render(target, &RenderCache::new(), &font_settings(), &rs), &settings).unwrap();
                            std::fs::write(root.join(format!("renders/{fixture}-{page}-{scale}-{background}.{name}")), bytes).unwrap();
                        }
                    }
                }
            }
        }
    }
}
`

const git = (repo, ...args) => execFileSync('git', ['-C', repo, ...args], { maxBuffer: 1 << 30 })
const digest = (data) => createHash('sha256').update(data).digest('hex')

function snapshot(repo, revision, directory, target) {
  mkdirSync(directory)
  const archive = git(repo, 'archive', revision, 'pdf2image/component', 'pdf2image/src/pdf2image/fixtures.lua')
  execFileSync('tar', ['-xf', '-', '-C', directory], { input: archive })
  const component = join(directory, 'pdf2image/component')
  const inputs = join(directory, 'inputs')
  mkdirSync(inputs)
  mkdirSync(join(directory, 'renders'))
  writeFileSync(join(inputs, 'sample.pdf'), readFileSync(join(component, 'tests/assets/sample.pdf')))
  const lua = readFileSync(join(directory, 'pdf2image/src/pdf2image/fixtures.lua'), 'utf8')
  for (const name of ['pdf', 'text_pdf']) {
    const encoded = lua.match(new RegExp(`\\b${name}\\s*=\\s*base64.decode\\("([^"]+)"\\)`))
    if (!encoded) throw new Error(`Missing fixture: ${name}`)
    if (encoded[1].length % 4 || !/^[A-Za-z0-9+/]*={0,2}$/.test(encoded[1])) throw new Error(`Invalid fixture: ${name}`)
    writeFileSync(join(inputs, `${name}.pdf`), Buffer.from(encoded[1], 'base64'))
  }
  appendFileSync(join(component, 'src/lib.rs'), SNAPSHOT)
  const log = openSync(join(directory, 'cargo.log'), 'w')
  const build = spawnSync('cargo', ['test', '--locked', 'render_comparison::snapshot_existing_renders', '--', '--exact'], {
    cwd: component, env: { ...process.env, CARGO_TARGET_DIR: target, RENDER_COMPARISON_ROOT: directory },
    stdio: ['inherit', log, log],
  })
  closeSync(log)
  if (build.error) throw build.error
  if (build.status !== 0) throw new Error(`cargo test failed; see ${join(directory, 'cargo.log')}`)
  const renders = join(directory, 'renders')
  const outputs = new Map(readdirSync(renders).map((name) => [name, readFileSync(join(renders, name))]))
  if (outputs.size !== 48) throw new Error(`Expected 48 renders, got ${outputs.size}; see ${join(directory, 'cargo.log')}`)
  return outputs
}

const { values } = parseArgs({ options: {
  baseline: { type: 'string', default: 'origin/main' },
  candidate: { type: 'string', default: 'HEAD' },
  // New directory for sources, builds, and report.
  'work-dir': { type: 'string' },
} })
if (!values['work-dir']) throw new Error('--work-dir is required')
const repo = resolve(dirname(fileURLToPath(import.meta.url)), '../../..')
const refs = Object.fromEntries(['baseline', 'candidate']
  .map((name) => [name, git(repo, 'rev-parse', '--verify', `${values[name]}^{commit}`).toString().trim()]))
const root = resolve(values['work-dir'])
mkdirSync(dirname(root), { recursive: true })
mkdirSync(root)
const [baseline, candidate] = Object.entries(refs)
  .map(([name, ref]) => snapshot(repo, ref, join(root, name), join(root, 'target')))
const names = [...baseline.keys()].sort()
if (names.join('\n') !== [...candidate.keys()].sort().join('\n')) throw new Error('Render sets differ')
const rows = names.map((file) => ({
  file, bytes: baseline.get(file).length, sha256: digest(baseline.get(file)),
  candidate_sha256: digest(candidate.get(file)), identical: baseline.get(file).equals(candidate.get(file)),
}))
// The manifest digest covers one canonical text: sorted keys, a space after each separator.
const manifest = `[${rows.map(({ file, bytes, sha256 }) => `{"bytes": ${bytes}, "file": ${JSON.stringify(file)}, "sha256": "${sha256}"}`).join(', ')}]`
const report = {
  revisions: refs, rustc: execFileSync('rustc', ['--version']).toString().trim(),
  scales: [1.0, 2.0833333], backgrounds: ['white', 'transparent'],
  formats: ['png', 'jpeg', 'webp'], jpeg_quality: 90,
  manifest_sha256: digest(manifest), renders: rows,
}
writeFileSync(join(root, 'comparison.json'), JSON.stringify(report, null, 2) + '\n')
if (!rows.every((row) => row.identical)) {
  console.error('Render bytes differ; see comparison.json')
  process.exit(1)
}
console.log(`${rows.length} byte-identical renders; manifest SHA-256 ${report.manifest_sha256}`)
