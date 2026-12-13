#!/usr/bin/env node
// Składa grafiki do App Store: 7 plansz w każdym języku i w trzech formatach:
//   iphone  1320 x 2868  iPhone 6,9 cala                        -> out/<język>/NN-nazwa.png
//   ipad    2064 x 2752  iPad 13 cali                           -> out/<język>/ipad/NN-nazwa.png
//   duo     2853 x 2007  iPhone Duo, ekran wewnętrzny (poziomo) -> out/<język>/duo/NN-nazwa.png
//
//   node store/apple/screenshots/compose.js                  wszystkie języki i formaty
//   node store/apple/screenshots/compose.js --lang pl,en     wybrane języki
//   node store/apple/screenshots/compose.js --slides 1,2     wybrane plansze
//   node store/apple/screenshots/compose.js --format ipad    wybrane formaty
//   node store/apple/screenshots/compose.js --raw <katalog>  prawdziwe zrzuty zamiast makiet
//   node store/apple/screenshots/compose.js --out <katalog>  inne miejsce na wynik
//   node store/apple/screenshots/compose.js --check          tylko sprawdza, czy są wszystkie teksty
//
// Teksty interfejsu pochodzą z tłumaczeń aplikacji (shared/Localization/<język>.json), hasła i nazwy przykładowych
// paczek z store/apple/listing/<język>/captions.json. Z `--raw` ekranem telefonu jest plik
// <katalog>/<język>/<nazwa>.png z ci/ios/screenshots.sh (FULL_SIZE=1 BRAND_LOGOS=0 APP_LANG=<język>);
// gdy pliku nie ma, zostaje makieta. Wynik: PNG bez kanału alfa (wymóg App Store Connect).
'use strict';

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { SLIDES, esc } = require('./screens');

const APPLE = path.resolve(__dirname, '..');
const ROOT = path.resolve(APPLE, '..', '..');
const LOCALIZATION = path.join(ROOT, 'shared', 'Localization');
const LANGS = ['pl', 'en', 'uk', 'cs', 'sk', 'de', 'fr', 'es', 'it', 'pt', 'nl', 'sv', 'da', 'fi', 'el', 'hu', 'ro', 'bg', 'hr', 'sl', 'lt', 'lv', 'et'];

// Formaty plansz. `title` i `text` to największy i najmniejszy rozmiar hasła, `width` — najszerszy wiersz hasła,
// `gap` — odstęp między hasłem a urządzeniem. Prawdziwe zrzuty (`--raw`) wchodzą tylko w ramkę telefonu.
const FORMATS = {
  iphone: { width: 1320, height: 2868, folder: '', title: [116, 76], text: [50, 38], line: 1142, gap: 56 },
  ipad: { width: 2064, height: 2752, folder: 'ipad', title: [150, 104], text: [62, 48], line: 1800, gap: 70 },
  duo: { width: 2853, height: 2007, folder: 'duo', title: [108, 80], text: [50, 40], line: 2500, gap: 48 },
};

function options() {
  const args = process.argv.slice(2);
  const value = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : null; };
  return {
    langs: value('--lang') ? value('--lang').split(',') : null,
    slides: value('--slides') ? value('--slides').split(',').map(Number) : null,
    formats: value('--format') ? value('--format').split(',') : Object.keys(FORMATS),
    raw: value('--raw'),
    out: value('--out') || path.join(APPLE, 'screenshots', 'out'),
    check: args.includes('--check'),
  };
}

function readJSON(file) {
  return JSON.parse(fs.readFileSync(file, 'utf8'));
}

