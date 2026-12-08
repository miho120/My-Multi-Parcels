// Renderuje SVG do PNG w Chromium. Użycie: node render.js <svg> <png> <szerokość> <wysokość> [tło]
const { chromium } = require('playwright');
const fs = require('fs');
(async () => {
  const [svgPath, pngPath, width, height, background] = process.argv.slice(2);
  const svg = fs.readFileSync(svgPath, 'utf8');
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: Number(width), height: Number(height) }, deviceScaleFactor: 1 });
  const data = 'data:image/svg+xml;base64,' + Buffer.from(svg).toString('base64');
  await page.setContent(`<html><body style="margin:0;background:${background || 'transparent'}"><img src="${data}" style="display:block;width:${width}px;height:${height}px;object-fit:contain"></body></html>`);
  await page.waitForTimeout(200);
  await page.screenshot({ path: pngPath, omitBackground: !background });
  await browser.close();
})();
