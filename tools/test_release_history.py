import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from tools import release_history as history


class CatalogTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        (self.root / history.CATALOG).mkdir(parents=True)
        (self.root / history.OUTPUT).parent.mkdir(parents=True)
        for platform, (path, _) in history.PROJECTS.items():
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
            value = ('MARKETING_VERSION = 1.0;\n' * 4 if platform == "ios" else 'versionName = "1.0"\n')
            (self.root / path).write_text(value)
        self.first = self.draft("1.0", ["ios", "android"])
        history.install(self.root, self.first)

    def draft(self, version, platforms):
        file = self.root / "draft.json"
        content = dict(version=version, platforms=platforms, icons=["parcel"],
                       notes={lang: ['Otwórz "Paczki".'] for lang in history.LANGUAGES})
        file.write_text(json.dumps(content))
        return file

    def test_builds_and_trailing_zeros_never_duplicate_a_release(self):
        entries, current = history.load(self.root), history.installed_versions(self.root)
        self.assertEqual(history.plan(entries, current), {})
        self.assertEqual(history.plan(entries, current, "1.0.0"), {})
        self.assertEqual(history.plan(entries, current, "1.1"), {"1.1": ["ios", "android"]})
        with self.assertRaises(ValueError):
            history.install(self.root, self.draft("1.0.0", ["ios"]))

    def test_platform_release_updates_only_the_relevant_project(self):
        history.install(self.root, self.draft("1.2", ["ios"]))
        self.assertEqual(history.installed_versions(self.root), {"ios": "1.2", "android": "1.0"})
        entries = history.load(self.root)
        self.assertEqual(history.plan(entries, {"ios": "1.2", "android": "1.2"}), {"1.2": ["android"]})
        history.install(self.root, self.draft("1.2", ["android"]))
        history.install(self.root, self.draft("1.10", ["ios", "android"]))
        entries = history.load(self.root)
        self.assertEqual([entry["version"] for entry in entries], ["1.10", "1.2", "1.2", "1.0"])
        source = (self.root / history.OUTPUT).read_text()
        self.assertIn(r'\"Paczki\"', source)
        self.assertIn("icons: [.parcel]", source)
        self.assertEqual(source, history.render(entries))
        self.assertFalse(history.plan(entries, history.installed_versions(self.root)))

    def test_rejects_invalid_versions_and_incomplete_translations(self):
        for text in ["../", "1.01", "1.0-beta", "1.2.3.4", "1.0\n"]:
            with self.assertRaises(ValueError):
                history.number(text)
        draft = self.draft("1.1", ["android"])
        content = json.loads(draft.read_text())
        del content["notes"]["de"]
        draft.write_text(json.dumps(content))
        with self.assertRaises(ValueError):
            history.install(self.root, draft)
        self.assertEqual(history.installed_versions(self.root)["android"], "1.0")

    def test_apple_copy_tracks_the_ios_version_and_rejects_stale_translations(self):
        history.install(self.root, self.draft("1.1", ["ios"]))
        history.install(self.root, self.draft("1.2", ["android"]))
        entries = history.load(self.root)
        entries[0]["notes"]["pl"] = ["Wersja na Androida."]
        entries[1]["notes"]["pl"] = ["Nowa prognoza dostawy.", "Nowy widok listy."]
        with self.assertRaisesRegex(ValueError, "Stale iOS"):
            history.apple_notes(self.root, entries)
        history.apple_notes(self.root, entries, write=True)
        history.apple_notes(self.root, entries)
        listing = self.root / "store/apple/listing/pl/whats_new.txt"
        self.assertEqual(listing.read_text(), "- Nowa prognoza dostawy.\n- Nowy widok listy.\n")

    def test_rejects_unknown_or_misaligned_icons_before_rendering_swift(self):
        draft = self.draft("1.1", ["ios"])
        entry = json.loads(draft.read_text())
        for icons in [None, [], "parcel", ["unknown"], ["scan", "recipient"], [{}], ["scan], notes: []"]]:
            with self.subTest(icons=icons), self.assertRaises(ValueError):
                history.validate(dict(entry, icons=icons))
        entry["notes"]["en"].append("Second item")
        with self.assertRaises(ValueError):
            history.validate(entry)


if __name__ == "__main__":
    unittest.main()
