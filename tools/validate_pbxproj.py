#!/usr/bin/env python3
"""Sprawdza ręcznie pisany project.pbxproj: składnię, komplet referencji i zgodność ze strukturą repozytorium.

Projekt nie jest generowany przez Xcode ani XcodeGen, więc ten skrypt zastępuje „otwórz i zobacz, czy działa”
w środowisku bez macOS. Uruchom: python3 tools/validate_pbxproj.py
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT = os.path.join(ROOT, "MyMultiParcels.xcodeproj")
PBXPROJ = os.path.join(PROJECT, "project.pbxproj")
SCHEME = os.path.join(PROJECT, "xcshareddata", "xcschemes", "MyMultiParcels.xcscheme")

KNOWN_ISA = {
    "PBXBuildFile", "PBXFileReference", "PBXFileSystemSynchronizedRootGroup", "PBXFrameworksBuildPhase", "PBXGroup",
    "PBXNativeTarget", "PBXProject", "PBXResourcesBuildPhase", "PBXSourcesBuildPhase", "XCBuildConfiguration",
    "XCConfigurationList", "XCLocalSwiftPackageReference", "XCSwiftPackageProductDependency",
}
UNQUOTED = re.compile(r"[A-Za-z0-9_./$]+")
OBJECT_ID = re.compile(r"^[0-9A-F]{24}$")


class ParseError(Exception):
    pass


class Parser:
    def __init__(self, text):
        self.text = text
        self.pos = 0

    def error(self, message):
        line = self.text.count("\n", 0, self.pos) + 1
        raise ParseError(f"wiersz {line}: {message}")

    def skip(self):
        while self.pos < len(self.text):
            if self.text[self.pos].isspace():
                self.pos += 1
            elif self.text.startswith("/*", self.pos):
                end = self.text.find("*/", self.pos)
                if end < 0:
                    self.error("niezamknięty komentarz")
                self.pos = end + 2
            elif self.text.startswith("//", self.pos):
                end = self.text.find("\n", self.pos)
                self.pos = len(self.text) if end < 0 else end
            else:
                return

    def expect(self, char):
        self.skip()
        if not self.text.startswith(char, self.pos):
            found = self.text[self.pos:self.pos + 20].replace("\n", "\\n")
            self.error(f"oczekiwano '{char}', jest '{found}'")
        self.pos += len(char)

    def value(self):
        self.skip()
        char = self.text[self.pos]
        if char == "{":
            return self.dictionary()
        if char == "(":
            return self.array()
        return self.string()

    def string(self):
        self.skip()
        if self.text[self.pos] == '"':
            self.pos += 1
            out = []
            while True:
                if self.pos >= len(self.text):
                    self.error("niezamknięty cudzysłów")
                char = self.text[self.pos]
                if char == "\\":
                    out.append(self.text[self.pos + 1])
                    self.pos += 2
                elif char == '"':
                    self.pos += 1
                    return "".join(out)
                else:
                    out.append(char)
                    self.pos += 1
        match = UNQUOTED.match(self.text, self.pos)
        if not match:
            found = self.text[self.pos:self.pos + 20].replace("\n", "\\n")
            self.error(f"wartość wymaga cudzysłowu albo jest pusta: '{found}'")
        self.pos = match.end()
        return match.group(0)

    def dictionary(self):
        self.expect("{")
        result = {}
        while True:
            self.skip()
            if self.text.startswith("}", self.pos):
                self.pos += 1
                return result
            key = self.string()
            self.expect("=")
            value = self.value()
            self.expect(";")
            if key in result:
                self.error(f"zdublowany klucz {key}")
            result[key] = value

    def array(self):
        self.expect("(")
        result = []
        while True:
            self.skip()
            if self.text.startswith(")", self.pos):
                self.pos += 1
                return result
            result.append(self.value())
            self.skip()
            if self.text.startswith(",", self.pos):
                self.pos += 1
            elif not self.text.startswith(")", self.pos):
                self.error("oczekiwano ',' albo ')'")


def references(value):
    if isinstance(value, str):
        if OBJECT_ID.match(value):
            yield value
    elif isinstance(value, list):
        for item in value:
            yield from references(item)
    elif isinstance(value, dict):
        for key, item in value.items():
            if OBJECT_ID.match(key):
                yield key
            yield from references(item)


def main():
    errors = []

    def check(condition, message):
        if not condition:
            errors.append(message)

    text = open(PBXPROJ, encoding="utf-8").read()
    check(text.startswith("// !$*UTF8*$!"), "brak nagłówka // !$*UTF8*$!")
    try:
        parser = Parser(text)
        root = parser.dictionary()
        parser.skip()
        check(parser.pos == len(text), "śmieci po zamykającym nawiasie")
    except ParseError as error:
        print(f"BŁĄD składni project.pbxproj: {error}")
        return 1

    objects = root.get("objects", {})
    check(int(root.get("objectVersion", "0")) >= 77, "objectVersion < 77 (foldery synchronizowane wymagają 77)")
    for object_id, obj in objects.items():
        check(OBJECT_ID.match(object_id) is not None, f"zły identyfikator obiektu {object_id}")
        check(obj.get("isa") in KNOWN_ISA, f"{object_id}: nieznane isa {obj.get('isa')}")
        for ref in references({k: v for k, v in obj.items() if k not in ("buildSettings",)}):
            check(ref in objects, f"{object_id} ({obj.get('isa')}): referencja do nieistniejącego obiektu {ref}")

    def of(isa):
        return {k: v for k, v in objects.items() if v.get("isa") == isa}

    root_id = root.get("rootObject")
    check(objects.get(root_id, {}).get("isa") == "PBXProject", "rootObject nie wskazuje PBXProject")
    project = objects.get(root_id, {})
    check(project.get("preferredProjectObjectVersion") == "77", "brak preferredProjectObjectVersion = 77")

    targets = of("PBXNativeTarget")
    check(len(targets) == 1, "oczekiwano dokładnie jednego celu")
    sync_groups = of("PBXFileSystemSynchronizedRootGroup")
    for target_id, target in targets.items():
        check(target_id in project.get("targets", []), "cel nie jest wymieniony w PBXProject.targets")
        groups = target.get("fileSystemSynchronizedGroups", [])
        check(groups and all(g in sync_groups for g in groups), "cel nie wymienia grupy synchronizowanej")
        phases = [objects.get(p, {}).get("isa") for p in target.get("buildPhases", [])]
        for needed in ("PBXSourcesBuildPhase", "PBXFrameworksBuildPhase", "PBXResourcesBuildPhase"):
            check(needed in phases, f"cel nie ma fazy {needed}")
        check(target.get("productType") == "com.apple.product-type.application", "zły productType")
        dependencies = target.get("packageProductDependencies", [])
        check(len(dependencies) >= 1, "cel nie ma zależności od pakietu")
        frameworks = [p for p in target.get("buildPhases", []) if objects.get(p, {}).get("isa") == "PBXFrameworksBuildPhase"]
        linked = set()
        for phase in frameworks:
            for build_file in objects[phase].get("files", []):
                linked.add(objects.get(build_file, {}).get("productRef"))
        for dependency in dependencies:
            check(dependency in linked, f"produkt pakietu {dependency} nie jest w fazie Frameworks (brak productRef)")

    for group in sync_groups.values():
        path = os.path.join(ROOT, group.get("path", ""))
        check(os.path.isdir(path), f"folder synchronizowany nie istnieje: {group.get('path')}")

    package_text = ""
    for reference in of("XCLocalSwiftPackageReference").values():
        manifest = os.path.join(ROOT, reference.get("relativePath", ""), "Package.swift")
        check(os.path.isfile(manifest), f"brak Package.swift pod {reference.get('relativePath')}")
        if os.path.isfile(manifest):
            package_text += open(manifest, encoding="utf-8").read()
    for dependency in of("XCSwiftPackageProductDependency").values():
        name = dependency.get("productName", "")
        check(f'.library(name: "{name}"' in package_text, f"pakiet nie ma produktu {name}")

    # Pliki z grupy Config muszą istnieć.
    def group_paths(group_id, prefix):
        group = objects[group_id]
        base = os.path.join(prefix, group.get("path", "")) if group.get("path") else prefix
        for child in group.get("children", []):
            item = objects.get(child, {})
            if item.get("isa") == "PBXGroup":
                yield from group_paths(child, base)
            elif item.get("isa") == "PBXFileReference" and item.get("sourceTree") == "<group>":
                yield os.path.join(base, item.get("path", ""))

    if project.get("mainGroup") in objects:
        for path in group_paths(project["mainGroup"], ""):
            check(os.path.exists(os.path.join(ROOT, path)), f"plik z projektu nie istnieje: {path}")

    configurations = of("XCBuildConfiguration")
    for config_list in of("XCConfigurationList").values():
        names = sorted(objects[c].get("name") for c in config_list.get("buildConfigurations", []) if c in objects)
        check(names == ["Debug", "Release"], f"lista konfiguracji bez pary Debug/Release: {names}")
    target_lists = [t.get("buildConfigurationList") for t in targets.values()]
    for list_id in target_lists:
        for config_id in objects.get(list_id, {}).get("buildConfigurations", []):
            config = configurations.get(config_id, {})
            settings = config.get("buildSettings", {})
            name = config.get("name")
            check("baseConfigurationReference" in config, f"{name}: brak baseConfigurationReference (Signing.xcconfig)")
            for key in ("INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS"):
                path = settings.get(key, "")
                check(os.path.isfile(os.path.join(ROOT, path)), f"{name}: {key} wskazuje nieistniejący plik {path}")
                check(not path.startswith("App/"), f"{name}: {key} nie może leżeć w folderze synchronizowanym App/")
            check(settings.get("GENERATE_INFOPLIST_FILE") == "YES", f"{name}: GENERATE_INFOPLIST_FILE != YES")
            check(settings.get("TARGETED_DEVICE_FAMILY") == "1", f"{name}: aplikacja ma być tylko na iPhone'a")
            check(settings.get("SWIFT_VERSION") == "5.0", f"{name}: SWIFT_VERSION != 5.0")
            check("PRODUCT_BUNDLE_IDENTIFIER" not in settings, f"{name}: identyfikator pakietu ma pochodzić z Signing.xcconfig")
            for forbidden in ("SWIFT_DEFAULT_ACTOR_ISOLATION", "SWIFT_APPROACHABLE_CONCURRENCY"):
                check(forbidden not in settings, f"{name}: {forbidden} nie powinno być ustawione")

    scheme = open(SCHEME, encoding="utf-8").read()
    blueprints = set(re.findall(r'BlueprintIdentifier = "([0-9A-F]+)"', scheme))
    check(blueprints == set(targets.keys()), f"BlueprintIdentifier w schemacie ({blueprints}) != identyfikator celu")

    # Pliki, których nie wolno trzymać w App/ (zdublowałyby produkty budowania).
    for directory, _, files in os.walk(os.path.join(ROOT, "App")):
        for name in files:
            if name == "Info.plist" or name.endswith(".entitlements"):
                errors.append(f"{os.path.relpath(os.path.join(directory, name), ROOT)}: ten plik musi leżeć w Config/")

    if errors:
        print("project.pbxproj — znalezione problemy:")
        for message in errors:
            print(f"  - {message}")
        return 1
    print(f"project.pbxproj OK: {len(objects)} obiektów, cel {next(iter(targets.values()))['name']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
