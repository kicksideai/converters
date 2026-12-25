// SPDX-License-Identifier: LicenseRef-KickSide-Community-1.0
// Validates that every publishable module in .github/modules.json declares
// `readme: file://README.md` on its ns.definition and ships a non-empty,
// user-facing README inside its src/ definition directory (where `wippy publish`
// loads file:// references). Zero third-party npm dependencies.
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { dirname, join, posix } from 'node:path'

const MIN_README_CHARS = 80
const DEV_STUB_PATTERNS = [
  { label: 'delegates to package README', re: /See the package README\b/i },
  { label: 'internal source-tree heading', re: /^#\s+.+\bsource\s*$/im },
  { label: 'internal src/_index.yaml shape notes', re: /^##\s+Shape\s*\n+\s*-\s*`src\/_index\.yaml`/im },
]

function stripLeadingComments(markdown) {
  return String(markdown ?? '').replace(/^(?:\s*<!--[\s\S]*?-->\s*)+/, '').trimStart()
}

function unquote(value) {
  const s = String(value ?? '').trim()
  if ((s.startsWith("'") && s.endsWith("'")) || (s.startsWith('"') && s.endsWith('"'))) {
    return s.slice(1, -1)
  }
  return s
}

export function extractNsDefinition(yamlText) {
  const lines = String(yamlText ?? '').replace(/\r\n/g, '\n').split('\n')
  let inEntries = false
  let entryIndent = null
  let block = null
  const blocks = []

  for (const line of lines) {
    if (!inEntries) {
      if (/^entries:\s*$/.test(line)) inEntries = true
      continue
    }
    if (!line.trim() || line.trimStart().startsWith('#')) continue
    const item = line.match(/^(\s*)-\s+(.+)$/)
    if (item && (entryIndent === null || item[1].length === entryIndent)) {
      if (entryIndent === null) entryIndent = item[1].length
      block = [line]
      blocks.push(block)
    } else if (block) {
      block.push(line)
    }
  }

  for (const entryLines of blocks) {
    let kind = ''
    let readme = undefined
    for (const raw of entryLines) {
      const normalized = raw.replace(/^(\s*)-\s+/, (_, sp) => `${sp}  `)
      const indent = normalized.match(/^(\s*)/)[1].length
      if (indent !== (entryIndent ?? 0) + 2) continue
      const kv = normalized.trim().match(/^([A-Za-z0-9_.-]+):\s*(.*)$/)
      if (!kv) continue
      const [, key, rest] = kv
      const val = unquote(rest.replace(/\s+#.*$/, ''))
      if (key === 'kind') kind = val
      else if (key === 'readme') readme = val
    }
    if (kind === 'ns.definition') return { kind, readme }
  }
  return null
}

export function extractSrcDir(wippyYamlText) {
  const lines = String(wippyYamlText ?? '').replace(/\r\n/g, '\n').split('\n')
  let inDirs = false
  for (const line of lines) {
    if (!inDirs) {
      if (/^directories:\s*$/.test(line.trim())) inDirs = true
      continue
    }
    if (!line.trim() || line.trimStart().startsWith('#')) continue
    if (!/^\s/.test(line)) break
    const m = line.match(/^\s+src:\s*(.+)$/)
    if (m) return posix.normalize(unquote(m[1].replace(/\s+#.*$/, '')))
  }
  return 'src'
}

export function validateModuleReadme({ modulePath, definitionFile, readmeDecl, readmeFile, readmeContent }) {
  const findings = []
  const label = `${modulePath} (${definitionFile})`

  if (typeof readmeDecl !== 'string' || !readmeDecl.trim()) {
    findings.push(`${label}: ns.definition is missing readme: file://README.md`)
    return findings
  }
  const trimmedDecl = readmeDecl.trim()
  if (trimmedDecl.includes('..')) {
    findings.push(`${label}: readme "${trimmedDecl}" uses parent traversal, which wippy publish rejects; place the Hub README at ${readmeFile} and set readme: file://README.md`)
    return findings
  }
  if (trimmedDecl !== 'file://README.md') {
    findings.push(`${label}: readme is "${trimmedDecl}", expected "file://README.md"`)
    return findings
  }
  if (readmeContent === null || readmeContent === undefined) {
    findings.push(`${modulePath}: referenced Hub README is missing at ${readmeFile}`)
    return findings
  }

  const trimmed = stripLeadingComments(readmeContent).trim()
  if (trimmed.length < MIN_README_CHARS) {
    findings.push(`${readmeFile}: Hub README is too short (${trimmed.length} chars, minimum ${MIN_README_CHARS})`)
    return findings
  }
  if (!/^#{1,3}\s+\S/m.test(trimmed)) {
    findings.push(`${readmeFile}: Hub README must include a markdown heading`)
  }
  for (const { label: reason, re } of DEV_STUB_PATTERNS) {
    if (re.test(readmeContent)) {
      findings.push(`${readmeFile}: Hub README appears to be internal dev notes (${reason}); ship the user-facing README here`)
    }
  }
  return findings
}

function findIndexFiles(rootDir, relDir) {
  const full = join(rootDir, relDir)
  if (!existsSync(full)) return []
  const found = []
  function visit(dir, relPrefix) {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      if (entry.name === 'node_modules' || entry.name === '.wippy') continue
      const nextRel = relPrefix ? `${relPrefix}/${entry.name}` : entry.name
      const nextFull = join(dir, entry.name)
      if (entry.isDirectory()) visit(nextFull, nextRel)
      else if (entry.name === '_index.yaml') found.push(nextRel)
    }
  }
  visit(full, relDir)
  return found.sort()
}

export function checkRepoModuleReadmes(rootDir) {
  const registry = JSON.parse(readFileSync(join(rootDir, '.github/modules.json'), 'utf8'))
  const modules = Object.values(registry.modules ?? {})
  const findings = []

  for (const mod of modules) {
    const modPath = posix.normalize(mod.path)
    const manifestRel = modPath === '.' ? 'wippy.yaml' : `${modPath}/wippy.yaml`
    const srcRel = extractSrcDir(readFileSync(join(rootDir, manifestRel), 'utf8'))
    const srcRoot = modPath === '.' ? srcRel : posix.join(modPath, srcRel)

    const indexFiles = findIndexFiles(rootDir, srcRoot)
    let defFile = null
    let defEntry = null
    for (const indexFile of indexFiles) {
      const found = extractNsDefinition(readFileSync(join(rootDir, indexFile), 'utf8'))
      if (found) {
        defFile = indexFile
        defEntry = found
        break
      }
    }
    if (!defFile || !defEntry) {
      findings.push(`${modPath}: no ns.definition found under ${srcRoot}`)
      continue
    }

    const readmeFile = posix.join(dirname(defFile).replaceAll('\\', '/'), 'README.md')
    const readmeFull = join(rootDir, readmeFile)
    const readmeContent = existsSync(readmeFull) ? readFileSync(readmeFull, 'utf8') : null
    findings.push(...validateModuleReadme({
      modulePath: modPath,
      definitionFile: defFile,
      readmeDecl: defEntry.readme,
      readmeFile,
      readmeContent,
    }))
  }

  return findings
}
