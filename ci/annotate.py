#!/usr/bin/env python3
"""Wyciąga błędy kompilacji z logu xcodebuild: errors.txt (pełna lista z kontekstem), summary.md i adnotacje GitHub."""
import os
import re
import sys

log_path, out_dir = sys.argv[1], sys.argv[2]
root = os.getcwd().rstrip("/") + "/"
pattern = re.compile(r"^(?P<file>/[^:]+):(?P<line>\d+):(?P<col>\d+): (?P<kind>error|warning): (?P<message>.*)$")
generic = re.compile(r"^(?:error|xcodebuild: error|ld: error|clang: error): (?P<message>.*)$")
# Ostrzeżenia bez pliku: system budowania, linker, podpisywanie, katalog zasobów.
loose = re.compile(r"^(?:warning|ld: warning|note: warning): (?P<message>.*)$")

lines = open(log_path, encoding="utf-8", errors="replace").read().splitlines()
errors, warnings, build_warnings, seen = [], [], [], set()
for index, line in enumerate(lines):
    match = pattern.match(line)
    if match:
        path = match.group("file")
        relative = path[len(root):] if path.startswith(root) else path
        key = (relative, match.group("line"), match.group("col"), match.group("message"))
        if key in seen:
            continue
        seen.add(key)
        context = [text for text in lines[index + 1:index + 4] if text.strip() and not pattern.match(text)]
        entry = dict(file=relative, line=match.group("line"), col=match.group("col"), message=match.group("message"),
                     context=context[:2])
        (errors if match.group("kind") == "error" else warnings).append(entry)
        continue
    match = generic.match(line)
    if match and ("", "", "", match.group("message")) not in seen:
        seen.add(("", "", "", match.group("message")))
        errors.append(dict(file="", line="0", col="0", message=match.group("message"), context=[]))
        continue
    match = loose.match(line)
    if match and ("w", "", "", match.group("message")) not in seen:
        seen.add(("w", "", "", match.group("message")))
        build_warnings.append(match.group("message"))


def render(entries):
    out = []
    for entry in entries:
        location = f"{entry['file']}:{entry['line']}:{entry['col']}: " if entry["file"] else ""
        out.append(f"{location}{entry['message']}")
        for text in entry["context"]:
            out.append(f"    {text}")
    return "\n".join(out) + ("\n" if out else "")


open(os.path.join(out_dir, "errors.txt"), "w", encoding="utf-8").write(render(errors))
app_warnings = [w for w in warnings if w["file"].startswith(("App/", "Shared/", "Widget/", "Packages/"))]
open(os.path.join(out_dir, "warnings.txt"), "w", encoding="utf-8").write(render(app_warnings))
open(os.path.join(out_dir, "build-warnings.txt"), "w", encoding="utf-8").write("\n".join(build_warnings) + ("\n" if build_warnings else ""))
summary = [f"# Build: {len(errors)} błędów, {len(app_warnings)} ostrzeżeń", ""]
if build_warnings:
    summary += [f"Ostrzeżenia systemu budowania: {len(build_warnings)} (build-warnings.txt)", ""]
summary += [f"- `{e['file']}:{e['line']}` {e['message']}" for e in errors[:80]]
open(os.path.join(out_dir, "summary.md"), "w", encoding="utf-8").write("\n".join(summary) + "\n")
step_summary = os.environ.get("GITHUB_STEP_SUMMARY")
if step_summary:
    open(step_summary, "a", encoding="utf-8").write("\n".join(summary) + "\n")

# GitHub pokazuje najwyżej 10 adnotacji błędów na krok — reszta jest w errors.txt.
for entry in errors[:10]:
    message = entry["message"].replace("%", "%25").replace("\r", "").replace("\n", "%0A")
    if entry["file"]:
        print(f"::error file={entry['file']},line={entry['line']},col={entry['col']}::{message}")
    else:
        print(f"::error::{message}")
print(f"{len(errors)} błędów, {len(app_warnings)} ostrzeżeń")
