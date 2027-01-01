import importlib.util
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("app_source", ROOT / "scripts/app-source.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def release(version, build, body="", **changes):
    name = f"AniNext-{version}-build{build}-unsigned.ipa"
    assets = [{"name": "SHA256SUMS.txt", "size": 9, "browser_download_url": "https://example.com/sums"},
              {"name": name, "size": 1000 + build, "browser_download_url": "https://example.com/" + name}]
    return {"tag_name": "v" + version, "draft": False, "prerelease": False, "published_at": "2026-01-02T03:04:05Z", "body": body, "assets": assets} | changes


class AppSourceTests(unittest.TestCase):
    def test_the_newest_version_is_first_whatever_the_order(self):
        made = module.source("someone/App", [release("0.9.9", 9), release("0.10.2", 12), release("0.10.10", 20)])
        app = made["apps"][0]
        self.assertEqual([entry["version"] for entry in app["versions"]], ["0.10.10", "0.10.2", "0.9.9"])
        self.assertEqual((app["version"], app["size"], app["downloadURL"]), ("0.10.10", 1020, app["versions"][0]["downloadURL"]))
        self.assertEqual(app["versions"][0]["buildVersion"], "20")

    def test_drafts_and_releases_without_an_app_are_left_out(self):
        listed = module.versions([release("1.0", 1, draft=True), release("1.1", 2, prerelease=True), release("1.2", 3, assets=[]), release("0.9", 4)])
        self.assertEqual([entry["version"] for entry in listed], ["0.9"])
        with self.assertRaises(SystemExit):
            module.source("someone/App", [])

    def test_notes_are_plain_text(self):
        body = "# T\n\n## Download\nno\n\n## New since 0.1\n\n**Reader**\n- Opens **faster**, see [the page](https://example.com).\n\n<details>\nold\n</details>\n\n## First launch\nno"
        self.assertEqual(module.notes(body), "Reader\n• Opens faster, see the page.")
        self.assertIsNone(module.notes("## Download\nx"))

    def test_it_fits_the_app_and_the_website(self):
        project = (ROOT / "project.yml").read_text()
        self.assertIn(f"PRODUCT_BUNDLE_IDENTIFIER: {module.BUNDLE}\n", project)
        self.assertEqual(re.search(r"deploymentTarget:\n\s+iOS: '([\d.]+)'", project).group(1), module.MIN_OS)
        app = json.loads(json.dumps(module.source("someone/App", [release("1.0", 1)])))["apps"][0]
        self.assertTrue((ROOT / "website" / app["iconURL"].rsplit("/", 1)[1]).is_file())
        for url in app["screenshotURLs"]:
            self.assertTrue((ROOT / "docs/assets/screenshots" / url.rsplit("/", 1)[1]).is_file(), url)


if __name__ == "__main__":
    unittest.main()
