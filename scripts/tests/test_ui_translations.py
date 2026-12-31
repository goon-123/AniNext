import importlib.util
import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("translations", ROOT / "scripts/translations.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class TranslationTests(unittest.TestCase):
    def test_the_apps_files_match_the_translations(self):
        run = subprocess.run([sys.executable, ROOT / "scripts/translations.py", "check"], capture_output=True, text=True)
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)

    def test_views_get_a_key_for_whole_numbers_and_for_texts(self):
        entries = module.swiftui_entries("%@ of %@", "%2$@: %1$@")
        self.assertEqual(entries["%lld of %@"], "%2$@: %1$lld")
        self.assertEqual(len(entries), 4)
        self.assertEqual(module.swiftui_entries("Save", "Guardar"), {"Save": "Guardar"})

    def test_spaces_at_the_ends_stay(self):
        for language in module.languages():
            words = json.loads((ROOT / f"Translations/{language}.json").read_text(encoding="utf-8"))
            for english, text in words.items():
                self.assertTrue(text.strip(), english)
                self.assertEqual(english.endswith(" "), text.endswith(" "), f"{language}: {english!r}")
