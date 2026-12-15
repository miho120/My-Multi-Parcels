"""Wybór zakresu na podstawie całego pushu lub ręcznie wybranego trybu."""

import json
import os
from pathlib import Path
import subprocess


IOS_INPUTS = (
    "ios/", "shared/Assets/", "shared/Localization/", "shared/Releases/",
    "shared/ParcelKit/Package.swift", "shared/ParcelKit/Sources/",
)


def plan(event, payload):
    main = payload.get("ref") == "refs/heads/main"
    if event == "workflow_dispatch":
        mode = payload["inputs"]["mode"]
        if mode == "store" and main:
            return "update"
        if mode == "archive" and main:
            return "archive"
        return {"upload": "testing", "check": "check"}.get(mode, "skip")
    if event != "push" or not main or payload.get("deleted"):
        return "skip"

    message = (payload.get("head_commit") or {}).get("message", "").lower()
    if "[store-archive]" in message:
        return "archive"
    if "[testflight]" in message:
        # Zachowaj istniejący skrót do przygotowania szkicu wyłącznie przy obu znacznikach.
        if "[distribution]" in message:
            return "refresh" if "[refresh]" in message else "all"
        return "testing"

    before, after = payload["before"], payload["after"]
    if before == "0" * 40:
        return "testing"
    diff = subprocess.run(["git", "diff", "--quiet", before, after, "--", *IOS_INPUTS])
    if diff.returncode == 1:
        return "testing"
    diff.check_returncode()
    return "skip"


if __name__ == "__main__":
    data = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
    print("mode=" + plan(os.environ["GITHUB_EVENT_NAME"], data))
