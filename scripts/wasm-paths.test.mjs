// SPDX-License-Identifier: LicenseRef-KickSide-Community-1.0
// A shipped Wasm component names no directory of the machine that built it.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { join, relative, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(fileURLToPath(new URL('..', import.meta.url)))
const modules = readdirSync(root, { withFileTypes: true }).filter((entry) => entry.isDirectory()).map((entry) => entry.name)
const artifacts = modules.flatMap((module) => {
  let files
  try {
    files = readdirSync(join(root, module, 'src'), { recursive: true })
  } catch (error) {
    if (error.code === 'ENOENT') return []
    throw error
  }
  return files.filter((file) => file.endsWith('.wasm')).map((file) => join(root, module, 'src', file))
})

test('the repository ships Wasm components', () => {
  assert.ok(artifacts.length > 0)
})

for (const artifact of artifacts) {
  test(`${relative(root, artifact)} carries no local path`, () => {
    const bytes = readFileSync(artifact).toString('latin1')
    const found = [...bytes.matchAll(/(?:\/home\/|\/Users\/|[A-Za-z]:[\\/]+Users[\\/])[^\0\s"']{0,80}/g)].map((match) => match[0])
    assert.deepEqual([...new Set(found)].slice(0, 5), [])
    assert.ok(!bytes.includes(root), 'the artifact names the checkout it lies in')
  })
}
