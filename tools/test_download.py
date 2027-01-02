#!/usr/bin/env python3
"""UA detection and store URL helpers for the static /download page."""

import base64
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "store" / "website-src" / "download.js"


def ws_connect(url):
    """Minimal WebSocket client for Chrome DevTools. Avoids a Node WebSocket dependency."""
    host_port, _, path = url[5:].partition("/")
    host, _, port = host_port.partition(":")
    sock = socket.create_connection((host, int(port or 80)), timeout=10)
    key = base64.b64encode(os.urandom(16)).decode()
    sock.sendall(
        f"GET /{path} HTTP/1.1\r\nHost: {host_port}\r\nUpgrade: websocket\r\n"
        f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n".encode()
    )
    header = b""
    while b"\r\n\r\n" not in header:
        chunk = sock.recv(4096)
        if not chunk:
            raise RuntimeError("Chrome DevTools closed the WebSocket handshake")
        header += chunk
    if b"101" not in header.split(b"\r\n", 1)[0]:
        raise RuntimeError(header.decode(errors="replace"))
    leftover = header.split(b"\r\n\r\n", 1)[1]
    return sock, leftover


def ws_send(sock, payload):
    data = payload.encode()
    header = bytearray([0x81])
    mask = os.urandom(4)
    length = len(data)
    if length < 126:
        header.append(0x80 | length)
    elif length < 65536:
        header.append(0x80 | 126)
        header.extend(length.to_bytes(2, "big"))
    else:
        header.append(0x80 | 127)
        header.extend(length.to_bytes(8, "big"))
    header.extend(mask)
    sock.sendall(header + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))


def ws_recv(sock, leftover):
    buf = bytearray(leftover)

    def need(count):
        while len(buf) < count:
            chunk = sock.recv(4096)
            if not chunk:
                raise RuntimeError("Chrome DevTools closed the WebSocket")
            buf.extend(chunk)

    need(2)
    opcode = buf[0] & 0x0F
    length = buf[1] & 0x7F
    index = 2
    if length == 126:
        need(4)
        length = int.from_bytes(buf[2:4], "big")
        index = 4
    elif length == 127:
        need(10)
        length = int.from_bytes(buf[2:10], "big")
        index = 10
    need(index + length)
    payload = bytes(buf[index:index + length])
    rest = bytes(buf[index + length:])
    if opcode == 0x8:
        raise RuntimeError("Chrome DevTools closed the WebSocket")
    if opcode == 0x9:
        return ws_recv(sock, rest)
    return payload.decode(), rest


def local_json(port, path):
    """Read Chrome DevTools JSON over a raw socket so HTTP proxies cannot hide localhost."""
    conn = socket.create_connection(("127.0.0.1", port), timeout=1)
    try:
        conn.sendall(
            f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n".encode()
        )
        data = b""
        while b"\r\n\r\n" not in data:
            chunk = conn.recv(4096)
            if not chunk:
                break
            data += chunk
        header, _, body = data.partition(b"\r\n\r\n")
        length = 0
        for line in header.split(b"\r\n"):
            if line.lower().startswith(b"content-length:"):
                length = int(line.split(b":", 1)[1])
        while len(body) < length:
            chunk = conn.recv(4096)
            if not chunk:
                break
            body += chunk
    finally:
        conn.close()
    if b"200" not in header.split(b"\r\n", 1)[0]:
        raise OSError(header.decode(errors="replace"))
    return json.loads(body)


def find_chrome():
    for name in ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser"):
        path = shutil.which(name)
        if path:
            return path
    for path in ("/usr/bin/google-chrome", "/usr/bin/google-chrome-stable", "/usr/bin/chromium"):
        if Path(path).exists():
            return path
    return None


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


