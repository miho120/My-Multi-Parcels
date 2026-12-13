#!/usr/bin/env python3
"""Kontrola manifestu scen aplikacji: scena CarPlay musi być zadeklarowana w Info.plist.

    python3 tools/check_scene_manifest.py                  — plik źródłowy ios/Config/Info.plist i ustawienia projektu
    python3 tools/check_scene_manifest.py <Info.plist>     — Info.plist zbudowanej aplikacji (nazwy klas rozwinięte)

CarPlay bierze klasę sceny i klasę delegata z manifestu scen (dokumentacja Apple: „Building your app's initial
CarPlay interface”). Bez wpisu dla roli CPTemplateApplicationSceneSessionRoleApplication system nie ma komu
przekazać ekranu samochodu i zamyka aplikację przy otwarciu. Ta kontrola pilnuje, żeby wpis nie zniknął.
"""

import os
import plistlib
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "ios")
SOURCE = os.path.join(ROOT, "Config", "Info.plist")
PROJECT = os.path.join(ROOT, "MyMultiParcels.xcodeproj", "project.pbxproj")
ROLE = "CPTemplateApplicationSceneSessionRoleApplication"
SCENE_CLASS = "CPTemplateApplicationScene"
CONFIGURATION = "CarPlay"
DELEGATE = "CarPlaySceneDelegate"
MODULE = "MyMultiParcels"
DELEGATE_SOURCE = os.path.join(ROOT, "App", "CarPlay", "CarPlaySceneDelegate.swift")


def manifest_problems(plist, built):
    """Lista problemów w manifeście scen. `built`: plik ze zbudowanej aplikacji (zmienne Xcode już rozwinięte)."""
    manifest = plist.get("UIApplicationSceneManifest")
    if not isinstance(manifest, dict):
        return ["brak klucza UIApplicationSceneManifest"]
    problems = []
    if manifest.get("UIApplicationSupportsMultipleScenes") is not True:
        problems.append("UIApplicationSupportsMultipleScenes musi mieć wartość true (telefon i ekran samochodu "
                        "to dwie sceny)")
    configurations = manifest.get("UISceneConfigurations")
    entries = configurations.get(ROLE) if isinstance(configurations, dict) else None
    if not isinstance(entries, list) or len(entries) != 1 or not isinstance(entries[0], dict):
        return problems + ["UISceneConfigurations musi mieć dokładnie jeden wpis dla roli %s" % ROLE]
    entry = entries[0]
    if entry.get("UISceneClassName") != SCENE_CLASS:
        problems.append("UISceneClassName sceny CarPlay musi mieć wartość %s (jest: %r)"
                        % (SCENE_CLASS, entry.get("UISceneClassName")))
    if entry.get("UISceneConfigurationName") != CONFIGURATION:
        problems.append("UISceneConfigurationName musi mieć wartość %s — tej nazwy szuka AppDelegate (jest: %r)"
                        % (CONFIGURATION, entry.get("UISceneConfigurationName")))
    wanted = "%s.%s" % (MODULE if built else "$(PRODUCT_MODULE_NAME)", DELEGATE)
    if entry.get("UISceneDelegateClassName") != wanted:
        problems.append("UISceneDelegateClassName musi mieć wartość %s (jest: %r)"
                        % (wanted, entry.get("UISceneDelegateClassName")))
    return problems


def source_problems():
    """Rzeczy, które widać tylko w źródłach: nazwa klasy delegata i ustawienie generujące pusty manifest."""
    problems = []
    try:
        delegate = open(DELEGATE_SOURCE, encoding="utf-8").read()
    except OSError:
        delegate = ""
    if not re.search(r"\bfinal class %s\b[^{]*\bCPTemplateApplicationSceneDelegate\b" % DELEGATE, delegate):
        problems.append("ios/App/CarPlay/CarPlaySceneDelegate.swift: brak klasy %s zgodnej z "
                        "CPTemplateApplicationSceneDelegate — manifest wskazuje ją po nazwie" % DELEGATE)
    project = open(PROJECT, encoding="utf-8").read()
    if "INFOPLIST_KEY_UIApplicationSceneManifest_Generation" in project:
        problems.append("project.pbxproj: INFOPLIST_KEY_UIApplicationSceneManifest_Generation generuje manifest "
                        "bez sceny CarPlay — manifest ma pochodzić z ios/Config/Info.plist")
    return problems


def main(argv):
    built = len(argv) > 1
    path = argv[1] if built else SOURCE
    try:
        with open(path, "rb") as handle:
            plist = plistlib.load(handle)
    except Exception as error:  # noqa: BLE001
        print("✘ nie da się odczytać %s: %s" % (path, error))
        return 1
    problems = manifest_problems(plist, built)
    if not built:
        problems += source_problems()
    for problem in problems:
        print("✘ " + problem)
    if problems:
        return 1
    print("check_scene_manifest OK: scena CarPlay zadeklarowana (%s)" % ("zbudowana aplikacja" if built else "źródła"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
