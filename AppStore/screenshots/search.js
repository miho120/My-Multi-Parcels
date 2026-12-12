#!/usr/bin/env node
// Grafika wyszukiwarki App Store, 1920 × 1280. Renderuje właściwy komunikat o paczce
// z planszy przypomnień i sprawdza jego położenie po przetłumaczeniu (bezpieczny obszar Apple).
// npm install --no-save playwright sharp && npx playwright install chromium
// Font Open Sans. node AppStore/screenshots/search.js [--lang pl,en] [--out katalog]
'use strict';

const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');
const sharp = require('sharp');
const { context } = require('./compose');
const { SLIDES } = require('./screens');
const locales = ['pl', 'en', 'uk', 'cs', 'sk', 'de', 'fr', 'es', 'it', 'pt', 'nl', 'sv', 'da', 'fi', 'el', 'hu', 'ro', 'hr', 'sl'];
const viewport = { width: 1920, height: 1280 };

// Makieta miasta o zmierzchu. Każda wyspa mieści budynki i drzewa, a między nimi biegną ulice.
function town() {
  const tile = 'M-305 -14 L-28 -154 Q0 -168 28 -154 L305 -14 Q333 0 305 14 L28 154 Q0 168 -28 154 L-305 14 Q-333 0 -305 -14';
  const blocks = [];
  for (let r = 0; r <= 8; r++) {
    for (let col = -1; col <= 3; col++) {
      const x = 170 + col * 760 + (r % 2) * 380;
      const y = -120 + r * 190;
      if (x < -340 || x > 2260) continue;
      const kind = (r * 7 + col + 4) % 4;
      const trees = [
        [[-183, 20], [-120, 45], [155, 12], [215, -10], [38, 89]],
        [[-200, -2], [15, 58], [-47, 76], [-91, 56], [188, 21]],
        [[-170, 1], [-93, 34], [17, 91], [98, 68], [208, 0]],
        [[-172, 12], [-125, 45], [86, 62], [155, 31], [212, -4]],
      ][kind];
      const houses = [[[-40, -2]], [[-65, 0], [88, -3]], [[36, -4]], [[-14, -5]]][kind];
      const shapes = [
        ...houses.map(([a, b]) => [b, `<use href="#home" transform="translate(${a} ${b}) scale(${kind === 1 ? .81 : 1.14})"/>`]),
        ...trees.map(([a, b], i) => [b, `<use href="#tree" transform="translate(${a} ${b}) scale(${.68 + ((i + kind) % 4) * .14})"/>`]),
      ].sort(([a], [b]) => a - b).map(([, shape]) => shape).join('');
      blocks.push(`<g transform="translate(${x} ${y})">
        <path d="${tile}" transform="translate(0 11)" fill="#474bb2"/>
        <path d="${tile}" fill="#9ea8ff" stroke="#c6ccff" stroke-width="3"/>
        <path d="${tile}" transform="scale(.89)" fill="${kind === 1 ? '#8189e7' : '#797fe0'}"/>
        ${shapes}</g>`);
    }
  }
  return blocks.join('');
}