// Kontekst jednego języka: tłumaczenia aplikacji, liczba mnoga i teksty plansz.
function context(lang, problems) {
  const catalog = readJSON(path.join(LOCALIZATION, `${lang}.json`));
  const listing = readJSON(path.join(APPLE, 'listing', lang, 'captions.json'));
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

function page(css, slide, c, index, rawFile, format) {
  const size = FORMATS[format];
  // iPhone Duo ma Touch ID (czytnik w przycisku bocznym), więc hasło o blokadzie mówi o Touch ID.
  const swap = (text) => (format === 'duo' ? text.replace('Face ID', 'Touch ID') : text);
  const caption = { title: swap(c.slides[index].title), text: swap(c.slides[index].text) };
  const screen = rawFile
    ? `<img class="raw" src="data:image/png;base64,${fs.readFileSync(rawFile).toString('base64')}">`
    : slide.screens[format](c);
  const device = format === 'iphone'
    ? `<div class="phone device"><div class="glass">${rawFile ? '' : '<div class="island"></div>'}${screen}</div></div>`
    : `<div class="${format === 'ipad' ? 'tablet' : 'foldable'} device"><div class="glass">${screen}</div></div>`;
  return `<!doctype html><html lang="${c.lang}"><head><meta charset="utf-8"><style>${css}</style>
    <style>html, body { width: ${size.width}px; height: ${size.height}px; }</style></head><body class="f-${format}">
    <div class="canvas">
      <div class="glow g1" style="background:${slide.glow[0]}"></div>
      <div class="glow g2" style="background:${slide.glow[1]}"></div>
      ${ring(slide.turn)}
      <div class="grain"></div>
      <div class="caption"><h1>${glue(caption.title)}</h1><p>${index < 2 ? '<b class="pro">Pro</b>&nbsp;' : ''}${glue(caption.text)}</p></div>
      ${device}
    </div></body></html>`;
}

// Dopasowuje hasło: najwyżej dwa wiersze tytułu i odstęp nad urządzeniem.
async function fitCaption(pageHandle, size) {
  return pageHandle.evaluate((size) => {
    const title = document.querySelector('.caption h1');
    const text = document.querySelector('.caption p');
    const deviceTop = document.querySelector('.device').getBoundingClientRect().top;
    let big = size.title[0];
    const lines = () => Math.round(title.getBoundingClientRect().height / (big * 1.06));
    const widest = () => Math.max(title.scrollWidth, text.scrollWidth);
    const apply = () => { title.style.fontSize = big + 'px'; title.style.letterSpacing = (-big / 40) + 'px'; };
    apply();
    while (big > size.title[1] && (lines() > 2 || widest() > size.line)) { big -= 4; apply(); }
    let small = size.text[0];
    text.style.fontSize = small + 'px';
    while (small > size.text[1] && text.getBoundingClientRect().bottom > deviceTop - size.gap) { small -= 2; text.style.fontSize = small + 'px'; }
    // Gdy hasło nadal zachodzi na urządzenie, ustępuje tytuł.
    while (big > size.title[1] && text.getBoundingClientRect().bottom > deviceTop - size.gap * 0.55) { big -= 4; apply(); }
    return { size: big, small, lines: lines(), fits: text.getBoundingClientRect().bottom <= deviceTop - size.gap * 0.5 };
  }, size);
}

async function main() {
  const opts = options();
  const langs = (opts.langs || LANGS).filter((lang) => {
    const ready = fs.existsSync(path.join(LOCALIZATION, `${lang}.json`)) && fs.existsSync(path.join(APPLE, 'listing', lang, 'captions.json'));
    if (!ready) console.log(`pomijam ${lang}: brak tłumaczeń aplikacji albo tekstów plansz`);
    return ready;
  });
  const problems = [];
  const css = fs.readFileSync(path.join(__dirname, 'slides.css'), 'utf8');
  const { chromium } = require('playwright');
  const browser = await chromium.launch();
  const written = [];
  const formats = opts.formats.filter((format) => {
    if (!FORMATS[format]) problems.push(`nieznany format: ${format}`);
    return Boolean(FORMATS[format]);
  });

  for (const format of formats) {
    const size = FORMATS[format];
    const pageHandle = await browser.newPage({ viewport: { width: size.width, height: size.height }, deviceScaleFactor: 1 });
    for (const lang of langs) {
      const c = context(lang, problems);
      if (!Array.isArray(c.slides) || c.slides.length !== SLIDES.length) {
        problems.push(`${lang}: captions.json ma mieć ${SLIDES.length} plansz`);
        continue;
      }
      const dir = path.join(opts.out, lang, size.folder);
      for (let index = 0; index < SLIDES.length; index++) {
        if (opts.slides && !opts.slides.includes(index + 1)) continue;
        const slide = SLIDES[index];
        const where = `${lang}/${format}: plansza ${index + 1}`;
        const rawFile = format === 'iphone' && opts.raw && slide.raw ? path.join(opts.raw, lang, `${slide.raw}.png`) : null;
        const html = page(css, slide, c, index, rawFile && fs.existsSync(rawFile) ? rawFile : null, format);
        await pageHandle.setContent(html);
        await pageHandle.evaluate(() => document.fonts.ready);
        const fit = await fitCaption(pageHandle, size);
        if (!fit.fits || fit.lines > 2) problems.push(`${where}, hasło nie mieści się (${c.slides[index].title})`);
        // Dłuższe tłumaczenia mają się mieścić również przy zastępczym kroju pisma.
        await pageHandle.evaluate(() => {
          for (const label of document.querySelectorAll('.btn span, .widget .wt, .wrow .t, .row .st')) {
            if (label.scrollWidth <= label.clientWidth + 1) continue;
            const button = label.closest('.btn');
            if (button) button.style.paddingInline = '6px';
            const size = parseFloat(getComputedStyle(label).fontSize);
            const minimum = button ? 12 : 10.5;
            for (let next = size - 0.5; next >= minimum && label.scrollWidth > label.clientWidth + 1; next -= 0.5) {
              label.style.fontSize = next + 'px';
            }
          }
        });
        const clipped = await pageHandle.evaluate(() => [...document.querySelectorAll('.btn span, .tabbar .tab span, .toptabs span, .sheet h3, .lock h3, .props div, .notif .top span, .widget .wd, .widget .wt, .wrow .t, .row .st, .row .title, .fullcode .name')]
          .filter((el) => el.scrollWidth > el.clientWidth + 1 || el.scrollHeight > el.clientHeight + 1).map((el) => el.textContent));
        for (const text of clipped) problems.push(`${where}, tekst ucięty: „${text}”`);
        if (opts.check) continue;
        fs.mkdirSync(dir, { recursive: true });
        const file = path.join(dir, `${String(index + 1).padStart(2, '0')}-${slide.id}.png`);
        await pageHandle.screenshot({ path: file, type: 'png' });
        written.push(file);
      }
      if (!opts.check && !opts.slides) {
        // Po zmianie kolejności plansz w katalogu zostają pliki ze starymi numerami.
        for (const name of fs.existsSync(dir) ? fs.readdirSync(dir) : []) {
          if (/^\d\d-.+\.png$/.test(name) && !written.includes(path.join(dir, name))) fs.unlinkSync(path.join(dir, name));
        }
      }
    }
    await pageHandle.close();
    console.log(`${format}: gotowe (${langs.length} języków)`);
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

module.exports = { context };
if (require.main === module) main().catch((error) => { console.error(error); process.exit(1); });
