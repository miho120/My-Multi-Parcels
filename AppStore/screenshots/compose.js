#!/usr/bin/env node
// Składa grafiki do App Store: 7 plansz 1320 x 2868 (iPhone 6,9 cala) w każdym języku.
//
//   node AppStore/screenshots/compose.js                  wszystkie języki
//   node AppStore/screenshots/compose.js --lang pl,en     wybrane języki
//   node AppStore/screenshots/compose.js --slides 1,2     wybrane plansze
//   node AppStore/screenshots/compose.js --raw <katalog>  prawdziwe zrzuty zamiast makiet
//   node AppStore/screenshots/compose.js --out <katalog>  inne miejsce na wynik
//   node AppStore/screenshots/compose.js --check          tylko sprawdza, czy są wszystkie teksty
//
// Teksty interfejsu pochodzą z tłumaczeń aplikacji (Localization/<język>.json), hasła i nazwy przykładowych
// paczek z AppStore/listing/<język>/captions.json. Z `--raw` ekranem telefonu jest plik
// <katalog>/<język>/<nazwa>.png z ci/screenshots.sh (FULL_SIZE=1 BRAND_LOGOS=0 APP_LANG=<język>);
// gdy pliku nie ma, zostaje makieta. Wynik: PNG bez kanału alfa (wymóg App Store Connect).
'use strict';

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { SLIDES, esc } = require('./screens');

const ROOT = path.resolve(__dirname, '..', '..');
const LANGS = ['pl', 'en', 'uk', 'cs', 'sk', 'de', 'fr', 'es', 'it', 'pt', 'nl', 'sv', 'da', 'fi', 'el', 'hu', 'ro', 'bg', 'hr', 'sl', 'lt', 'lv', 'et'];

function options() {
  const args = process.argv.slice(2);
  const value = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : null; };
  return {
    langs: value('--lang') ? value('--lang').split(',') : null,
    slides: value('--slides') ? value('--slides').split(',').map(Number) : null,
    raw: value('--raw'),
    out: value('--out') || path.join(ROOT, 'AppStore', 'screenshots', 'out'),
    check: args.includes('--check'),
  };
}

function readJSON(file) {
  return JSON.parse(fs.readFileSync(file, 'utf8'));
}

// Kontekst jednego języka: tłumaczenia aplikacji, liczba mnoga i teksty plansz.
function context(lang, problems) {
  const catalog = readJSON(path.join(ROOT, 'Localization', `${lang}.json`));
  const listing = readJSON(path.join(ROOT, 'AppStore', 'listing', lang, 'captions.json'));
  const rules = new Intl.PluralRules(lang);
  const t = (key) => {
    if (lang === 'pl') return catalog.strings[key] || key;
    const value = catalog.strings[key];
    if (!value) { problems.push(`${lang}: brak tłumaczenia „${key}”`); return key; }
    return value;
  };
  const fill = (template, args) => {
    let next = 0;
    return template.replace(/%(?:(\d+)\$)?@/g, (_, index) => args[index ? Number(index) - 1 : next++]);
  };
  return {
    lang,
    t,
    tf: (key, ...args) => fill(t(key), args),
    plural: (id, count) => {
      const forms = (catalog.plurals || {})[id];
      if (!forms) { problems.push(`${lang}: brak liczby mnogiej „${id}”`); return String(count); }
      const form = forms[rules.select(count)] || forms.other || forms.many || Object.values(forms)[0];
      return fill(form, [String(count)]);
    },
    demo: listing.demo,
    slides: listing.slides,
    icon: fs.readFileSync(path.join(ROOT, 'tools', 'assets', 'icon.svg'), 'utf8').replace(/<!--[\s\S]*?-->/g, ''),
  };
}

// Łącznik nie zaczyna wiersza, a jednoliterowe słowo go nie kończy.
function glue(text) {
  return esc(text).replace(/ - /g, '\u00a0- ').replace(/(^| )(\p{L}) /gu, '$1$2\u00a0');
}

function ring(turn) {
  // Motyw z ikony aplikacji: droga paczki w trzech kolorach statusów.
  return `<svg class="ring" viewBox="0 0 1900 1900" style="transform:rotate(${turn}deg)"><g fill="none" stroke-width="64" stroke-linecap="round">
    <path d="M990 262A690 690 0 011070 1628" stroke="#6D77F2"/>
    <path d="M950 1640A690 690 0 01260 940" stroke="#F0B429"/>
    <path d="M268 846A690 690 0 01902 262" stroke="#3DB37A"/></g></svg>`;
}

function page(css, slide, c, index, rawFile) {
  const caption = c.slides[index];
  const screen = rawFile
    ? `<img class="raw" src="data:image/png;base64,${fs.readFileSync(rawFile).toString('base64')}">`
    : slide.screen(c);
  return `<!doctype html><html lang="${c.lang}"><head><meta charset="utf-8"><style>${css}</style></head><body>
    <div class="canvas">
      <div class="glow" style="left:-420px;top:-760px;width:1900px;height:1500px;background:${slide.glow[0]}"></div>
      <div class="glow" style="right:-520px;top:1560px;width:1300px;height:1300px;background:${slide.glow[1]};opacity:.4"></div>
      ${ring(slide.turn)}
      <div class="grain"></div>
      <div class="caption"><h1>${glue(caption.title)}</h1><p>${glue(caption.text)}</p></div>
      <div class="phone"><div class="glass">${rawFile ? '' : '<div class="island"></div>'}${screen}</div></div>
    </div></body></html>`;
}

