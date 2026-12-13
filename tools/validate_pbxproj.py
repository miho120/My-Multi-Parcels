#!/usr/bin/env python3
"""Sprawdza ręcznie pisany project.pbxproj: składnię, komplet referencji i zgodność ze strukturą repozytorium.

Projekt nie jest generowany przez Xcode ani XcodeGen, więc ten skrypt zastępuje „otwórz i zobacz, czy działa”
w środowisku bez macOS. Uruchom: python3 tools/validate_pbxproj.py
"""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "ios")
PROJECT = os.path.join(ROOT, "MyMultiParcels.xcodeproj")
PBXPROJ = os.path.join(PROJECT, "project.pbxproj")
SCHEME = os.path.join(PROJECT, "xcshareddata", "xcschemes", "MyMultiParcels.xcscheme")

KNOWN_ISA = {
    "PBXBuildFile", "PBXContainerItemProxy", "PBXCopyFilesBuildPhase", "PBXFileReference",
    "PBXFileSystemSynchronizedRootGroup", "PBXFrameworksBuildPhase", "PBXGroup", "PBXNativeTarget", "PBXProject",
    "PBXResourcesBuildPhase", "PBXSourcesBuildPhase", "PBXTargetDependency", "XCBuildConfiguration",
    "XCConfigurationList", "XCLocalSwiftPackageReference", "XCSwiftPackageProductDependency",
}
APP_TYPE = "com.apple.product-type.application"
EXTENSION_TYPE = "com.apple.product-type.app-extension"
# Foldery synchronizowane, które kompilują się do więcej niż jednego celu, nie mogą zawierać punktu wejścia.
SYNC_FOLDERS = ("App", "Shared", "Widget")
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
    apps = {k: v for k, v in targets.items() if v.get("productType") == APP_TYPE}
    extensions = {k: v for k, v in targets.items() if v.get("productType") == EXTENSION_TYPE}
    check(len(apps) == 1, "oczekiwano dokładnie jednego celu aplikacji")
    check(len(apps) + len(extensions) == len(targets), "cel o nieznanym productType")
    sync_groups = of("PBXFileSystemSynchronizedRootGroup")
    used_dependencies = []
    all_phases = []
    for target_id, target in targets.items():
        label = target.get("name")
        check(target_id in project.get("targets", []), f"{label}: cel nie jest wymieniony w PBXProject.targets")
        groups = target.get("fileSystemSynchronizedGroups", [])
        check(groups and all(g in sync_groups for g in groups), f"{label}: cel nie wymienia grupy synchronizowanej")
        all_phases += target.get("buildPhases", [])
        phases = [objects.get(p, {}).get("isa") for p in target.get("buildPhases", [])]
        for needed in ("PBXSourcesBuildPhase", "PBXFrameworksBuildPhase", "PBXResourcesBuildPhase"):
            check(needed in phases, f"{label}: cel nie ma fazy {needed}")
        product = objects.get(target.get("productReference"), {})
        wanted = "wrapper.application" if target_id in apps else "wrapper.app-extension"
        check(product.get("explicitFileType") == wanted, f"{label}: produkt ma zły explicitFileType")
        dependencies = target.get("packageProductDependencies", [])
        check(len(dependencies) >= 1, f"{label}: cel nie ma zależności od pakietu")
        used_dependencies += dependencies
        frameworks = [p for p in target.get("buildPhases", []) if objects.get(p, {}).get("isa") == "PBXFrameworksBuildPhase"]
        linked = set()
        for phase in frameworks:
            for build_file in objects[phase].get("files", []):
                linked.add(objects.get(build_file, {}).get("productRef"))
        for dependency in dependencies:
            check(dependency in linked, f"{label}: produkt pakietu {dependency} nie jest w fazie Frameworks (brak productRef)")
    check(len(all_phases) == len(set(all_phases)), "ta sama faza budowania należy do dwóch celów")
    check(len(used_dependencies) == len(set(used_dependencies)), "ten sam obiekt zależności pakietu należy do dwóch celów")

    # Rozszerzenia muszą być zbudowane przed aplikacją i skopiowane do jej katalogu PlugIns.
    for app in apps.values():
        needed = {objects.get(d, {}).get("target") for d in app.get("dependencies", [])}
        embedded = set()
        for phase_id in app.get("buildPhases", []):
            phase = objects.get(phase_id, {})
            if phase.get("isa") == "PBXCopyFilesBuildPhase" and phase.get("dstSubfolderSpec") == "13":
                for build_file in phase.get("files", []):
                    embedded.add(objects.get(build_file, {}).get("fileRef"))
        for extension_id, extension in extensions.items():
            name = extension.get("name")
            check(extension_id in needed, f"aplikacja nie zależy od celu {name}")
            check(extension.get("productReference") in embedded, f"{name} nie jest osadzany w aplikacji (Embed Foundation Extensions)")
    for dependency in of("PBXTargetDependency").values():
        proxy = objects.get(dependency.get("targetProxy"), {})
        check(proxy.get("remoteGlobalIDString") == dependency.get("target"), "PBXContainerItemProxy wskazuje inny cel niż zależność")
        check(proxy.get("containerPortal") == root_id, "PBXContainerItemProxy.containerPortal != projekt")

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

    # Ścieżki grup są względne wobec projektu w ios/, także dla katalogów spoza tego folderu.
    def group_paths(group_id, prefix):
        group = objects[group_id]
        base = os.path.join(prefix, group.get("path", "")) if group.get("path") else prefix
        for child in group.get("children", []):
            item = objects.get(child, {})
            if item.get("isa") == "PBXGroup":
                yield from group_paths(child, base)
            elif item.get("isa") == "PBXFileReference" and item.get("sourceTree") == "<group>":
                yield child, os.path.normpath(os.path.join(base, item.get("path", "")))

    if project.get("mainGroup") in objects:
        paths = dict(group_paths(project["mainGroup"], ""))
        for ref, path in paths.items():
            check(os.path.exists(os.path.join(ROOT, path)), f"plik z projektu nie istnieje: {path}")
            if path.endswith(".xcassets"):
                check(objects[ref].get("lastKnownFileType") == "folder.assetcatalog", f"{path}: zły typ katalogu zasobów")
                check(os.path.isfile(os.path.join(ROOT, path, "Contents.json")), f"{path}: brak Contents.json")

        # Katalogi spoza folderów synchronizowanych wymagają jawnego przypisania do celów.
        for target_id, target in targets.items():
            catalogs = []
            for phase_id in target.get("buildPhases", []):
                phase = objects.get(phase_id, {})
                if phase.get("isa") != "PBXResourcesBuildPhase":
                    continue
                for build_file in phase.get("files", []):
                    path = paths.get(objects.get(build_file, {}).get("fileRef"), "")
                    if path.endswith(".xcassets"):
                        catalogs.append(path)
            expected = ["../shared/Assets/Logos.xcassets"]
            if target_id in apps:
                expected.append("../shared/Assets/Assets.xcassets")
            check(sorted(catalogs) == sorted(expected), f"{target.get('name')}: błędne katalogi w Resources: {catalogs}")

    configurations = of("XCBuildConfiguration")
    for config_list in of("XCConfigurationList").values():
        names = sorted(objects[c].get("name") for c in config_list.get("buildConfigurations", []) if c in objects)
        check(names == ["Debug", "Release"], f"lista konfiguracji bez pary Debug/Release: {names}")
    versions = set()
    for target_id, target in targets.items():
        is_extension = target_id in extensions
        for config_id in objects.get(target.get("buildConfigurationList"), {}).get("buildConfigurations", []):
            config = configurations.get(config_id, {})
            settings = config.get("buildSettings", {})
            name = f"{target.get('name')} {config.get('name')}"
            versions.add((config.get("name"), settings.get("MARKETING_VERSION"), settings.get("CURRENT_PROJECT_VERSION"),
                          settings.get("IPHONEOS_DEPLOYMENT_TARGET")))
            check("baseConfigurationReference" in config, f"{name}: brak baseConfigurationReference (Signing.xcconfig)")
            for key in ("INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS"):
                path = settings.get(key, "")
                check(os.path.isfile(os.path.join(ROOT, path)), f"{name}: {key} wskazuje nieistniejący plik {path}")
                check(not path.startswith(tuple(f + "/" for f in SYNC_FOLDERS)), f"{name}: {key} nie może leżeć w folderze synchronizowanym")
            check(settings.get("GENERATE_INFOPLIST_FILE") == "YES", f"{name}: GENERATE_INFOPLIST_FILE != YES")
            check(settings.get("TARGETED_DEVICE_FAMILY") == "1,2", f"{name}: aplikacja ma być na iPhone'a i iPada (1,2)")
            check(settings.get("SWIFT_VERSION") == "5.0", f"{name}: SWIFT_VERSION != 5.0")
            if is_extension:
                # Identyfikator rozszerzenia musi zaczynać się od identyfikatora aplikacji.
                check(settings.get("PRODUCT_BUNDLE_IDENTIFIER", "").startswith("$(inherited)."),
                      f"{name}: identyfikator rozszerzenia ma mieć postać $(inherited).Nazwa")
                check(settings.get("SKIP_INSTALL") == "YES", f"{name}: rozszerzenie wymaga SKIP_INSTALL = YES")
                check("@executable_path/../../Frameworks" in settings.get("LD_RUNPATH_SEARCH_PATHS", []),
                      f"{name}: brak ścieżki @executable_path/../../Frameworks")
                plist = open(os.path.join(ROOT, settings.get("INFOPLIST_FILE", "")), encoding="utf-8").read()
                check("NSExtensionPointIdentifier" in plist, f"{name}: Info.plist rozszerzenia bez NSExtensionPointIdentifier")
            else:
                check("PRODUCT_BUNDLE_IDENTIFIER" not in settings, f"{name}: identyfikator pakietu ma pochodzić z Signing.xcconfig")
                # iPad z wielozadaniowością wymaga wszystkich czterech orientacji (inaczej App Store odrzuca build),
                # a iPhone Duo po otwarciu ma ekran szerszy niż wyższy — bez orientacji poziomej układ by się nie obrócił.
                ipad = settings.get("INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad", "").split()
                iphone = settings.get("INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone", "").split()
                all_four = {"UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown",
                            "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"}
                check(set(ipad) == all_four, f"{name}: iPad musi obsługiwać wszystkie cztery orientacje")
                check({"UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft",
                       "UIInterfaceOrientationLandscapeRight"} <= set(iphone),
                      f"{name}: iPhone musi obsługiwać orientację pionową i obie poziome")
                check("INFOPLIST_KEY_UISupportedInterfaceOrientations" not in settings,
                      f"{name}: orientacje ustawiamy osobno dla iPhone'a i iPada")
            entitlements = open(os.path.join(ROOT, settings.get("CODE_SIGN_ENTITLEMENTS", "")), encoding="utf-8").read()
            check("com.apple.security.application-groups" in entitlements, f"{name}: brak grupy aplikacji w uprawnieniach")
            # Dzięki temu automatyczne podpisywanie samo rejestruje grupę aplikacji na koncie dewelopera.
            check(settings.get("REGISTER_APP_GROUPS") == "YES", f"{name}: brak REGISTER_APP_GROUPS = YES")
            # Ustawienie w celu wygrałoby z plikiem xcconfig i CI nie mogłoby przełączyć podpisu na ręczny.
            for key in ("CODE_SIGN_STYLE", "CODE_SIGN_IDENTITY", "PROVISIONING_PROFILE_SPECIFIER", "DEVELOPMENT_TEAM"):
                check(key not in settings, f"{name}: {key} ma pochodzić z Signing.xcconfig, nie z ustawień celu")
            for forbidden in ("SWIFT_DEFAULT_ACTOR_ISOLATION", "SWIFT_APPROACHABLE_CONCURRENCY"):
                check(forbidden not in settings, f"{name}: {forbidden} nie powinno być ustawione")

    # Aplikacja i rozszerzenie muszą mieć te same numery wersji (inaczej App Store Connect odrzuci build).
    for configuration in ("Debug", "Release"):
        check(len({v for v in versions if v[0] == configuration}) == 1, f"{configuration}: cele mają różne wersje")

    scheme = open(SCHEME, encoding="utf-8").read()
    blueprints = set(re.findall(r'BlueprintIdentifier = "([0-9A-F]+)"', scheme))
    check(blueprints == set(apps.keys()), f"BlueprintIdentifier w schemacie ({blueprints}) != identyfikator celu aplikacji")

    signing = open(os.path.join(ROOT, "Config", "Signing.xcconfig"), encoding="utf-8").read()
    for key in ("PRODUCT_BUNDLE_IDENTIFIER", "APP_GROUP_IDENTIFIER", "DEVELOPMENT_TEAM", "CODE_SIGN_STYLE"):
        check(re.search(rf"^{key}\s*=", signing, re.M) is not None, f"Signing.xcconfig: brak {key}")
    check(re.search(r"^CODE_SIGN_STYLE\s*=\s*Automatic\s*$", signing, re.M) is not None,
          "Signing.xcconfig: domyślny styl podpisu ma być Automatic")
    check(signing.index("CODE_SIGN_STYLE") < signing.index('#include? "Local.xcconfig"'),
          "Signing.xcconfig: CODE_SIGN_STYLE musi stać przed #include? Local.xcconfig (inaczej go nadpisze)")

    # Pliki, których nie wolno trzymać w folderach synchronizowanych (zdublowałyby produkty budowania),
    # i punkty wejścia: `@main` wolno mieć tylko w folderze należącym do jednego celu.
    membership = {}
    for target in targets.values():
        for group_id in target.get("fileSystemSynchronizedGroups", []):
            membership.setdefault(objects.get(group_id, {}).get("path"), []).append(target.get("name"))
    for folder in SYNC_FOLDERS:
        check(folder in membership, f"folder {folder}/ nie należy do żadnego celu")
        mains = 0
        for directory, _, files in os.walk(os.path.join(ROOT, folder)):
            for name in files:
                path = os.path.join(directory, name)
                if name.endswith(".plist") or name.endswith(".entitlements"):
                    errors.append(f"{os.path.relpath(path, ROOT)}: ten plik musi leżeć w ios/Config/")
                if name.endswith(".swift") and re.search(r"^@main\b", open(path, encoding="utf-8").read(), re.M):
                    mains += 1
        if len(membership.get(folder, [])) > 1:
            check(mains == 0, f"{folder}/ jest wspólny dla kilku celów, a zawiera @main")
        else:
            check(mains == 1, f"{folder}/ powinien mieć dokładnie jeden punkt wejścia @main (jest {mains})")

    if errors:
        print("project.pbxproj — znalezione problemy:")
        for message in errors:
            print(f"  - {message}")
        return 1
    names = ", ".join(sorted(t["name"] for t in targets.values()))
    print(f"project.pbxproj OK: {len(objects)} obiektów, cele: {names}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
