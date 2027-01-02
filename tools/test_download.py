#!/usr/bin/env python3
"""UA detection and store URL helpers for the static /download page."""

import json
from pathlib import Path
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "store" / "website-src" / "download.js"


def run_js(expression):
    program = (
        "const api = require(%s);\n"
        "const result = %s;\n"
        "process.stdout.write(JSON.stringify(result));\n"
    ) % (json.dumps(str(SCRIPT)), expression)
    completed = subprocess.run(["node", "-e", program], check=True, capture_output=True, text=True)
    return json.loads(completed.stdout)


class DownloadTests(unittest.TestCase):
    def test_iphone_and_ipad_user_agents(self):
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", "iPhone", 5)'), "ios")
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X)", "iPad", 5)'), "ios")
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", "MacIntel", 5)'), "ios")

    def test_desktop_mac_is_not_treated_as_ipad(self):
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", "MacIntel", 0)'), "other")

    def test_android_and_desktop(self):
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (Linux; Android 14; Pixel 8)", "Linux armv8l", 5)'), "android")
        self.assertEqual(run_js('api.detectPlatform("Mozilla/5.0 (Windows NT 10.0; Win64; x64)", "Win32", 0)'), "other")

    def test_android_waits_when_play_is_not_public(self):
        result = run_js(
            'api.downloadTarget({ua:"Mozilla/5.0 (Linux; Android 14)", platform:"Linux", maxTouchPoints:5,'
            ' search:"?utm_source=ads", googlePlayPublic:false, lang:"pl"})'
        )
        self.assertEqual(result["action"], "android-soon")

    def test_store_urls_keep_campaign_parameters(self):
        apple = run_js('api.appStoreUrl("?utm_source=newsletter&utm_campaign=spring")')
        self.assertIn("utm_source=newsletter", apple)
        self.assertIn("ct=spring", apple)
        play = run_js('api.playStoreUrl("?utm_source=newsletter&utm_medium=cpc&utm_campaign=spring", "pl")')
        self.assertIn("hl=pl", play)
        self.assertIn("referrer=utm_campaign%3Dspring%26utm_medium%3Dcpc%26utm_source%3Dnewsletter", play)

    def test_qr_svg_is_generated(self):
        svg = subprocess.run(
            ["node", "-e", "const qr=require(%s); process.stdout.write(qr.svg('https://multiparcels.home-labs.pl/download/'));" % json.dumps(str(ROOT / "store" / "website-src" / "qr.js"))],
            check=True, capture_output=True, text=True,
        ).stdout
        self.assertIn("<svg", svg)
        self.assertIn("<path", svg)

    def test_download_pages_keep_redirect_contract_and_new_layout(self):
        pages = [
            ROOT / "store" / "website" / "download" / "index.html",
            ROOT / "store" / "website" / "en" / "download" / "index.html",
            ROOT / "store" / "website" / "pl" / "download" / "index.html",
        ]
        css = (ROOT / "store" / "website" / "assets" / "style.css").read_text(encoding="utf-8")
        self.assertIn("prefers-color-scheme: dark", css)
        self.assertIn("prefers-reduced-motion: reduce", css)
        self.assertIn("--ease-out: cubic-bezier(0.23, 1, 0.32, 1)", css)
        for page in pages:
            html = page.read_text(encoding="utf-8")
            self.assertIn('content="noindex,follow"', html)
            self.assertIn("<noscript>", html)
            self.assertIn("Opening App Store…" if "pl/" not in str(page) else "Otwieranie App Store…", html)
            self.assertIn('class="handoff"', html)
            self.assertIn('id="download-qr"', html)
            self.assertIn("app-store-black.svg", html)
            self.assertTrue("Parcel data stays on your phone." in html or "Dane o paczkach zostają w telefonie." in html)
            self.assertIn("assets/shots/", html)
            self.assertIn("googlePlayPublic", html)
            self.assertNotIn('class="boot"', html)

    def test_download_page_visual_states(self):
        chrome = next((path for path in ("/usr/bin/google-chrome", "/usr/bin/google-chrome-stable") if Path(path).exists()), None)
        if not chrome:
            self.skipTest("Chrome is not installed")
        site = ROOT / "store" / "website"
        server = subprocess.Popen(
            ["python3", "-m", "http.server", "8766", "--directory", str(site)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        try:
            import time
            time.sleep(0.3)
            script = r"""
const {spawn} = require('child_process');
const {setTimeout: sleep} = require('timers/promises');
const chrome = process.argv[1];
async function dump(ua, scheme) {
  const port = 9300 + Math.floor(Math.random()*200);
  const proc = spawn(chrome, ['--headless=new','--disable-gpu','--no-sandbox','--disable-dev-shm-usage',
    `--remote-debugging-port=${port}`, `--user-data-dir=/tmp/chrome-visual-${port}`, 'about:blank'], {stdio:'ignore'});
  try {
    let version;
    for (let i=0;i<40;i++) {
      try { version = await fetch(`http://127.0.0.1:${port}/json/version`).then(r=>r.json()); break; }
      catch { await sleep(100); }
    }
    const pages = await fetch(`http://127.0.0.1:${port}/json/list`).then(r=>r.json());
    const ws = new WebSocket(pages.find(p=>p.type==='page').webSocketDebuggerUrl);
    await new Promise((res,rej)=>{ws.addEventListener('open',res); ws.addEventListener('error',rej);});
    let id=0; const pending=new Map();
    ws.addEventListener('message', ev => { const msg=JSON.parse(ev.data); if(msg.id&&pending.has(msg.id)){pending.get(msg.id)(msg); pending.delete(msg.id);} });
    const send=(method,params={})=>new Promise(resolve=>{const next=++id; pending.set(next, resolve); ws.send(JSON.stringify({id:next,method,params}));});
    await send('Page.enable'); await send('Network.enable');
    await send('Emulation.setUserAgentOverride', {userAgent: ua});
    await send('Emulation.setEmulatedMedia', {features:[{name:'prefers-color-scheme', value: scheme}]});
    await send('Network.setBlockedURLs', {urls:['*apps.apple.com*','*play.google.com*']});
    await send('Page.navigate', {url:'http://127.0.0.1:8766/en/download/'});
    await sleep(800);
    const result = await send('Runtime.evaluate', {expression: `({
      cls: document.documentElement.className,
      bg: getComputedStyle(document.body).backgroundColor,
      handoff: getComputedStyle(document.querySelector('.handoff')).display,
      choose: getComputedStyle(document.querySelector('.choose')).display,
      soon: getComputedStyle(document.querySelector('.soon-only')).display,
      qr: !!document.querySelector('#download-qr svg'),
      opening: document.querySelector('.opening-ios') && document.querySelector('.opening-ios').textContent
    })`, returnByValue: true});
    ws.close();
    return result.result.result.value;
  } finally { proc.kill('SIGKILL'); }
}
(async () => {
  const desktop = await dump('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36', 'light');
  const iphone = await dump('Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Version/18.0 Mobile/15E148 Safari/604.1', 'dark');
  const android = await dump('Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36', 'dark');
  process.stdout.write(JSON.stringify({desktop, iphone, android}));
})().catch(err => { console.error(err); process.exit(1); });
"""
            completed = subprocess.run(["node", "-e", script, chrome], check=True, capture_output=True, text=True)
            data = json.loads(completed.stdout)
            self.assertIn("choose-store", data["desktop"]["cls"])
            self.assertEqual(data["desktop"]["choose"], "grid")
            self.assertTrue(data["desktop"]["qr"])
            self.assertEqual(data["desktop"]["bg"], "rgb(246, 246, 247)")
            self.assertIn("redirecting-ios", data["iphone"]["cls"])
            self.assertEqual(data["iphone"]["handoff"], "flex")
            self.assertEqual(data["iphone"]["opening"], "Opening App Store…")
            self.assertIn("android-soon", data["android"]["cls"])
            self.assertEqual(data["android"]["soon"], "block")
        finally:
            server.terminate()
            server.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
