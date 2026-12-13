// Test skryptu wstrzykiwanego do stron śledzenia przewoźników (ios/App/Platform/CarrierPageHook.swift).
// Uruchamia szablon z pliku Swift w prawdziwej przeglądarce (Chromium) na stronie-atrapie i sprawdza, co skrypt
// przekazałby aplikacji. Użycie: node tools/test_page_hook.js
const { chromium } = require('playwright');
const assert = require('assert');
const fs = require('fs');
const path = require('path');

const MARKER = '/track/api/Track/GetStatus';

function hookSource() {
  const swift = fs.readFileSync(path.join(__dirname, '..', 'ios', 'App', 'Platform', 'CarrierPageHook.swift'), 'utf8');
  const begin = swift.indexOf('#"""', swift.indexOf('// HOOK-BEGIN'));
  const end = swift.indexOf('"""#', begin);
  assert(begin > 0 && end > begin, 'nie znaleziono szablonu skryptu w pliku Swift');
  const template = swift.slice(begin + 4, end);
  assert(template.includes('__MARKER__'), 'szablon nie zawiera znacznika __MARKER__');
  return template.split('__MARKER__').join(JSON.stringify(MARKER));
}

const PAGE = 'https://carrier.test/track?tracknum=1Z999';
const DATA = JSON.stringify({ statusCode: '200', trackDetails: [{ packageStatus: 'W drodze — zażółć' }] });

