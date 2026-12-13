#!/usr/bin/env python3
"""Sprawdź, czy pod publicznymi adresami z App Store działa właściwa wersja językowa."""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import time
from urllib.request import Request, urlopen

STORE = Path(__file__).resolve().parents[2] / "store" / "apple"
ROOT = json.loads((STORE / "config.json").read_text())["site_url"].rstrip("/")


def check(url, expected=None):
    if expected is None:
        expected = f'<link rel="canonical" href="{url}">'.encode()
    for delay in (0, 3, 10):
        time.sleep(delay)
        try:
            request = Request(url, headers={"User-Agent": "MultiParcels-SiteCheck/1.0 (+https://multiparcels.home-labs.pl/)"})
            with urlopen(request, timeout=15) as response:
                if response.status != 200 or expected not in response.read():
                    raise ValueError(f"Niewłaściwa strona pod adresem {url}")
            return
        except (OSError, ValueError) as error:
            print(f"{url} - {error}", flush=True)
            if delay == 10:
                raise


if __name__ == "__main__":
    urls = [f"{ROOT}/{path.parent.name}/{page}" for path in sorted((STORE / "listing").glob("*/site.json"))
            for page in ("", "privacy.html", "support.html")]
    if not urls:
        raise SystemExit("Brak stron do sprawdzenia")
    check(ROOT + "/", b"Multi Parcels")
    check(ROOT + "/assets/style.css", b":root")
    check(ROOT + "/assets/icon.png", b"\x89PNG")
    check(ROOT + "/assets/shots/pl/3.webp", b"WEBP")
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(check, urls))
    print(f"Potwierdzono poprawne odpowiedzi HTTPS i adresy kanoniczne dla {len(urls)} stron w {ROOT}.")