function map() {
  return `<svg class="map" xmlns="http://www.w3.org/2000/svg" width="1920" height="1280" viewBox="0 0 1920 1280">
    <defs>
      <linearGradient id="sky" x2="0.85" y2="1">
        <stop stop-color="#aa92ff"/><stop offset=".46" stop-color="#7572ef"/><stop offset="1" stop-color="#4f56cf"/>
      </linearGradient>
      <linearGradient id="tape" x2=".8" y2="1">
        <stop stop-color="#fff5c3"/><stop offset="1" stop-color="#ffdc90"/>
      </linearGradient>
      <linearGradient id="gold" x2=".4" y2="1">
        <stop stop-color="#ffcd3f"/><stop offset="1" stop-color="#ff9b0e"/>
      </linearGradient>
      <linearGradient id="light" x2="0" y2="1">
        <stop stop-color="#fff"/><stop offset="1" stop-color="#e0e8ff"/>
      </linearGradient>
      <radialGradient id="leaves" cx=".28" cy=".2" r=".8">
        <stop stop-color="#cfd2ff"/><stop offset=".67" stop-color="#9393ed"/><stop offset="1" stop-color="#6565c7"/>
      </radialGradient>
      <filter id="halo" x="-60%" y="-60%" width="220%" height="220%"><feGaussianBlur stdDeviation="15"/></filter>
      <g id="tree">
        <ellipse rx="39" ry="15" cx="9" cy="0" fill="#4041aa" opacity=".4"/>
        <path d="M0 -4V-59" stroke="#3b3789" stroke-width="10" stroke-linecap="round"/>
        <ellipse rx="34" ry="40" cy="-61" fill="url(#leaves)"/>
      </g>
      <g id="home">
        <path d="M-65 -6L16 -48 97 -6 15 34Z" fill="#4a44af" opacity=".65"/>
        <path d="M-69 -78L0 -43V24L-69 -11Z" fill="#e1dcff"/>
        <path d="M0 -43L69 -78V-11L0 24Z" fill="#635dbb"/>
        <path d="M-69 -78L0 -43 69 -78 0 -113Z" fill="#c1c5ff"/>
        <path d="M-78 -81L-41 -140 39 -100 0 -42Z" fill="#7772dd" stroke="#9c9bed" stroke-width="3"/>
        <path d="M-41 -140L36 -101 77 -79 0 -117Z" fill="#c1c5ff"/>
        <path d="M0 -42L39 -100 77 -79 0 -41Z" fill="#aca6f6"/>
        <path d="M-78 -82L0 -42 78 -82" fill="none" stroke="#5752ac" stroke-width="7" stroke-linejoin="round"/>
        <path d="M-69 -89L7 -52M-60 -103L16 -66M-51 -117L25 -80M-42 -131L34 -94" stroke="#8580df" stroke-width="3"/>
        <path d="M-57 -56L-43 -49V-27L-57 -34ZM-27 -41L-13 -34V-11L-27 -18ZM14 -30L28 -37V-14L14 -7Z" fill="#ffdb8d"/>
        <path d="M42 3V-32L58 -40V-5Z" fill="#443d9b"/>
      </g>
      <path id="route" d="M335 1024 C494 1123 668 1190 802 1080 C933 969 492 957 260 762 C49 584 209 419 407 353 C582 295 721 88 918 173 C1116 261 874 357 1183 372 S1445 434 1617 379"/>
    </defs>
    <rect width="1920" height="1280" fill="url(#sky)"/>
    <g opacity=".63">${town()}</g>
    <rect width="1920" height="1280" fill="#5152d4" opacity=".2"/>
    <g fill="none" stroke-linecap="round">
      <use href="#route" stroke="#6b6bff" stroke-width="55" filter="url(#halo)"/>
      <use href="#route" stroke="#93e9ff" stroke-width="32" stroke-dasharray="2 42" filter="url(#halo)"/>
      <use href="#route" stroke="#d4ffff" stroke-width="17" stroke-dasharray="2 42"/>
    </g>
    <g transform="translate(1617 379)">
      <ellipse rx="175" ry="76" fill="#92dfff" opacity=".27"/>
      <ellipse rx="137" ry="60" stroke="white" stroke-width="4" fill="none" opacity=".46"/>
      <ellipse rx="88" ry="39" fill="white" opacity=".25"/>
      <ellipse rx="47" ry="17" fill="#3c4198" opacity=".68" filter="url(#halo)"/>
      <path d="M0 0C0 0 -94 -90 -94 -165A94 94 0 0 1 94 -165C94 -90 0 0 0 0" fill="#444aab" transform="translate(12 17)" filter="url(#halo)"/>
      <path d="M0 0C0 0 -94 -90 -94 -165A94 94 0 0 1 94 -165C94 -90 0 0 0 0" fill="url(#light)" stroke="#fff" stroke-width="4"/>
      <circle cy="-165" r="44" fill="#695bea"/>
      <circle cx="71" cy="-237" r="30" fill="url(#gold)" stroke="#fff" stroke-width="6"/>
    </g>
    <g transform="translate(307 1044)" stroke-linejoin="round">
      <ellipse rx="166" ry="72" fill="#3d3287" opacity=".77" filter="url(#halo)"/>
      <path d="M-134 -49L0 -121 134 -49 0 23Z" fill="#493593" opacity=".6" transform="translate(10 5)"/>
      <path d="M-131 -192L0 -122V26L-131 -44Z" fill="url(#gold)" stroke="#ffc549" stroke-width="9"/>
      <path d="M0 -122L131 -192V-44L0 26Z" fill="#ed8513" stroke="#ed8513" stroke-width="9"/>
      <path d="M-131 -192L0 -262 131 -192 0 -122Z" fill="#ffcd42" stroke="#ffe182" stroke-width="8"/>
      <path d="M-86 -168L45 -238 85 -217 -46 -147Z" fill="#fff1bc"/>
      <path d="M-86 -168L-46 -147V-92L-65 -118 -86 -114Z" fill="url(#tape)"/>
      <path d="M-108 -87L-66 -65M-108 -74L-79 -59" stroke="#e3810b" stroke-width="6" stroke-linecap="round"/>
    </g>
  </svg>`;
}

