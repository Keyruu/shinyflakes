import { chromium } from 'playwright'
import { pathToFileURL } from 'node:url'

const [browserPath, site] = process.argv.slice(2)
const browser = await chromium.launch({ executablePath: browserPath })

async function render(view, filename, anchor) {
  const page = await browser.newPage({ viewport: { width: 2600, height: 1800 } })
  await page.goto(pathToFileURL(`${site}/index.html`).href + `#/view/${view}/`)
  // Fail the build if a stale view link lands on a different diagram.
  await page.locator(`.react-flow__node[data-id="${anchor}"]`).waitFor()

  // Markdown scales the full diagram down to a single column.
  await page.addStyleTag({ content: `
    .react-flow__node button, .react-flow__background { visibility: hidden !important }
    .likec4-element-title { font-size: 25px !important; line-height: 1.15 !important }
    .likec4-element-description, .likec4-element-description p {
      font-size: 19px !important; line-height: 1.2 !important;
      color: white !important; opacity: 1 !important;
    }
    .likec4-compound-title { font-size: 19px !important }
    .likec4-edge-label__text { font-size: 17px !important; white-space: nowrap !important }
    .likec4-edge-label-container > div { max-width: none !important }
  ` })
  await page.evaluate(() => Promise.all([document.fonts.ready, ...Array.from(document.images, img => img.decode())]))
  // Walkthroughs have several groups and sometimes standalone nodes.
  const clip = await page.locator('.react-flow__node').evaluateAll(nodes => {
    const boxes = nodes.map(node => node.getBoundingClientRect())
    const x = Math.floor(Math.min(...boxes.map(box => box.left)))
    const y = Math.floor(Math.min(...boxes.map(box => box.top)))
    const right = Math.ceil(Math.max(...boxes.map(box => box.right)))
    const bottom = Math.ceil(Math.max(...boxes.map(box => box.bottom)))
    return { x, y, width: right - x, height: bottom - y }
  })
  await page.screenshot({ path: `${site}/${filename}.png`, clip, animations: 'disabled' })
  await page.close()
}

try {
  await render('index', 'fleet', 'cloudflare')
  await render('restoreGuide', 'restore', 'restore.verify')
  await render('immichGuide', 'immich', 'walkthrough.stack')
  await render('arrGuide', 'arr-stack', 'arrStack.downloads')
  await render('homeAssistantGuide', 'home-assistant', 'homeAutomation.bridge')
  await render('releaseGuide', 'ci-comin', 'release.push')
  await render('network', 'network', 'networkMap.clients')
  await render('denAspects', 'den-aspects', 'aspectGuide.feature')
  await render('denPipes', 'den-pipes', 'pipeGuide.collect')
  await render('denEntities', 'den-entities', 'entityGuide.registry')
} finally {
  await browser.close()
}
