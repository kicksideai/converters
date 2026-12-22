// SPDX-License-Identifier: MIT
// Generate a synthetic scanned pattern and full-page colorant image overlays.
import { writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

function generate() {
  const objects = ['<< /Type /Catalog /Pages 2 0 R >>', ''].map((body) => Buffer.from(body))
  const add = (body) => objects.push(Buffer.from(body))
  const stream = (attributes, data) => add(Buffer.concat([
    Buffer.from(`<< /Length ${data.length} ${attributes} >>\nstream\n`), Buffer.from(data), Buffer.from('\nendstream'),
  ]))

  const scan = stream('/Type /XObject /Subtype /Image /Width 8 /Height 8 /BitsPerComponent 8 /ColorSpace /DeviceGray',
    Buffer.from(Array.from({ length: 64 }, (_, index) => (Math.floor(index / 8) + index % 8) % 2 ? 255 : 0)))
  const tint = stream('/FunctionType 4 /Domain [0 1 0 1] /Range [0 1]', '{ pop }')
  const separation = (name) => `[/Separation /${name} /DeviceGray << /FunctionType 2 /Domain [0 1] /C0 [0] /C1 [1] /N 1 >>]`
  const spaces = [null, separation('None'), separation('Spot'),
    `[/DeviceN [/None /None] /DeviceGray ${tint} 0 R]`,
    `[/DeviceN [/None /Spot] /DeviceGray ${tint} 0 R]`, '/DeviceGray']
  const kids = []
  const cases = [...spaces.map((space) => [space, false]), ...spaces.slice(1, 5).map((space) => [space, true])]
  for (const [space, inline] of cases) {
    let resources = `/Scan ${scan} 0 R`
    let commands = Buffer.from('q 64 0 0 64 0 0 cm /Scan Do Q')
    let colorResources = ''
    if (space !== null) {
      const samples = Buffer.from(space.startsWith('[/DeviceN') ? [128, 128] : [128])
      if (inline) {
        colorResources = `/ColorSpace << /OverlaySpace ${space} >>`
        commands = Buffer.concat([commands, Buffer.from(' q 64 0 0 64 0 0 cm BI /W 1 /H 1 /BPC 8 /CS /OverlaySpace ID\n'),
          samples, Buffer.from('\nEI Q')])
      } else {
        const overlay = stream(`/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace ${space}`, samples)
        resources += ` /Overlay ${overlay} 0 R`
        commands = Buffer.concat([commands, Buffer.from(' q 64 0 0 64 0 0 cm /Overlay Do Q')])
      }
    }
    const content = stream('', commands)
    const page = add(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Resources << /XObject << ${resources} >> ${colorResources} >> /Contents ${content} 0 R >>`)
    kids.push(`${page} 0 R`)
  }
  objects[1] = Buffer.from(`<< /Type /Pages /Count ${kids.length} /Kids [${kids.join(' ')}] >>`)

  const parts = [Buffer.from('%PDF-1.4\n')]
  const offsets = []
  let length = parts[0].length
  const append = (part) => {
    parts.push(Buffer.from(part))
    length += parts.at(-1).length
  }
  objects.forEach((body, index) => {
    offsets.push(length)
    append(`${index + 1} 0 obj\n`)
    append(body)
    append('\nendobj\n')
  })
  const xref = length
  append(`xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`)
  for (const offset of offsets) append(`${String(offset).padStart(10, '0')} 00000 n \n`)
  append(`trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`)
  return Buffer.concat(parts)
}

writeFileSync(fileURLToPath(new URL('colorant-images.pdf', import.meta.url)), generate())