const css = `
  * { box-sizing: border-box; margin: 0 }
  body { display: grid; place-items: center; width: 1920px; height: 1280px; background: #666edf;
    color: #141831; font: 500 54px/1.26 'Open Sans', sans-serif; letter-spacing: -1px; }
  .map { position: absolute; inset: 0 }
  .notif { position: relative; display: flex; align-items: center; width: 1060px;
    min-height: 420px; gap: 34px; padding: 45px 47px; border: 4px solid #fff; border-radius: 95px;
    background: linear-gradient(150deg,#fffffffc,#eff1ffef); backdrop-filter: blur(35px);
    box-shadow: 0 38px 80px #29208b69, 0 6px 12px #23156d29, inset 0 0 8px white; }
  .ic { flex: 0 0 160px; height: 160px; overflow: hidden; border-radius: 38px;
    box-shadow: 0 7px 20px #443ead35, 0 2px 3px #35369e2b; }
  .ic svg { width: 100%; height: 100%; display: block }
  .tx { flex: 1; min-width: 0 }
  .top { display: flex; align-items: baseline; gap: 24px; margin-bottom: 14px }
  .top b { font-size: 64px; line-height: 1.1; font-weight: 700; letter-spacing: -2px; text-wrap: balance }
  .top span { flex: none; font-size: 38px; color: #686a80 }
  .tx p { white-space: nowrap; line-height: 1.3; font-size: 49px }
  .tx p:last-child { color: #4a506e; margin-top: 6px; font-size: 45px }
`;

async function render(page, lang, folder) {
  const errors = [];
  const c = context(lang, errors);
  const reminder = SLIDES.find(slide => slide.id === 'reminders').screens.iphone(c);
  if (errors.length) throw Error(errors.join('\n'));
  await page.setContent(`<!doctype html><html lang="${lang}"><meta charset="utf-8"><style>${css}</style>
    <body>${map()}<template>${reminder}</template></body></html>`);
  await page.evaluate(async () => {
    const card = document.querySelector('template').content.querySelector('.notif');
    document.body.append(card);
    await document.fonts.ready;
    const title = card.querySelector('b');
    for (let size = 64; size >= 46; size--) {
      title.style.fontSize = size + 'px';
      if (title.offsetHeight <= size * 2.2 + 1 && title.scrollWidth <= title.clientWidth + 1) break;
    }
    for (const p of card.querySelectorAll('p')) {
      for (let size = parseInt(getComputedStyle(p).fontSize); size >= 33 && p.scrollWidth > p.clientWidth; size--) {
        p.style.fontSize = size + 'px';
      }
      if (p.scrollWidth > p.clientWidth + 1) throw Error('Tekst za długi: ' + p.textContent);
    }
    const bounds = card.getBoundingClientRect();
    if (bounds.left < 418 || bounds.right > 1502 || bounds.top < 383 || bounds.bottom > 897) {
      throw Error('Treść poza bezpiecznym obszarem Apple');
    }
  });
  // Ogranicz liczbę odcieni w ilustracji. Apple otrzymuje zwykły RGB, bez palety i przezroczystości.
  const render = await page.screenshot({ type: 'png' });
  const compact = await sharp(render).png({ palette: true, colours: 256, dither: 0, effort: 5 }).toBuffer();
  const image = await sharp(compact).removeAlpha().png({ compressionLevel: 9 }).toBuffer();
  if (image[25] !== 2) throw Error('Oczekiwano obrazu RGB');
  fs.writeFileSync(path.join(folder, lang + '.png'), image);
  console.log(`${lang}: ${image.length} B`);
}

async function main() {
  const args = process.argv.slice(2);
  const option = key => args.includes(key) ? args[args.indexOf(key) + 1] : '';
  const folder = option('--out') || path.resolve(__dirname, '../product/search');
  const langs = option('--lang') ? option('--lang').split(',') : locales;
  if (langs.some(lang => !locales.includes(lang))) throw Error('Nieznana lokalizacja');
  fs.mkdirSync(folder, { recursive: true });
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ viewport, deviceScaleFactor: 1 });
    for (const lang of langs) await render(page, lang, folder);
  } finally {
    await browser.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
