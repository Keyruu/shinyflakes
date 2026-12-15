import { chromium } from 'playwright'
import { pathToFileURL } from 'node:url'

const [browserPath, site] = process.argv.slice(2)
const browser = await chromium.launch({ executablePath: browserPath })
try {
  const page = await browser.newPage({ viewport: { width: 2600, height: 1440 } })
  await page.goto(pathToFileURL(`${site}/index.html`).href + '#/view/index/')
  const fleet = page.locator('.react-flow__node-view-group', { hasText: /^Shinyflakes/ })
  await fleet.waitFor()

  // The README scales the full diagram down to a single column.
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
  await fleet.screenshot({ path: `${site}/fleet.png`, animations: 'disabled' })
} finally {
  await browser.close()
}
