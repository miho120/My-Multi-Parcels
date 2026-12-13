#!/usr/bin/env node
// Nagłówek 3840 × 1646 i wyszukiwarka App Store 1920 × 1280. Renderuje właściwy komunikat o paczce
// z planszy przypomnień i sprawdza jego położenie po przetłumaczeniu (bezpieczny obszar Apple).
// npm install --no-save playwright && npx playwright install chromium
// Font Open Sans. node store/apple/screenshots/search.js [--lang pl,en] [--header] [--out katalog]
'use strict';

const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');
const { context } = require('./compose');
const { SLIDES } = require('./screens');
const locales = ['pl', 'en', 'uk', 'cs', 'sk', 'de', 'fr', 'es', 'it', 'pt', 'nl', 'sv', 'da', 'fi', 'el', 'hu', 'ro', 'hr', 'sl'];
const viewport = { width: 1920, height: 1280 };

// Jedna trasa z mapy w aplikacji. Znak jest wycięty z tego samego SVG co ikona na iOS.
function brandMark() {
  const icon = fs.readFileSync(path.resolve(__dirname, '../../../tools/assets/icon.svg'), 'utf8');
  const mark = icon.slice(icon.indexOf('<defs>'), icon.indexOf('</svg>'))
    .replace(/<rect [^>]+fill="url\(#mp-bg\)"\/>/, '')
    .replace('fill="#FFFFFF" mask=', 'fill="#535FD5" mask=');
  return `<g transform="translate(1920 655) scale(.69) translate(-502 -507)">${mark}</g>`;
}

// Dwie wielkości tego samego motywu. Na mniejszym ekranie cel trasy zasłania powiadomienie.
function route(header) {
  const box = header ? '0 -110 3840 1646' : '570 -77 2700 1800';
  return `<svg class="map" xmlns="http://www.w3.org/2000/svg" width="100%" height="100%" viewBox="${box}">
    <rect x="0" y="-120" width="3840" height="1950" fill="#F0F1F8"/>
    <g fill="none" stroke="#fff" stroke-width="42" stroke-linejoin="round" opacity=".92">
      <path d="M-100 367H530 Q652 367 739 454 L1166 881 Q1253 968 1375 968 H2545 Q2667 968 2754 881 L3174 461 Q3261 374 3383 374 H3980"/>
      <path d="M-50 1284H456 Q550 1284 617 1217 L1471 363 Q1538 296 1632 296 H2690 Q2784 296 2851 229 L3210 -130"/>
      <path d="M924 -165V248 Q924 325 980 381 L1217 618 M1100 815L2050 1765"/>
      <path d="M2428 -150V1065 Q2428 1160 2495 1227 L3070 1802 M3880 1174H3491 Q3351 1174 3252 1075 L2849 672 Q2750 573 2610 573 H2430"/>
      <path d="M-80 924H462 Q549 924 610 863 L879 594 M2100 1779V1323 Q2100 1203 2220 1203H3230 Q3350 1203 3435 1288L3956 1809"/>
      <path d="M79 -149L492 264 Q559 331 559 426V1260 M1825 -130V294 M3540 -180V1174 M0 1560H850 L1350 1060"/>
    </g>
    <path d="M-50 367H530 Q652 367 739 454 L1166 881 Q1253 968 1375 968 H1920"
      stroke="#5965D9" stroke-width="32" fill="none" stroke-linecap="round"/>
    <path d="M1920 968 H2545 Q2667 968 2754 881 L3174 461 Q3261 374 3383 374 H3920"
      stroke="#B6BBE8" stroke-width="29" fill="none" stroke-linecap="round"/>
    <circle cx="932" cy="647" r="36" fill="#fff" stroke="#5965D9" stroke-width="22"/>
    <circle cx="3040" cy="595" r="36" fill="#fff" stroke="#B6BBE8" stroke-width="22"/>
    ${header ? `<circle cx="1920" cy="968" r="35" fill="#5965D9" stroke="#F0F1F8" stroke-width="17"/>
      ${brandMark()}` : ''}
  </svg>`;
}

async function header(page, folder) {
  await page.setViewportSize({ width: 3840, height: 1646 });
  await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{margin:0}svg{display:block;position:absolute;inset:0}</style>${route(true)}`);
  await page.screenshot({path: path.join(folder, 'header.png')});
  await page.setViewportSize(viewport);
}

const css = `
  * { box-sizing: border-box; margin: 0 }
  body { display: grid; place-items: center; width: 1920px; height: 1280px;
    color: #141622; font: 400 54px/1.26 'Open Sans', sans-serif; letter-spacing: -1.3px; }
  .map { position: absolute; inset: 0 }
  .notif { position: relative; display: flex; align-items: center; width: 1080px;
    min-height: 382px; gap: 38px; padding: 46px 50px; border-radius: 78px;
    background: white; box-shadow: 0 21px 55px #1c245017, 0 4px 14px #1c245008; }
  .ic { flex: 0 0 144px; height: 144px; overflow: hidden; border-radius: 33px }
  .ic svg { width: 100%; height: 100%; display: block }
  .tx { flex: 1; min-width: 0 }
  .top { display: flex; align-items: baseline; gap: 24px; margin-bottom: 14px }
  .top b { font-size: 64px; line-height: 1.1; font-weight: 700; letter-spacing: -2px; text-wrap: balance }
  .top span { flex: none; font-size: 37px; color: #797B8A }
  .tx p { white-space: nowrap; line-height: 1.3; font-size: 48px }
  .tx p:last-child { color: #5D6072; margin-top: 6px; font-size: 44px }
`;

async function render(page, lang, folder) {
  const errors = [];
  const c = context(lang, errors);
  const reminder = SLIDES.find(slide => slide.id === 'reminders').screens.iphone(c);
  if (errors.length) throw Error(errors.join('\n'));
  await page.setContent(`<!doctype html><html lang="${lang}"><meta charset="utf-8"><style>${css}</style>
    <body>${route(false)}<template>${reminder}</template></body></html>`);
  await page.evaluate(async () => {
    const card = document.querySelector('template').content.querySelector('.notif');
    document.body.append(card);
    await document.fonts.ready;
    const title = card.querySelector('b');
    for (let size = 60; size >= 46; size--) {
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
  const image = await page.screenshot({ type: 'png' });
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
    if (!option('--lang') || args.includes('--header')) await header(page, path.dirname(folder));
    for (const lang of langs) await render(page, lang, folder);
  } finally {
    await browser.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