// Dopasowuje hasło: najwyżej dwa wiersze tytułu i odstęp nad telefonem.
async function fitCaption(pageHandle) {
  return pageHandle.evaluate(() => {
    const title = document.querySelector('.caption h1');
    const text = document.querySelector('.caption p');
    const phoneTop = document.querySelector('.phone').getBoundingClientRect().top;
    let size = 116;
    const lines = () => Math.round(title.getBoundingClientRect().height / (size * 1.06));
    const widest = () => Math.max(title.scrollWidth, text.scrollWidth);
    while (size > 76 && (lines() > 2 || widest() > 1142)) { size -= 4; title.style.fontSize = size + 'px'; title.style.letterSpacing = (-size / 40) + 'px'; }
    let small = 50;
    while (small > 38 && text.getBoundingClientRect().bottom > phoneTop - 56) { small -= 2; text.style.fontSize = small + 'px'; }
    return { size, small, lines: lines(), fits: text.getBoundingClientRect().bottom <= phoneTop - 30 };
  });
}

async function main() {
  const opts = options();
  const langs = (opts.langs || LANGS).filter((lang) => {
    const ready = fs.existsSync(path.join(ROOT, 'Localization', `${lang}.json`)) && fs.existsSync(path.join(ROOT, 'AppStore', 'listing', lang, 'captions.json'));
    if (!ready) console.log(`pomijam ${lang}: brak tłumaczeń aplikacji albo tekstów plansz`);
    return ready;
  });
  const problems = [];
  const css = fs.readFileSync(path.join(__dirname, 'slides.css'), 'utf8');
  const { chromium } = require('playwright');
  const browser = await chromium.launch();
  const pageHandle = await browser.newPage({ viewport: { width: 1320, height: 2868 }, deviceScaleFactor: 1 });
  const written = [];

  for (const lang of langs) {
    const c = context(lang, problems);
    if (!Array.isArray(c.slides) || c.slides.length !== SLIDES.length) {
      problems.push(`${lang}: captions.json ma mieć ${SLIDES.length} plansz`);
      continue;
    }
    for (let index = 0; index < SLIDES.length; index++) {
      if (opts.slides && !opts.slides.includes(index + 1)) continue;
      const slide = SLIDES[index];
      const rawFile = opts.raw && slide.raw ? path.join(opts.raw, lang, `${slide.raw}.png`) : null;
      const html = page(css, slide, c, index, rawFile && fs.existsSync(rawFile) ? rawFile : null);
      await pageHandle.setContent(html);
      await pageHandle.evaluate(() => document.fonts.ready);
      const fit = await fitCaption(pageHandle);
      if (!fit.fits || fit.lines > 2) problems.push(`${lang}: hasło planszy ${index + 1} nie mieści się (${c.slides[index].title})`);
      const clipped = await pageHandle.evaluate(() => [...document.querySelectorAll('.btn span, .tabbar .tab span, .sheet h3, .lock h3, .props div, .notif .top span, .widget .wd, .widget .wt, .wrow .t, .row .st, .row .title')]
        .filter((el) => el.scrollWidth > el.clientWidth + 1 || el.scrollHeight > el.clientHeight + 1).map((el) => el.textContent));
      for (const text of clipped) problems.push(`${lang}: plansza ${index + 1}, tekst ucięty: „${text}”`);
      if (opts.check) continue;
      const dir = path.join(opts.out, lang);
      fs.mkdirSync(dir, { recursive: true });
      const file = path.join(dir, `${String(index + 1).padStart(2, '0')}-${slide.id}.png`);
      await pageHandle.screenshot({ path: file, type: 'png' });
      written.push(file);
    }
    if (!opts.check && !opts.slides) {
      // Po zmianie kolejności plansz w katalogu zostają pliki ze starymi numerami.
      const dir = path.join(opts.out, lang);
      for (const name of fs.existsSync(dir) ? fs.readdirSync(dir) : []) {
        if (/^\d\d-.+\.png$/.test(name) && !written.includes(path.join(dir, name))) fs.unlinkSync(path.join(dir, name));
      }
    }
    console.log(`${lang}: gotowe`);
  }
  await browser.close();

  if (written.length) {
    // App Store Connect odrzuca PNG z kanałem alfa.
    const strip = spawnSync('python3', ['-c', `
import sys
from PIL import Image
for name in sys.argv[1:]:
    image = Image.open(name)
    if image.mode != "RGB":
        image.convert("RGB").save(name, optimize=True)
`, ...written], { stdio: 'inherit' });
    if (strip.status !== 0) problems.push('nie udało się usunąć kanału alfa (potrzebny python3 z Pillow)');
  }
  for (const problem of [...new Set(problems)]) console.log('uwaga: ' + problem);
  console.log(`plansze: ${written.length}, uwagi: ${new Set(problems).size}`);
  process.exit(problems.length && opts.check ? 1 : 0);
}

main().catch((error) => { console.error(error); process.exit(1); });
