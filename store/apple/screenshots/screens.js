// Makiety ekranów aplikacji do grafik w App Store. Teksty interfejsu pochodzą z tłumaczeń aplikacji
// (shared/Localization/<język>.json), przykładowe nazwy paczek z store/apple/listing/<język>/captions.json.
// Wszystkie rysunki (ikony, mapa, ramka) są własne — bez znaków przewoźników i bez ikon systemowych.
'use strict';

const CARRIERS = {
  inpost: { code: 'INP', bg: '#FFCB04', fg: '#1D1D1B', name: 'InPost' },
  dpd: { code: 'DPD', bg: '#DC0032', fg: '#FFFFFF', name: 'DPD' },
  dhl: { code: 'DHL', bg: '#FFCC00', fg: '#D40511', name: 'DHL' },
  orlen: { code: 'ORL', bg: '#D81E04', fg: '#FFFFFF', name: 'ORLEN Paczka' },
  gls: { code: 'GLS', bg: '#061AB1', fg: '#FFFFFF', name: 'GLS' },
  pocztex: { code: 'PX', bg: '#D52B1E', fg: '#FFFFFF', name: 'Pocztex' },
  allegro: { code: 'ALG', bg: '#FF5A00', fg: '#FFFFFF', name: 'Allegro' },
};

const QR_ROWS = ["1111111010101010101111111","1000001000001001001000001","1011101011001111101011101","1011101000100110001011101","1011101010111001101011101","1000001000111110001000001","1111111010101010101111111","0000000001100001100000000","0100101001110001110010101","1000000110011101000101000","1001101111001011001000110","1101010001001101011011010","0000111111100000111100001","0101100001010010010100100","1010111000111100001111000","1000100111000001101001111","1010101110101010111111011","0000000000100100100011101","1111111000101101101011010","1000001000001011100010100","1011101010100010111110110","1011101000001000011010000","1011101001111011000001111","1000001010001110100111010","1111111000011001010000111"];

