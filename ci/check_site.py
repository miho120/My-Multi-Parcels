#!/usr/bin/env python3
"""Sprawdź, czy pod publicznymi adresami z App Store działa właściwa wersja językowa."""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import time
from urllib.request import urlopen

STORE = Path(__file__).resolve().parents[1] / "AppStore"
ROOT = json.loads((STORE / "config.json").read_text())["site_url"].rstrip("/")


def check(url):
    for delay in (0, 3, 10):
        time.sleep(delay)
        try:
            with urlopen(url, timeout=15) as response:
                if response.status != 200 or f'<link rel="canonical" href="{url}">' not in response.read().decode():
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
    check(urls[0])
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(check, urls[1:]))
    print(f"Potwierdzono poprawne odpowiedzi HTTPS i adresy kanoniczne dla {len(urls)} stron w {ROOT}.")
