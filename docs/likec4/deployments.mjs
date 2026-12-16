import { LikeC4 } from 'likec4'
import { mkdir, writeFile } from 'node:fs/promises'

// Deployment views put unrelated instances in a single row. Keep placement
// independent of traffic: the proxy views already describe those relationships.
const workspace = await LikeC4.fromWorkspace('model')
const model = await workspace.layoutedModel()
const view = structuredClone(model.view('deployments').$layouted)
const menu = structuredClone(model.view('howItWorks').$layouted)
await workspace.dispose()

if (view.edges.length) throw new Error('The deployment grid does not route edges')
const rows = Math.ceil(Math.sqrt(view.nodes.length))
const gap = 20
let left = 0

for (const host of view.nodes.filter(node => !node.parent)) {
  const cards = view.nodes.filter(node => node.parent === host.id)
  const columns = Math.ceil(cards.length / rows)
  const dx = Math.max(...cards.map(card => card.width)) + gap
  const dy = Math.max(...cards.map(card => card.height)) + gap

  host.x = left
  host.y = 0
  host.width = columns * dx + gap
  host.height = Math.ceil(cards.length / columns) * dy + 52
  cards.forEach((card, i) => {
    card.x = left + gap + (i % columns) * dx
    card.y = 52 + Math.floor(i / columns) * dy
  })
  left += host.width + gap
}

view.bounds.width = left - gap
view.bounds.height = Math.max(...view.nodes.map(node => node.y + node.height))
await mkdir('model/.likec4', { recursive: true })
await writeFile('model/.likec4/deployments.likec4.snap', JSON.stringify(view))

// LikeC4 staggers disconnected rows even when they have the same width.
if (menu.edges.length) throw new Error('The guide menu does not route edges')
const groups = menu.nodes.filter(node => !node.parent)
const margin = Math.min(...groups.map(group => group.x))
for (const group of groups) {
  const offset = group.x - margin
  for (const node of menu.nodes) {
    if (node === group || node.parent === group.id) node.x -= offset
  }
}
menu.bounds.width = Math.max(...groups.map(group => group.width)) + 2 * margin
await writeFile('model/.likec4/howItWorks.likec4.snap', JSON.stringify(menu))