function esc(text) {
  return String(text).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

function qr() {
  const n = QR_ROWS.length;
  let cells = '';
  QR_ROWS.forEach((row, y) => {
    [...row].forEach((bit, x) => { if (bit === '1') cells += `<rect x="${x}" y="${y}" width="1.03" height="1.03"/>`; });
  });
  return `<svg viewBox="0 0 ${n} ${n}" fill="#0c0c0d" shape-rendering="crispEdges">${cells}</svg>`;
}

const DPD_POINT = 'PL11033';

const stroke = 'fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"';
const ICON = {
  search: `<svg viewBox="0 0 20 20" ${stroke} stroke-width="2.2"><circle cx="8.5" cy="8.5" r="5.5"/><path d="M13 13l4.5 4.5"/></svg>`,
  filter: `<svg viewBox="0 0 20 20" ${stroke} stroke-width="1.8"><path d="M3 6h14M5.5 10h9M8 14h4"/></svg>`,
  plus: `<svg viewBox="0 0 20 20" ${stroke} stroke-width="1.9"><path d="M10 3.5v13M3.5 10h13"/></svg>`,
  back: `<svg viewBox="0 0 20 20" ${stroke} stroke-width="2.1"><path d="M12.5 4L6.5 10l6 6"/></svg>`,
  dots: `<svg viewBox="0 0 20 20" fill="currentColor"><circle cx="4.5" cy="10" r="1.6"/><circle cx="10" cy="10" r="1.6"/><circle cx="15.5" cy="10" r="1.6"/></svg>`,
  chev: `<svg class="chev" viewBox="0 0 12 12" ${stroke} stroke-width="1.6"><path d="M2.5 4.5L6 8l3.5-3.5"/></svg>`,
  x: `<svg viewBox="0 0 12 12" ${stroke} stroke-width="1.8"><path d="M2.5 2.5l7 7M9.5 2.5l-7 7"/></svg>`,
  box: `<svg viewBox="0 0 26 24" fill="currentColor"><path d="M13 2.2l9 4.6-9 4.6-9-4.6z"/><path d="M3.4 8.6l8.7 4.5v9L3.4 17.6z" opacity=".78"/><path d="M22.6 8.6l-8.7 4.5v9l8.7-4.5z" opacity=".56"/></svg>`,
  account: `<svg viewBox="0 0 26 24"><circle cx="13" cy="12" r="10" fill="none" stroke="currentColor" stroke-width="2"/><circle cx="13" cy="9.3" r="3.6" fill="currentColor"/><path d="M6.6 18.7c1.3-2.5 3.6-3.9 6.4-3.9s5.1 1.4 6.4 3.9a9.3 9.3 0 0 1-12.8 0z" fill="currentColor"/></svg>`,
  gear: `<svg viewBox="0 0 26 24"><circle cx="13" cy="12" r="7.6" fill="none" stroke="currentColor" stroke-width="4.4" stroke-dasharray="3.6 2.37"/><circle cx="13" cy="12" r="5.8" fill="none" stroke="currentColor" stroke-width="3.6"/></svg>`,
  pin: `<svg viewBox="0 0 18 18" ${stroke} stroke-width="1.5"><path d="M9 16s5-4.6 5-8.6A5 5 0 004 7.4C4 11.400 9 16 9 16z"/><circle cx="9" cy="7.4" r="1.8"/></svg>`,
  clock: `<svg viewBox="0 0 18 18" ${stroke} stroke-width="1.5"><circle cx="9" cy="9" r="6.6"/><path d="M9 5.2V9l2.6 1.6"/></svg>`,
  qrmini: `<svg viewBox="0 0 18 18" ${stroke} stroke-width="1.6"><rect x="2.5" y="2.5" width="5" height="5" rx="1"/><rect x="10.500" y="2.5" width="5" height="5" rx="1"/><rect x="2.5" y="10.5" width="5" height="5" rx="1"/><path d="M10.500 10.500h2v2M15.5 10.500v0M10.500 15.5h0M15.5 13.5v2h-2"/></svg>`,
  arrow: `<svg viewBox="0 0 18 18" ${stroke} stroke-width="1.7"><path d="M15.5 2.5L8 16l-1.300-5.700L1 9z"/></svg>`,
  pencil: `<svg viewBox="0 0 18 18" ${stroke} stroke-width="1.5"><path d="M3 15l.700-3.200L12.200 3.300a1.400 1.400 0 012 0l.500.500a1.400 1.400 0 010 2L6.200 14.300z"/><path d="M10.800 4.700l2.500 2.500"/></svg>`,
  eyeoff: `<svg viewBox="0 0 18 18" ${stroke} stroke-width="1.5"><path d="M2 9s2.600-4.500 7-4.500S16 9 16 9s-2.600 4.500-7 4.500S2 9 2 9z"/><circle cx="9" cy="9" r="2"/><path d="M3.500 14.500l11-11"/></svg>`,
  sidebar: `<svg viewBox="0 0 20 20" ${stroke} stroke-width="1.7"><rect x="2.500" y="4" width="15" height="12" rx="2.800"/><path d="M7.800 4v12"/></svg>`,
  copy: `<svg viewBox="0 0 18 18" ${stroke} stroke-width="1.5"><rect x="6" y="6" width="9" height="10" rx="2"/><path d="M12 6V4a2 2 0 00-2-2H5a2 2 0 00-2 2v7a2 2 0 002 2h1"/></svg>`,
  send: `<svg viewBox="0 0 18 18" ${stroke} stroke-width="1.7"><path d="M9 11.500V2.500M5.500 5.500L9 2l3.500 3.500M3.500 9.500v4.500a1.500 1.500 0 001.500 1.500h8a1.500 1.500 0 001.500-1.500V9.500"/></svg>`,
  text: `<svg viewBox="0 0 18 18" ${stroke} stroke-width="1.6"><path d="M3 4.500h12a1 1 0 011 1v6a1 1 0 01-1 1H8l-3.500 3v-3H3a1 1 0 01-1-1v-6a1 1 0 011-1z"/></svg>`,
  padlock: `<svg class="padlock" viewBox="0 0 20 20" ${stroke} stroke-width="1.8"><rect x="4" y="9" width="12" height="8.500" rx="2.200"/><path d="M6.800 9V6.500a3.200 3.200 0 016.400 0V9"/></svg>`,
  torch: `<svg viewBox="0 0 20 20" ${stroke} stroke-width="1.6"><path d="M7 2.500h6v2.800l-1.500 2.400V16a1.500 1.500 0 01-3 0V7.700L7 5.300z"/><path d="M10 9.800v1.600"/></svg>`,
  camera: `<svg viewBox="0 0 20 20" ${stroke} stroke-width="1.6"><path d="M3 7a1.500 1.500 0 011.500-1.500h2L7.700 3.800h4.600l1.200 1.700h2A1.500 1.500 0 0117 7v7.500a1.500 1.500 0 01-1.500 1.500h-11A1.500 1.500 0 013 14.500z"/><circle cx="10" cy="10.600" r="2.800"/></svg>`,
  railStatus: `<svg viewBox="0 0 27 30" fill="currentColor"><g transform="translate(-20 -1.3)"><path d="M33.500 2.300c2.600 0 4.900 1 6.600 2.700l-1.300 1.400a7.400 7.400 0 00-10.600 0l-1.300-1.400a9.300 9.300 0 016.600-2.700zm0 3.700c1.500 0 2.900.6 3.900 1.600l-1.300 1.400a3.700 3.700 0 00-5.200 0l-1.300-1.400c1-1 2.400-1.600 3.900-1.600zm0 3.700c.6 0 1.100.2 1.500.6l-1.500 1.700-1.500-1.700c.4-.4.900-.6 1.500-.6z"/></g><g transform="translate(-48 16.500)"><rect x="48.500" y=".500" width="23" height="12" rx="3.600" fill="none" stroke="currentColor" opacity=".4"/><rect x="50.300" y="2.300" width="19.400" height="8.400" rx="2.200"/><path d="M73.300 4.500v4c.9-.3 1.500-1.100 1.500-2s-.6-1.700-1.500-2z" opacity=".45"/></g></svg>`,
  status: `<svg viewBox="0 0 76 13" fill="currentColor"><rect x="0" y="8" width="3.200" height="5" rx=".8"/><rect x="5" y="5.500" width="3.200" height="7.500" rx=".8"/><rect x="10" y="3" width="3.200" height="10" rx=".8"/><rect x="15" y="0" width="3.200" height="13" rx=".8"/><path d="M33.500 2.300c2.600 0 4.900 1 6.600 2.700l-1.300 1.400a7.400 7.400 0 00-10.600 0l-1.300-1.400a9.300 9.300 0 016.600-2.700zm0 3.700c1.500 0 2.900.6 3.900 1.600l-1.300 1.400a3.700 3.700 0 00-5.200 0l-1.300-1.400c1-1 2.400-1.600 3.900-1.600zm0 3.700c.6 0 1.100.2 1.500.6l-1.500 1.700-1.500-1.700c.4-.4.900-.6 1.500-.6z"/><rect x="48.500" y=".500" width="23" height="12" rx="3.600" fill="none" stroke="currentColor" opacity=".4"/><rect x="50.300" y="2.300" width="19.400" height="8.400" rx="2.200"/><path d="M73.300 4.500v4c.9-.3 1.500-1.100 1.500-2s-.6-1.700-1.500-2z" opacity=".45"/></svg>`,
};

// Znaczki statusów (własne): do odbioru, w doręczeniu, w drodze.
const STATUS = {
  ready: `<svg class="dot14" viewBox="0 0 14 14"><circle cx="7" cy="7" r="7" fill="#F0B429"/><path d="M7 3.600v6M4.500 7.300L7 9.800l2.500-2.500" fill="none" stroke="#3a2a00" stroke-width="1.500" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
  delivery: `<svg class="dot14" viewBox="0 0 14 14"><circle cx="7" cy="7" r="6" fill="none" stroke="#535ED6" stroke-width="1.600"/><path d="M7 7V3.200A3.800 3.800 0 113.200 7z" fill="#535ED6"/></svg>`,
  transit: `<svg class="dot14" viewBox="0 0 14 14"><circle cx="7" cy="7" r="6" fill="none" stroke="#535ED6" stroke-width="1.600"/><path d="M7 7V3.200A3.800 3.800 0 0110.800 7z" fill="#535ED6"/></svg>`,
};

function tile(carrier, size) {
  const c = CARRIERS[carrier];
  return `<div class="tile ${size || ''}" style="background:${c.bg};color:${c.fg}">${c.code}</div>`;
}

function statusBar() {
  return `<div class="statusbar"><span class="time">9:41</span>${ICON.status}</div>`;
}

function tabBar(c, active) {
  const tabs = [['parcels', ICON.box, c.t('Paczki'), 2], ['numbers', ICON.account, c.t('Konta'), 0], ['settings', ICON.gear, c.t('Ustawienia'), 0]];
  return `<div class="tabbar">${tabs.map(([id, icon, label, badge]) =>
    `<div class="tab ${id === active ? 'on' : ''}">${icon}${badge ? `<span class="badge">${badge}</span>` : ''}<span>${esc(label)}</span></div>`).join('')}</div>`;
}

function profiles(c) {
  return {
    home: { name: c.t('Prywatny'), color: '#0A84FF', phone: '600 100 200' },
    work: { name: c.t('Firma'), color: '#FF9F0A', phone: '512 345 678' },
    family: { name: c.t('Rodzina'), color: '#30B46C', phone: '698 765 432' },
  };
}

function parcelRow(c, row, selected) {
  const p = profiles(c)[row.profile];
  return `<div class="row${selected ? ' sel' : ''}">${tile(row.carrier)}<div class="main">
    <div class="l1"><span class="title">${esc(row.title)}</span><span class="tag"><i style="background:${p.color}"></i>${esc(p.name)}</span></div>
    <div class="l2">${STATUS[row.status]}<span class="st ${row.warn ? 'warn' : ''}">${esc(row.text)}</span>${row.code ? `<span class="code">${row.code}</span>` : ''}</div>
  </div></div>`;
}

function section(c, status, title, count) {
  return `<div class="section">${STATUS[status]}<span>${esc(title)}</span><span class="count">${count}</span>${ICON.chev}</div>`;
}

function listRows(c) {
  const d = c.demo;
  return {
    ready: [
      { carrier: 'inpost', title: d.shoes, profile: 'home', status: 'ready', text: c.tf('Odbierz dziś do %@', '13:16'), warn: true, code: '731 905' },
      { carrier: 'dpd', title: d.books, profile: 'family', status: 'ready', text: c.tf('Odbierz do jutra, %@', '18:00'), code: '482 913' },
    ],
    delivery: [
      { carrier: 'gls', title: d.catfood, profile: 'home', status: 'delivery', text: c.t('Wydana do doręczenia') },
    ],
    transit: [
      { carrier: 'orlen', title: d.bike, profile: 'work', status: 'transit', text: c.t('W drodze') },
      { carrier: 'dhl', title: d.headphones, profile: 'work', status: 'transit', text: c.t('W drodze') },
      { carrier: 'pocztex', title: d.lamp, profile: 'family', status: 'transit', text: c.t('W drodze') },
      { carrier: 'inpost', title: d.gift, profile: 'home', status: 'transit', text: c.t('W drodze') },
    ],
  };
}

// Treść listy paczek: na telefonie cały ekran, na szerokim ekranie panel boczny (z zaznaczoną paczką).
// `wide` = kolumna boczna widoku dzielonego: system dokłada do jej paska przycisk chowania listy.
function listColumn(c, selected, wide) {
  const rows = listRows(c);
  const row = (r, index) => parcelRow(c, r, selected === index);
  const toggle = wide ? `<div class="round">${ICON.sidebar}</div>` : '';
  return `<div class="navrow"><h2>${esc(c.t('Paczki'))}</h2><div class="btns"><div class="round">${ICON.filter}</div><div class="round">${ICON.plus}</div>${toggle}</div></div>
    <div class="search">${ICON.search}<span>${esc(c.t('Szukaj paczki, nadawcy, numeru'))}</span></div>
    <div class="segments"><div class="on">${esc(c.t('Odbierane'))}<span>7</span></div><div>${esc(c.t('Wysłane'))}<span>2</span></div></div>
    <div class="chips"><div class="on">${esc(c.t('Aktywne'))}</div><div>${esc(c.t('Do odbioru'))}<span>2</span></div><div>${esc(c.t('W drodze'))}<span>5</span></div><div>${esc(c.t('Historia'))}<span>3</span></div></div>
    ${section(c, 'ready', c.t('Do odbioru'), 2)}${rows.ready.map((r, i) => row(r, i)).join('')}
    ${section(c, 'delivery', c.t('W doręczeniu'), 1)}${rows.delivery.map(r => row(r)).join('')}
    ${section(c, 'transit', c.t('W drodze'), 4)}${rows.transit.map(r => row(r)).join('')}`;
}

function listScreen(c, theme) {
  return `<div class="screen ${theme}">${statusBar()}<div class="page">${listColumn(c)}</div>${tabBar(c, 'parcels')}</div>`;
}

function mapDrawing(dark) {
  const land = dark ? '#1d2126' : '#eef0ea', park = dark ? '#1f3328' : '#d5e8cc', water = dark ? '#1c3554' : '#bcd9f3';
  const road = dark ? '#343840' : '#ffffff', block = dark ? '#262a30' : '#e3e5df', route = dark ? '#7C86FA' : '#535ED6';
  return `<svg viewBox="0 0 370 190" preserveAspectRatio="xMidYMid slice">
    <rect width="370" height="190" fill="${land}"/>
    <path d="M250 -10C262 40 300 70 318 120s20 60 30 90h40V-10z" fill="${water}"/>
    <path d="M-10 118c40-16 70-10 96 6s40 40 50 76H-10z" fill="${park}"/>
    <path d="M150 -10h70l-14 52-64 8z" fill="${park}"/>
    <g fill="${block}"><rect x="24" y="22" width="44" height="30" rx="4"/><rect x="82" y="16" width="46" height="34" rx="4"/><rect x="30" y="68" width="60" height="26" rx="4"/><rect x="118" y="82" width="52" height="34" rx="4"/><rect x="188" y="70" width="44" height="40" rx="4"/><rect x="176" y="130" width="62" height="40" rx="4"/></g>
    <g fill="none" stroke="${road}" stroke-linecap="round"><path d="M-10 60L380 44" stroke-width="7"/><path d="M104 -10L112 200" stroke-width="6"/><path d="M-10 122L260 120" stroke-width="5"/><path d="M244 -10L246 200" stroke-width="7"/><path d="M176 -10L180 200" stroke-width="4"/></g>
    <path d="M52 150L108 122 178 121 180 60 214 58" fill="none" stroke="${route}" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/>
    <circle cx="52" cy="150" r="6.500" fill="#fff" stroke="${route}" stroke-width="3.500"/>
    <path d="M214 60s11-10.500 11-19a11 11 0 00-22 0c0 8.500 11 19 11 19z" fill="#F0B429" stroke="#fff" stroke-width="2"/><circle cx="214" cy="41" r="3.600" fill="#3a2a00"/>
  </svg>`;
}

// Części ekranu szczegółów. Telefon i wąska kolumna układają je jedna pod drugą, szeroka kolumna — w dwóch
// kolumnach (jak w aplikacji: po lewej kod i postęp, po prawej mapa i historia).
function detailParts(c, dark) {
  const p = profiles(c).home;
  const deadline = `${c.t('jutro')}, 18:00 (${c.tf('za %@ godz.', '26')})`;
  const today = c.tf('date.short', c.t('śr.'), '9', c.t('gru'));
  const yesterday = c.tf('date.short', c.t('wt.'), '8', c.t('gru'));
  const event = (title, when, place, now) => `<div class="event${now ? ' now' : ''}"><i></i><div><b>${esc(title)}</b><span>${esc(when)}${place ? ` · ${esc(place)}` : ''}</span></div></div>`;
  return {
    header: `<div class="carrierline"><i style="background:#FFCB04"></i>InPost<span>·</span><span>6200 1234 5678 9012 3456 7890</span></div>
    <div class="headline">${tile('inpost', 'big')}<h3>${esc(c.demo.shoes)}</h3></div>
    <div class="props"><div>${STATUS.ready}${esc(c.t('Gotowa do odbioru'))}</div><div><i style="background:${p.color}"></i>${esc(p.name)}</div><div>${esc(c.t('Automat paczkowy'))}</div><div>${esc(c.tf('Rozmiar %@', 'M'))}</div></div>`,
    card: `<div class="card">
      <div class="codebox"><div><div class="label">${esc(c.t('Kod odbioru'))}</div><div class="bigcode">731 905</div></div><div class="qr">${qr()}</div></div>
      <div class="info">${ICON.pin}<div><b>WAW123M</b><span>Marszałkowska 100, 00-026 Warszawa</span><span><em>${esc(c.t('Przy wejściu do pasażu'))}</em></span></div></div>
      <div class="info">${ICON.clock}<div><span>${esc(c.t('Odbierz do'))}</span><b>${esc(deadline)}</b></div></div>
      <div class="buttons"><div class="btn primary">${ICON.qrmini}<span>${esc(c.t('Pokaż kod'))}</span></div><div class="btn">${ICON.arrow}<span>${esc(c.t('Nawiguj'))}</span></div><div class="btn icon">${ICON.copy}</div></div>
    </div>`,
    track: `<div class="track"><div class="done">${esc(c.t('Nadana'))}</div><div class="done">${esc(c.t('W drodze'))}</div><div class="now">${esc(c.t('Do odbioru'))}</div><div>${esc(c.t('Odebrana'))}</div></div>`,
    map: `<div class="maphead"><span>${esc(c.t('Trasa'))}</span><span>WAW123M</span></div>
    <div class="map">${mapDrawing(dark)}</div>`,
    history: `<div class="maphead"><span>${esc(c.t('Historia'))}</span><span>4</span></div>
    <div class="events">
      ${event(c.t('Gotowa do odbioru'), c.tf('date.day.time', today, '07:42'), 'WAW123M', true)}
      ${event(c.t('Wydana do doręczenia'), c.tf('date.day.time', today, '05:10'), 'Warszawa')}
      ${event(c.t('W drodze'), c.tf('date.day.time', yesterday, '21:36'), 'Łódź')}
      ${event(c.t('Nadana'), c.tf('date.day.time', yesterday, '14:05'), 'Poznań')}
    </div>`,
    facts: `<div class="maphead"><span>${esc(c.t('Szczegóły'))}</span></div>
    <div class="facts">
      <div><span>${esc(c.t('Przewoźnik'))}</span><b>InPost</b></div>
      <div><span>${esc(c.t('Numer przesyłki'))}</span><b class="mono">6200 1234 5678 9012 3456 7890</b></div>
      <div><span>${esc(c.t('Numer telefonu'))}</span><b class="mono">${p.phone}</b></div>
    </div>`,
    actions: `<div class="actions"><div>${ICON.send}<span>${esc(c.t('Udostępnij paczkę'))}</span></div><div>${ICON.pencil}<span>${esc(c.t('Zmień nazwę'))}</span></div><div>${ICON.eyeoff}<span>${esc(c.t('Ukryj paczkę'))}</span></div></div>`,
  };
}

function detailBody(c) {
  const d = detailParts(c, false);
  return `<div class="page">
    <div class="navrow"><div class="round">${ICON.back}</div><div class="round">${ICON.dots}</div></div>
    ${d.header}${d.card}${d.track}${d.map}
  </div>`;
}

function detailScreen(c) {
  return `<div class="screen light">${statusBar()}${detailBody(c)}${tabBar(c, 'parcels')}</div>`;
}

function numbersParts(c, wide) {
  const p = profiles(c);
  const sub = (count, sent) => [c.plural('parcels', count), sent ? c.tf('wysłane: %@', String(sent)) : null, c.tf('%@ min temu', '2')].filter(Boolean).join(' · ');
  const account = (carrier, count, sent) => `<div class="account">${tile(carrier, 'big')}<div><b>${CARRIERS[carrier].name}</b><span>${esc(sub(count, sent))}</span></div></div>`;
  const head = (profile) => `<div class="profile"><i style="background:${profile.color}"></i><div><b>${esc(profile.name)}</b><span class="phone-no">${profile.phone}</span></div><div class="switch"></div></div>`;
  const add = `<div class="addrow">${ICON.plus}<span>${esc(c.t('Dodaj przewoźnika'))}</span></div>`;
  return {
    title: `<div class="navrow"><h2>${esc(c.t('Konta'))}</h2><div class="btns"><div class="round">${ICON.plus}</div></div></div>`,
    // Szeroki ekran mieści więcej wierszy, więc każdy numer ma o jedno konto więcej.
    list: wide
      ? `${head(p.home)}${account('allegro', 1)}${account('dpd', 1)}${account('gls', 2, 1)}${account('inpost', 3, 1)}${add}
    ${head(p.work)}${account('dhl', 1)}${account('gls', 1)}${account('inpost', 2)}${account('orlen', 1)}${add}
    ${head(p.family)}${account('dpd', 1)}${account('inpost', 1)}${account('pocztex', 1)}${add}`
      : `${head(p.home)}${account('allegro', 1)}${account('gls', 2, 1)}${account('inpost', 3, 1)}${add}
    ${head(p.work)}${account('dhl', 1)}${account('inpost', 2)}${account('orlen', 1)}${add}
    ${head(p.family)}${account('dpd', 1)}${account('pocztex', 1)}`,
  };
}

function numbersScreen(c) {
  const n = numbersParts(c, false);
  return `<div class="screen light">${statusBar()}<div class="page">${n.title}${n.list}</div>${tabBar(c, 'numbers')}</div>`;
}

function widgetsScreen(c) {
  const rows = listRows(c);
  const wrow = (r) => `<div class="wrow">${tile(r.carrier, 'small')}<span class="t">${esc(r.title)}</span><span class="d">${esc(r.text)}</span></div>`;
  const blank = '<div class="app"><div class="ic"></div></div>';
  return `<div class="screen dark"><div class="home">${statusBar()}
    <div class="widgets">
      <div class="widget"><div class="wl">${STATUS.ready}<span>${esc(c.t('Do odbioru'))}</span></div><div class="num">2</div>
        <div class="wt">${esc(rows.ready[0].title)}</div><div class="wd">${esc(rows.ready[0].text)}</div></div>
      <div class="widget darkw"><div class="wl">${STATUS.transit}<span>${esc(c.t('W drodze'))}</span></div><div class="num">5</div>
        <div class="wt">${esc(rows.delivery[0].title)}</div><div class="wd">${esc(rows.delivery[0].text)}</div></div>
      <div class="widget wide"><div class="wbar"><b>${esc(c.t('Paczki'))}</b><span>${esc(c.plural('parcels', 7))}</span></div>
        ${wrow(rows.ready[0])}${wrow(rows.ready[1])}${wrow(rows.delivery[0])}</div>
    </div>
    <div class="apps">${blank.repeat(5)}<div class="app own"><div class="ic">${c.icon}</div>Multi Parcels</div>${blank.repeat(6)}</div>
    <div class="dock"><div class="ic"></div><div class="ic"></div><div class="ic"></div><div class="ic"></div></div>
  </div></div>`;
}

function shareSheet(c, form) {
  const row = listRows(c).ready[0];
  return `<div class="sheet${form ? ' form' : ''}">${form ? '' : '<div class="grab"></div>'}
      <div class="head"><h3>${esc(c.t('Udostępnij paczkę'))}</h3><div class="x">${ICON.x}</div></div>
      <div class="card">${parcelRow(c, { ...row, code: null, warn: false })}
        <div class="kv"><span>${esc(c.t('Punkt odbioru'))}</span><b>WAW123M</b></div>
        <div class="kv"><span>${esc(c.t('Kod odbioru'))}</span><b><span class="code">731 905</span></b></div>
      </div>
      <div class="toggle"><span>${esc(c.t('Dołącz kod odbioru'))}</span><div class="switch"></div></div>
      <div class="toggle"><span>${esc(c.tf('Dołącz mój numer: %@', '600 100 200'))}</span><div class="switch"></div></div>
      <div class="buttons"><div class="btn accent">${ICON.send}<span>${esc(c.t('Wyślij do aplikacji'))}</span></div></div>
      <div class="buttons" style="margin-top:8px"><div class="btn">${ICON.text}<span>${esc(c.t('Jako tekst'))}</span></div><div class="btn">${ICON.qrmini}<span>${esc(c.t('Kod QR'))}</span></div></div>
      <div class="note">${esc(c.t('Kto ma kod odbioru, może odebrać paczkę. Wysyłaj go tylko zaufanej osobie.'))}</div>
    </div>`;
}

function shareScreen(c) {
  return `<div class="screen light">${statusBar()}${detailBody(c)}<div class="dim"></div>${shareSheet(c, false)}</div>`;
}

function lockOverlay(c, method) {
  return `<div class="lock"><div class="mark">${c.icon}</div><h3>${esc(c.t('Aplikacja jest zablokowana'))}</h3>
      <div class="btn primary">${ICON.padlock}<span>${esc(c.tf('Odblokuj przez %@', method))}</span></div></div>`;
}

function lockScreen(c) {
  const blurred = listScreen(c, 'dark').replace('<div class="screen dark">', '<div class="blurlist">');
  return `<div class="screen dark">${blurred}${statusBar()}${lockOverlay(c, 'Face ID')}</div>`;
}

// Ekran blokady z trzema przypomnieniami aplikacji. Tytuły i treści składają się z tych samych tekstów,
// z których buduje je aplikacja (Notifications.swift): punkt w pobliżu, powrót do domu, termin odbioru.
function reminderParts(c) {
  const p = profiles(c);
  const rows = listRows(c).ready;
  const point = 'WAW123M';
  const today = c.tf('date.short', c.t('śr.'), '9', c.t('gru'));
  const date = new Intl.DateTimeFormat(c.lang, { weekday: 'long', day: 'numeric', month: 'long' }).format(new Date(2026, 11, 9));
  const card = (when, title, subtitle, lines) => `<div class="notif"><div class="ic">${c.icon}</div><div class="tx">
    <div class="top"><b>${esc(title)}</b><span>${esc(when)}</span></div>
    ${subtitle ? `<div class="sub">${esc(subtitle)}</div>` : ''}${lines.map((line) => `<p>${esc(line)}</p>`).join('')}</div></div>`;
  return {
    head: `<div class="lockhead">${ICON.padlock}<div class="date">${esc(date)}</div><div class="bigtime">9:41</div></div>`,
    cards: `<div class="notifs">
      ${card(c.t('teraz'), c.plural('parcels.waiting.nearby', 1), null,
        [`InPost · ${point}`, rows[0].title, c.tf('Odbierz do: %@', c.tf('date.day.time', today, '13:16'))])}
      ${card(c.tf('%@ min temu', '25'), `${CARRIERS.dpd.name} · ${c.t('Odbierz paczkę')}`, p.family.name,
        [rows[1].title, `${c.tf('Termin odbioru mija %@', c.tf('date.day.time', c.t('jutro'), '18:00'))} · ${DPD_POINT}`])}
      ${card(c.t('wczoraj'), c.plural('parcels.to.collect', 2), null, [`InPost · ${point}`, `${CARRIERS.dpd.name} · ${DPD_POINT}`])}
    </div>`,
    foot: `<div class="lockfoot"><div class="lbtn">${ICON.torch}</div><div class="lbtn">${ICON.camera}</div></div>
    <div class="homebar"></div>`,
  };
}

function remindersScreen(c) {
  const r = reminderParts(c);
  return `<div class="screen dark"><div class="lockwall"><div class="wallmap">${mapDrawing(true)}</div>${statusBar()}
    ${r.head}${r.cards}${r.foot}
  </div></div>`;
}

// ---------- szerokie ekrany: iPad (1032 x 1376 pt) i otwarty iPhone Duo (951 x 669 pt) ----------
// `kind` to klasa ekranu: `pad` albo `fold`. Układ jak w aplikacji na szerokim ekranie: lista i szczegóły obok
// siebie, formularze w wąskiej kolumnie na środku, arkusze jako karta na środku ekranu.
//
// Paski systemowe różnią się między urządzeniami. iPad ma pasek stanu u góry i pływającą kapsułę kart.
// Otwarty iPhone Duo w poziomie układa je pionowo przy krawędzi ekranu: godzina, przyciski widoku
// szczegółów i pasek kart (same ikony) — tak samo jak na zewnętrznym ekranie, co widać na zrzutach z symulatora.

function rail(active, buttons) {
  const tabs = [['parcels', ICON.box, 2], ['numbers', ICON.account, 0], ['settings', ICON.gear, 0]];
  const tabsHtml = active ? `<div class="rtabs">${tabs.map(([id, icon, badge]) =>
    `<div class="tab ${id === active ? 'on' : ''}">${icon}${badge ? `<span class="badge">${badge}</span>` : ''}</div>`).join('')}</div>` : '';
  const buttonsHtml = (buttons || []).map((icon) => `<div class="round">${icon}</div>`).join('');
  return `<div class="rail"><span class="time">9:41</span>${ICON.railStatus}<div class="rbtns">${buttonsHtml}</div>${tabsHtml}</div>`;
}

// Paski wokół treści: `active` to wybrana karta (null = bez paska kart), `buttons` to przyciski widoku szczegółów.
function wideChrome(c, kind, active, buttons) {
  if (kind === 'fold') return rail(active, buttons);
  if (!active) return statusBar();
  const tabs = [['parcels', c.t('Paczki')], ['numbers', c.t('Konta')], ['settings', c.t('Ustawienia')]];
  return `${statusBar()}<div class="toptabs">${tabs.map(([id, label]) => `<span class="${id === active ? 'on' : ''}">${esc(label)}</span>`).join('')}</div>`;
}

function splitBody(c, dark, kind) {
  const d = detailParts(c, dark);
  // Na Duo przycisk „więcej” stoi w pionowym pasku, więc szczegóły zaczynają się od razu od treści.
  const nav = kind === 'fold' ? '' : `<div class="navrow"><span></span><div class="round">${ICON.dots}</div></div>`;
  return `<div class="split">
    <div class="sidebar">${listColumn(c, 0, true)}</div>
    <div class="detail">${nav}
      ${d.header}${d.card}${d.track}${d.map}${d.history}</div>
  </div>`;
}

function splitScreen(c, kind, theme) {
  return `<div class="screen ${theme} ${kind}">${splitBody(c, theme === 'dark', kind)}${wideChrome(c, kind, 'parcels', [ICON.dots])}</div>`;
}

function wideNumbersScreen(c, kind) {
  const n = numbersParts(c, true);
  const title = kind === 'fold' ? `<div class="navrow"><h2>${esc(c.t('Konta'))}</h2></div>` : n.title;
  return `<div class="screen light ${kind}"><div class="widepage">${title}<div class="column">${n.list}</div></div>${wideChrome(c, kind, 'numbers', [ICON.plus])}</div>`;
}

function wideRemindersScreen(c, kind) {
  const r = reminderParts(c);
  return `<div class="screen dark ${kind}"><div class="lockwall"><div class="wallmap">${mapDrawing(true)}</div>${statusBar()}
    ${r.head}${r.cards}${r.foot}
  </div></div>`;
}

// Szczegóły na całą szerokość (lista schowana): dwie kolumny — kod i postęp po lewej, mapa i historia po prawej.
function wideDetailScreen(c, kind) {
  const d = detailParts(c, false);
  const nav = kind === 'fold' ? '' : `<div class="navrow"><div class="round">${ICON.sidebar}</div><div class="round">${ICON.dots}</div></div>`;
  return `<div class="screen light ${kind}"><div class="widedetail">
    ${nav}
    ${d.header}
    <div class="cols"><div>${d.card}${d.track}${d.actions}</div><div>${d.map}${d.history}${d.facts}</div></div>
  </div>${wideChrome(c, kind, 'parcels', [ICON.sidebar, ICON.dots])}</div>`;
}

function wideWidgetsScreen(c, kind) {
  const rows = listRows(c);
  const wrow = (r) => `<div class="wrow">${tile(r.carrier, 'small')}<span class="t">${esc(r.title)}</span><span class="d">${esc(r.text)}</span></div>`;
  const blank = '<div class="app"><div class="ic"></div></div>';
  const own = `<div class="app own"><div class="ic">${c.icon}</div>Multi Parcels</div>`;
  const count = kind === 'pad' ? [3, 20] : [2, 6];
  return `<div class="screen dark ${kind}"><div class="home">${statusBar()}
    <div class="widgets">
      <div class="widget"><div class="wl">${STATUS.ready}<span>${esc(c.t('Do odbioru'))}</span></div><div class="num">2</div>
        <div class="wt">${esc(rows.ready[0].title)}</div><div class="wd">${esc(rows.ready[0].text)}</div></div>
      <div class="widget darkw"><div class="wl">${STATUS.transit}<span>${esc(c.t('W drodze'))}</span></div><div class="num">5</div>
        <div class="wt">${esc(rows.delivery[0].title)}</div><div class="wd">${esc(rows.delivery[0].text)}</div></div>
      <div class="widget wide"><div class="wbar"><b>${esc(c.t('Paczki'))}</b><span>${esc(c.plural('parcels', 7))}</span></div>
        ${wrow(rows.ready[0])}${wrow(rows.ready[1])}${wrow(rows.delivery[0])}</div>
    </div>
    <div class="apps">${blank.repeat(count[0])}${own}${blank.repeat(count[1])}</div>
    <div class="dock">${'<div class="ic"></div>'.repeat(kind === 'pad' ? 7 : 5)}</div>
  </div></div>`;
}

function wideShareScreen(c, kind) {
  return `<div class="screen light ${kind}">${splitBody(c, false, kind)}${wideChrome(c, kind, 'parcels', [ICON.dots])}<div class="dim"></div>${shareSheet(c, true)}</div>`;
}

function wideLockScreen(c, kind) {
  // iPhone Duo ma Touch ID w przycisku bocznym, iPad Pro — Face ID.
  // Zablokowana aplikacja zasłania swoje paski — zostaje sam pasek stanu.
  return `<div class="screen dark ${kind}"><div class="blurlist">${splitBody(c, true, kind)}${wideChrome(c, kind, 'parcels', [ICON.dots])}</div>${wideChrome(c, kind, null)}
    ${lockOverlay(c, kind === 'fold' ? 'Touch ID' : 'Face ID')}</div>`;
}

function formats(phone, wide) {
  return { iphone: phone, ipad: (c) => wide(c, 'pad'), duo: (c) => wide(c, 'fold') };
}

// Kolejność plansz = kolejność w App Store. `raw` to nazwa prawdziwego zrzutu z ci/ios/screenshots.sh,
// którym można zastąpić makietę (compose.js --raw <katalog>).
const SLIDES = [
  { id: 'list', raw: 'list-light', glow: ['#6D77F2', '#3DB37A'], turn: 0, screens: formats((c) => listScreen(c, 'light'), (c, kind) => splitScreen(c, kind, 'light')) },
  { id: 'numbers', raw: 'numbers-light', glow: ['#0A84FF', '#F0B429'], turn: 240, screens: formats(numbersScreen, wideNumbersScreen) },
  { id: 'reminders', raw: null, glow: ['#F0B429', '#3DB37A'], turn: 150, screens: formats(remindersScreen, wideRemindersScreen) },
  { id: 'code', raw: 'detail-light', glow: ['#F0B429', '#6D77F2'], turn: 120, screens: formats(detailScreen, wideDetailScreen) },
  { id: 'widgets', raw: null, glow: ['#3DB37A', '#6D77F2'], turn: 60, screens: formats(widgetsScreen, wideWidgetsScreen) },
  { id: 'share', raw: 'share-light', glow: ['#6D77F2', '#F0B429'], turn: 180, screens: formats(shareScreen, wideShareScreen) },
  { id: 'lock', raw: 'lock-dark', glow: ['#3DB37A', '#F0B429'], turn: 300, screens: formats(lockScreen, wideLockScreen) },
];

module.exports = { SLIDES, esc };
