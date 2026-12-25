// SPDX-License-Identifier: LicenseRef-KickSide-Community-1.0
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { checkRepoModuleReadmes, validateModuleReadme } from './module-readmes.mjs'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')

test('module README guard rejects missing, traversing, empty, or dev-stub Hub READMEs', () => {
  assert.ok(validateModuleReadme({ modulePath: 'demo', definitionFile: 'demo/src/_index.yaml', readmeDecl: undefined, readmeFile: 'demo/src/README.md', readmeContent: '# Demo\n' + 'x'.repeat(100) }).length > 0)
  assert.ok(validateModuleReadme({ modulePath: 'demo', definitionFile: 'demo/src/_index.yaml', readmeDecl: 'file://../README.md', readmeFile: 'demo/src/README.md', readmeContent: '# Demo\n' + 'x'.repeat(100) }).length > 0)
  assert.ok(validateModuleReadme({ modulePath: 'demo', definitionFile: 'demo/src/_index.yaml', readmeDecl: 'file://README.md', readmeFile: 'demo/src/README.md', readmeContent: null }).length > 0)
  assert.ok(validateModuleReadme({ modulePath: 'demo', definitionFile: 'demo/src/_index.yaml', readmeDecl: 'file://README.md', readmeFile: 'demo/src/README.md', readmeContent: '# Demo source\n\nSee the package README for installation and usage across hosts.' }).length > 0)
  assert.deepEqual(validateModuleReadme({ modulePath: 'demo', definitionFile: 'demo/src/_index.yaml', readmeDecl: 'file://README.md', readmeFile: 'demo/src/README.md', readmeContent: '# kickside/demo\n\nUser-facing overview of what this converter module provides and how to install it.' }), [])
})

test('every published converter module declares and ships a non-empty user-facing Hub README', () => {
  assert.deepEqual(checkRepoModuleReadmes(ROOT), [])
})

test('every converter wippy.yaml declares type: library and excludes harness and lock artifacts', () => {
  for (const mod of ['doc2md', 'html2pdf', 'pdf2image']) {
    const manifest = readFileSync(join(ROOT, mod, 'wippy.yaml'), 'utf8')
    assert.match(manifest, /^type:\s*library\s*$/m, `${mod}/wippy.yaml must declare type: library`)
    for (const pattern of ['"wippy.lock"', '".wippy/**"', '"app:**"', '"app.**:**"']) {
      assert.ok(manifest.includes(pattern), `${mod}/wippy.yaml must exclude ${pattern}`)
    }
    for (const testType of ['test', 'test_helper', 'test_support']) {
      assert.match(manifest, new RegExp(`^\\s*-\\s*${testType}\\s*$`, 'm'), `${mod}/wippy.yaml must exclude_meta type ${testType}`)
    }
  }
})