class ChromeBrowser:
    def __init__(self, chrome):
        self.port = free_port()
        self.profile = tempfile.mkdtemp(prefix="chrome-download-visual-")
        self.log = tempfile.NamedTemporaryFile(prefix="chrome-download-visual-", suffix=".log", delete=False)
        self.proc = subprocess.Popen(
            [chrome, "--headless=new", "--disable-gpu", "--no-sandbox", "--disable-dev-shm-usage",
             "--no-first-run", "--no-default-browser-check", "--remote-allow-origins=*",
             "--remote-debugging-address=127.0.0.1", f"--remote-debugging-port={self.port}",
             f"--user-data-dir={self.profile}", "about:blank"],
            stdout=subprocess.DEVNULL, stderr=self.log,
        )
        deadline = time.time() + 20
        last_error = "Chrome did not open DevTools"
        while time.time() < deadline:
            if self.proc.poll() is not None:
                message = self.failure("Chrome exited before DevTools was ready")
                self.close()
                raise RuntimeError(message)
            try:
                local_json(self.port, "/json/version")
                return
            except (OSError, json.JSONDecodeError) as error:
                last_error = str(error)
                time.sleep(0.1)
        message = self.failure(last_error)
        self.close()
        raise RuntimeError(message)

    def failure(self, reason):
        self.log.flush()
        details = Path(self.log.name).read_text(encoding="utf-8", errors="replace")[-2000:]
        return f"{reason}\n{details}".strip()

    def close(self):
        if self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait(timeout=5)
        self.log.close()


def chrome_state(browser, url, user_agent, color_scheme):
    pages = []
    for _ in range(20):
        pages = local_json(browser.port, "/json/list")
        if any(page.get("type") == "page" for page in pages):
            break
        time.sleep(0.1)
    target = next(page for page in pages if page.get("type") == "page")
    sock, leftover = ws_connect(target["webSocketDebuggerUrl"])
    next_id = 0

    def send(method, params=None):
        nonlocal next_id, leftover
        next_id += 1
        ws_send(sock, json.dumps({"id": next_id, "method": method, "params": params or {}}))
        while True:
            raw, leftover = ws_recv(sock, leftover)
            message = json.loads(raw)
            if message.get("id") == next_id:
                if "error" in message:
                    raise RuntimeError(message["error"])
                return message.get("result", {})

    send("Page.enable")
    send("Network.enable")
    send("Emulation.setUserAgentOverride", {"userAgent": user_agent})
    send("Emulation.setEmulatedMedia", {"features": [{"name": "prefers-color-scheme", "value": color_scheme}]})
    send("Network.setBlockedURLs", {"urls": ["*apps.apple.com*", "*play.google.com*"]})
    send("Page.navigate", {"url": url})
    time.sleep(0.8)
    result = send("Runtime.evaluate", {"returnByValue": True, "expression": """({
      cls: document.documentElement.className,
      bg: getComputedStyle(document.body).backgroundColor,
      handoff: getComputedStyle(document.querySelector('.handoff')).display,
      choose: getComputedStyle(document.querySelector('.choose')).display,
      soon: getComputedStyle(document.querySelector('.soon-only')).display,
      qr: !!document.querySelector('#download-qr svg'),
      opening: document.querySelector('.opening-ios') && document.querySelector('.opening-ios').textContent
    })"""})
    sock.close()
    return result["result"]["value"]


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
            self.assertRegex(html, r'assets/style\.css\?v=[0-9a-f]{12}')
            self.assertRegex(html, r'assets/download\.js\?v=[0-9a-f]{12}')

    def test_download_page_visual_states(self):
        chrome = find_chrome()
        if not chrome:
            self.skipTest("Chrome is not installed")
        site = ROOT / "store" / "website"
        server = subprocess.Popen(
            ["python3", "-m", "http.server", "8766", "--directory", str(site)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        browser = None
        try:
            url = "http://127.0.0.1:8766/en/download/"
            for _ in range(30):
                try:
                    socket.create_connection(("127.0.0.1", 8766), timeout=1).close()
                    break
                except OSError:
                    time.sleep(0.1)
            browser = ChromeBrowser(chrome)
            desktop = chrome_state(
                browser, url,
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36",
                "light",
            )
            iphone = chrome_state(
                browser, url,
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Version/18.0 Mobile/15E148 Safari/604.1",
                "dark",
            )
            android = chrome_state(
                browser, url,
                "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36",
                "dark",
            )
            self.assertIn("choose-store", desktop["cls"])
            self.assertEqual(desktop["choose"], "grid")
            self.assertTrue(desktop["qr"])
            self.assertEqual(desktop["bg"], "rgb(246, 246, 247)")
            self.assertIn("redirecting-ios", iphone["cls"])
            self.assertEqual(iphone["handoff"], "flex")
            self.assertEqual(iphone["opening"], "Opening App Store…")
            self.assertIn("android-soon", android["cls"])
            self.assertEqual(android["soon"], "block")
        finally:
            if browser:
                browser.close()
            server.terminate()
            server.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