(async () => {
  const browser = await chromium.launch();
  const context = await browser.newContext();
  const page = await context.newPage();

  await context.route('**/*', async route => {
    const url = new URL(route.request().url());
    const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*' };
    if (route.request().method() === 'OPTIONS') {
      return route.fulfill({ status: 204, headers: cors });
    }
    if (url.pathname === '/track') {
      return route.fulfill({ status: 200, contentType: 'text/html', body: '<!doctype html><title>atrapa</title>' });
    }
    if (url.pathname.endsWith('/GetStatus/denied')) {
      return route.fulfill({ status: 403, contentType: 'text/html', headers: cors, body: 'Access Denied' });
    }
    if (url.pathname.endsWith('/GetStatus/offline')) {
      return route.abort('failed');
    }
    if (url.pathname.includes('/track/api/Track/GetStatus')) {
      return route.fulfill({ status: 200, contentType: 'application/json', headers: cors, body: DATA });
    }
    return route.fulfill({ status: 200, contentType: 'application/json', headers: cors, body: '{"other":true}' });
  });

  // Kanał do aplikacji udaje tablica; skrypt jest wstrzykiwany przed skryptami strony, jak w WKWebView.
  await page.addInitScript(() => {
    window.__messages = [];
    window.webkit = { messageHandlers: { parcelCapture: { postMessage: message => window.__messages.push(message) } } };
  });
  await page.addInitScript(hookSource());
  // Drugie wstrzyknięcie nie może owinąć funkcji drugi raz.
  await page.addInitScript(hookSource());
  await page.goto(PAGE);

  const seen = await page.evaluate(async () => {
    function xhr(url, type, method) {
      return new Promise(resolve => {
        const request = new XMLHttpRequest();
        request.open(method || 'GET', url);
        if (type) { request.responseType = type; }
        request.onloadend = async () => {
          let value = request.response;
          if (type === 'arraybuffer') { value = new TextDecoder().decode(value); }
          if (type === 'blob') { value = await value.text(); }
          if (type === 'json') { value = JSON.stringify(value); }
          resolve({ status: request.status, value });
        };
        request.send(method === 'POST' ? '{"TrackingNumber":["1Z999"]}' : null);
      });
    }
    const results = {};
    results.xhrText = await xhr('/track/api/Track/GetStatus?loc=pl_PL', '', 'POST');
    results.xhrJSON = await xhr('https://webapis.carrier.test/track/api/Track/GetStatus', 'json');
    results.xhrBuffer = await xhr('/track/api/Track/GetStatus?b=1', 'arraybuffer');
    results.xhrBlob = await xhr('/track/api/Track/GetStatus?c=1', 'blob');
    results.xhrDenied = await xhr('/track/api/Track/GetStatus/denied', '');
    results.xhrOffline = await xhr('/track/api/Track/GetStatus/offline', '');
    results.xhrOther = await xhr('/track/api/WemsData/GetLookupData?secret=1', '');

    const viaString = await fetch('/track/api/Track/GetStatus?d=1');
    results.fetchString = { status: viaString.status, value: await viaString.text() };
    const viaRequest = await fetch(new Request('https://webapis.carrier.test/track/api/Track/GetStatus?e=1', { method: 'POST', body: '{}' }));
    results.fetchRequest = { status: viaRequest.status, value: JSON.stringify(await viaRequest.json()) };
    const viaURL = await fetch(new URL('/track/api/Track/GetStatus/denied', location.href));
    results.fetchDenied = { status: viaURL.status, value: await viaURL.text() };
    results.fetchOffline = await fetch('/track/api/Track/GetStatus/offline').then(() => 'ok', () => 'rejected');
    const other = await fetch('/other/data');
    results.fetchOther = { status: other.status, value: await other.text() };

    // Odpowiedzi czytane ze strumienia przychodzą po chwili.
    await new Promise(resolve => setTimeout(resolve, 300));
    return { results, messages: window.__messages };
  });

  const { results, messages } = seen;
  const data = { status: 200, value: DATA };

  // 1. Strona dostaje dokładnie to samo, co bez skryptu.
  assert.deepStrictEqual(results.xhrText, data);
  assert.deepStrictEqual(results.xhrJSON, data);
  assert.deepStrictEqual(results.xhrBuffer, data);
  assert.deepStrictEqual(results.xhrBlob, data);
  assert.deepStrictEqual(results.xhrDenied, { status: 403, value: 'Access Denied' });
  assert.strictEqual(results.xhrOffline.status, 0);
  assert.deepStrictEqual(results.xhrOther, { status: 200, value: '{"other":true}' });
  assert.deepStrictEqual(results.fetchString, data);
  assert.deepStrictEqual(results.fetchRequest, data);
  assert.deepStrictEqual(results.fetchDenied, { status: 403, value: 'Access Denied' });
  assert.strictEqual(results.fetchOffline, 'rejected');
  assert.deepStrictEqual(results.fetchOther, { status: 200, value: '{"other":true}' });

  // 2. Aplikacja widzi każde zapytanie raz (pełny adres) i odpowiedzi tylko tych z fragmentem adresu.
  const requests = messages.filter(message => message.kind === 'request').map(message => message.url);
  assert.deepStrictEqual(requests, [
    'https://carrier.test/track/api/Track/GetStatus?loc=pl_PL',
    'https://webapis.carrier.test/track/api/Track/GetStatus',
    'https://carrier.test/track/api/Track/GetStatus?b=1',
    'https://carrier.test/track/api/Track/GetStatus?c=1',
    'https://carrier.test/track/api/Track/GetStatus/denied',
    'https://carrier.test/track/api/Track/GetStatus/offline',
    'https://carrier.test/track/api/WemsData/GetLookupData?secret=1',
    'https://carrier.test/track/api/Track/GetStatus?d=1',
    'https://webapis.carrier.test/track/api/Track/GetStatus?e=1',
    'https://carrier.test/track/api/Track/GetStatus/denied',
    'https://carrier.test/track/api/Track/GetStatus/offline',
    'https://carrier.test/other/data',
  ]);
  const responses = messages.filter(message => message.kind === 'response');
  const byURL = url => responses.filter(message => message.url === url).map(({ status, body }) => ({ status, body }));
  const captured = { status: 200, body: DATA };
  assert.deepStrictEqual(byURL('https://carrier.test/track/api/Track/GetStatus?loc=pl_PL'), [captured]);
  assert.deepStrictEqual(byURL('https://webapis.carrier.test/track/api/Track/GetStatus'), [captured]);
  assert.deepStrictEqual(byURL('https://carrier.test/track/api/Track/GetStatus?b=1'), [captured]);
  assert.deepStrictEqual(byURL('https://carrier.test/track/api/Track/GetStatus?c=1'), [captured]);
  assert.deepStrictEqual(byURL('https://carrier.test/track/api/Track/GetStatus?d=1'), [captured]);
  assert.deepStrictEqual(byURL('https://webapis.carrier.test/track/api/Track/GetStatus?e=1'), [captured]);
  // Odmowa i błąd sieci: raz przez XMLHttpRequest, raz przez fetch.
  const denied = { status: 403, body: 'Access Denied' };
  assert.deepStrictEqual(byURL('https://carrier.test/track/api/Track/GetStatus/denied'), [denied, denied]);
  const offline = { status: 0, body: '' };
  assert.deepStrictEqual(byURL('https://carrier.test/track/api/Track/GetStatus/offline'), [offline, offline]);
  assert.strictEqual(responses.length, 10);
  assert(responses.every(message => message.url.includes(MARKER)));
  assert.strictEqual(messages.length, requests.length + responses.length);

  // 3. Bez kanału do aplikacji (zwykła przeglądarka) skrypt niczego nie rusza.
  const plain = await context.newPage();
  await plain.addInitScript(hookSource());
  await plain.goto(PAGE);
  const untouched = await plain.evaluate(() => ({
    fetch: window.fetch.toString().includes('[native code]'),
    send: XMLHttpRequest.prototype.send.toString().includes('[native code]'),
    flag: window.__parcelCapture === undefined,
  }));
  assert.deepStrictEqual(untouched, { fetch: true, send: true, flag: true });

  await browser.close();
  console.log(`OK: ${requests.length} zapytań, ${responses.length} przechwyconych odpowiedzi`);
})().catch(error => {
  console.error(error);
  process.exit(1);
});
