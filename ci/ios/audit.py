#!/usr/bin/env python3
"""python3 ci/ios/audit.py iPhone | iPad — tymczasowy cel UI Tests, bez zmian projektu wydania."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from validate_pbxproj import APP_TYPE, Parser, references  # noqa: E402

APP = ROOT / "ios" / "MyMultiParcels.xcodeproj"
TEST = "AccessibilityAuditTests"
KEY_TEST = TEST + "/testAPIKeyVisibilityPreservesEditingAndMasksOnSave"


def openstep(value):
    """Format project.pbxproj. Parser z tools zwraca napisy, słowniki i listy."""
    if isinstance(value, dict):
        return "{\n" + "".join(f"{openstep(k)} = {openstep(v)};\n" for k, v in value.items()) + "}"
    if isinstance(value, list):
        return "(" + ", ".join(map(openstep, value)) + ")"
    return json.dumps(value, ensure_ascii=False)


def make_project(output):
    root = Parser((APP / "project.pbxproj").read_text()).dictionary()
    objects = root["objects"]
    project = objects[root["rootObject"]]
    app_id, = [ref for ref in project["targets"] if objects[ref]["productType"] == APP_TYPE]
    name = objects[app_id]["name"]

    def add(isa, **fields):
        ref = f"41554449{len(objects):016X}"
        if ref in objects:
            raise ValueError(f"Zajęty identyfikator {ref}")
        objects[ref] = dict(isa=isa, **fields)
        return ref

    source = add("PBXFileReference", lastKnownFileType="sourcecode.swift", path="../ci/ios/audit.swift",
                 sourceTree="SOURCE_ROOT")
    product = add("PBXFileReference", explicitFileType="wrapper.cfbundle", includeInIndex="0",
                  path=TEST + ".xctest", sourceTree="BUILT_PRODUCTS_DIR")
    objects[project["mainGroup"]]["children"].append(source)
    objects[project["productRefGroup"]]["children"].append(product)
    phases = [
        add("PBX" + kind + "BuildPhase", buildActionMask="2147483647",
            files=[add("PBXBuildFile", fileRef=source)] if kind == "Sources" else [],
            runOnlyForDeploymentPostprocessing="0")
        for kind in ("Sources", "Frameworks", "Resources")
    ]
    settings = dict(GENERATE_INFOPLIST_FILE="YES", PRODUCT_BUNDLE_IDENTIFIER="com.miho120.MyMultiParcels.Audit",
                    PRODUCT_NAME="$(TARGET_NAME)", SWIFT_VERSION="5.0", TARGETED_DEVICE_FAMILY="1,2",
                    TEST_TARGET_NAME=name, SUPPORTED_PLATFORMS="iphonesimulator")
    configs = [add("XCBuildConfiguration", name=mode, buildSettings=settings) for mode in ("Debug", "Release")]
    config_list = add("XCConfigurationList", buildConfigurations=configs,
                      defaultConfigurationIsVisible="0", defaultConfigurationName="Debug")
    proxy = add("PBXContainerItemProxy", containerPortal=root["rootObject"], proxyType="1",
                remoteGlobalIDString=app_id, remoteInfo=name)
    dependency = add("PBXTargetDependency", target=app_id, targetProxy=proxy)
    target = add("PBXNativeTarget", name=TEST, productName=TEST, productReference=product,
                 productType="com.apple.product-type.bundle.ui-testing", buildConfigurationList=config_list,
                 buildPhases=phases, buildRules=[], dependencies=[dependency])
    project["targets"].append(target)
    project["attributes"]["TargetAttributes"][target] = dict(TestTargetID=app_id, CreatedOnToolsVersion="27.0")

    text = "// !$*UTF8*$!\n" + openstep(root) + "\n"
    if Parser(text).dictionary() != root or set(references(root)) - objects.keys():
        raise ValueError("Niespójny projekt audytu")
    (output / "project.pbxproj").write_text(text)

    # Kopia schematu ze wskazaniem na nowy projekt i z jawnym celem testowym.
    schemes = Path("xcshareddata/xcschemes")
    scheme = ET.parse(APP / schemes / (name + ".xcscheme"))
    for ref in scheme.findall(".//BuildableReference"):
        ref.set("ReferencedContainer", "container:" + output.name)
    entries = scheme.find("./BuildAction/BuildActionEntries")
    entry = ET.SubElement(entries, "BuildActionEntry", buildForTesting="YES", buildForRunning="NO",
                          buildForProfiling="NO", buildForArchiving="NO", buildForAnalyzing="NO")
    action = scheme.find("./TestAction")
    action.attrib.pop("shouldAutocreateTestPlan", None)
    tests = ET.SubElement(ET.SubElement(action, "Testables"), "TestableReference", skipped="NO")
    for parent in (entry, tests):
        ET.SubElement(parent, "BuildableReference", BuildableIdentifier="primary",
                      BlueprintIdentifier=target, BlueprintName=TEST, BuildableName=TEST + ".xctest",
                      ReferencedContainer="container:" + output.name)
    (output / schemes).mkdir(parents=True)
    scheme.write(output / schemes / "Audit.xcscheme", encoding="utf-8", xml_declaration=True)


def destination(family):
    devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
    for runtime, entries in sorted(devices["devices"].items(), reverse=True):
        if ".iOS-" not in runtime:
            continue
        for device in entries:
            if device["name"].startswith(family) and "Duo" not in device["name"]:
                print(f"Symulator {device['name']} ({runtime})", flush=True)
                return "platform=iOS Simulator,id=" + device["udid"]
    raise RuntimeError(f"Brak symulatora {family}")


def summary(result, device, suite=TEST):
    """Nie uznawaj pustego albo pominiętego zestawu testów za udany audyt."""
    data = subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", result])
    (result.parent / "summary.json").write_bytes(data)
    stats = json.loads(data)
    passed, failed = stats["passedTests"], stats["failedTests"]
    if passed or failed:
        # Załączniki do obejrzenia także poza Xcode. Pełny .xcresult pozostaje w artefakcie.
        subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", result,
                        "--output-path", result.with_suffix(".attachments")], check=True)
    expected, title = {
        TEST: (8, "Audyt dostępności i prywatności kluczy API"),
        KEY_TEST: (1, "Podgląd, edycja i zapis kluczy API"),
        "ParcelScrollTests": (4, "Przewijanie listy i szczegółów paczki oraz Multiskrytka"),
        "AccountLogoutTests": (1, "Wylogowanie konta GLS po błędzie synchronizacji"),
    }[suite]
    pending = max(0, expected - passed - failed)
    text = (f"### {title} ({device})\n\n"
            f"Zaliczone testy — {passed}/{expected}. Nieudane — {failed}. Bez wyniku — {pending}. "
            "Raport XCTest i log kompilacji znajdziesz w artefakcie przebiegu.\n")
    print(text)
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
            out.write(text)
    return passed == expected and failed == 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device", choices=["iPhone", "iPad"])
    suites = parser.add_mutually_exclusive_group()
    suites.add_argument("--scroll", action="store_const", const="ParcelScrollTests", dest="suite",
                        help="Sprawdź położenie nagłówka przy przewijaniu listy.")
    suites.add_argument("--logout", action="store_const", const="AccountLogoutTests", dest="suite",
                        help="Sprawdź wylogowanie konta GLS po błędzie synchronizacji.")
    suites.add_argument("--keys", action="store_const", const=KEY_TEST, dest="suite",
                        help="Sprawdź podgląd, dalszą edycję i zapis kluczy API.")
    parser.set_defaults(suite=TEST)
    args = parser.parse_args()
    reports = ROOT / "build" / "audit"
    reports.mkdir(parents=True, exist_ok=True)
    # Wspólny katalog nadrzędny zachowuje względne ścieżki projektu, w tym do pakietu ParcelKit.
    with tempfile.TemporaryDirectory(dir=APP.parent, prefix="Audit", suffix=".xcodeproj") as temp:
        make_project(Path(temp))
        result = reports / (Path(temp).stem + ".xcresult")
        command = [
            "xcodebuild", "test", "-project", temp, "-scheme", "Audit", "-configuration", "Debug",
            f"-only-testing:{TEST}/{args.suite}",
            "-destination", destination(args.device), "-parallel-testing-enabled", "NO",
            "-derivedDataPath", str(ROOT / "build" / "audit-dd"), "-resultBundlePath", str(result),
            "COMPILER_INDEX_STORE_ENABLE=NO",
        ]
        with (reports / "xcodebuild.log").open("w") as log:
            process = subprocess.Popen(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            for line in process.stdout:
                log.write(line)
                if "error:" in line or "Test " in line or "AUDIT" in line or "SCROLL" in line or "** " in line:
                    print(line.rstrip(), flush=True)
            status = process.wait()
        complete = result.exists() and summary(result, args.device, args.suite)
        return status or (0 if complete else 1)


if __name__ == "__main__":
    sys.exit(main())
