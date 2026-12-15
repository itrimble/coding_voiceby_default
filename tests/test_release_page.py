"""Keep the standalone Mac download, updater, and public guide in sync."""

import json
import re
import subprocess
import unittest
import xml.etree.ElementTree as ET
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / "docs"
REPO = "https://github.com/itrimble/coding_voiceby_default"


class Guide(HTMLParser):
    def __init__(self):
        super().__init__()
        self.tags = []
        self.html = (DOCS / "index.html").read_text()
        self.feed(self.html)
        self.close()

    def handle_starttag(self, tag, attrs):
        self.tags.append((tag, dict(attrs)))


class ReleasePageTests(unittest.TestCase):
    def setUp(self):
        self.guide = Guide()
        self.build = (ROOT / "scripts/build-voiceby.sh").read_text()

    def test_sections_media_and_local_assets(self):
        ids = [attrs["id"] for _, attrs in self.guide.tags if "id" in attrs]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertTrue({"install", "controls", "models", "updates", "privacy", "support", "verify"} <= set(ids))
        for tag, attrs in self.guide.tags:
            if tag == "img":
                self.assertIn("alt", attrs)
            for key in ("href", "src", "srcset"):
                if key not in attrs:
                    continue
                url = urlsplit(attrs[key])
                if url.netloc:
                    self.assertEqual(url.scheme, "https")
                    self.assertTrue(tag == "a" or attrs.get("rel") == "canonical", attrs[key])
                elif url.path:
                    asset = (DOCS / url.path).resolve()
                    self.assertTrue(asset.is_relative_to(DOCS) and asset.is_file(), attrs[key])
                elif url.fragment:
                    self.assertIn(url.fragment, ids)
        self.assertTrue((DOCS / ".nojekyll").exists())

    def test_download_matches_bundle_and_readme(self):
        version = re.search(r"<key>CFBundleShortVersionString</key><string>([^<]+)", self.build)[1]
        data = json.loads(re.search(r'<script type="application/ld\+json">(.*?)</script>',
                                    self.guide.html, re.S)[1])
        zip_url = f"{REPO}/releases/download/v{version}/Voice-by-Default-{version}-arm64.zip"
        self.assertEqual(data["softwareVersion"], version)
        self.assertEqual(data["downloadUrl"], zip_url)
        self.assertEqual(data["offers"]["price"], "0")
        self.assertIn(data["url"], ET.parse(DOCS / "sitemap.xml").findtext(".//{*}loc"))
        self.assertIn(zip_url, (ROOT / "README.md").read_text())
        links = [attrs.get("href") for tag, attrs in self.guide.tags if tag == "a"]
        self.assertGreaterEqual(links.count(zip_url), 2)
        for target in ("https://remnantsecurity.gumroad.com/l/voice-by-default",
                       "https://apps.remnantsecurity.com/voice-by-default/#tour"):
            self.assertIn(target, links)
            self.assertIn(target, (ROOT / "README.md").read_text())
        self.assertIn(f"{REPO}/releases/download/v{version}/SHA256SUMS", links)
        self.assertRegex(self.guide.html, r'id="checksum">[0-9a-f]{64}<')
        self.assertTrue((ROOT / "VOICE-STACK.md").is_file())

    def test_updater_uses_signed_feed_and_opt_in_checks(self):
        feed = f"{REPO}/releases/latest/download/appcast.xml"
        self.assertIn(feed, (ROOT / "app/VoiceApp/Sources/VoiceBy/AppUpdates.swift").read_text())
        self.assertIn(f"<key>SUFeedURL</key><string>{feed}</string>", self.build)
        for key in ("SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction", "SURequireFeedBundleIdentifier"):
            self.assertIn(f"<key>{key}</key><true/>", self.build)
        for key in ("SUEnableAutomaticChecks", "SUAllowsAutomaticUpdates", "SUSendProfileInfo"):
            self.assertIn(f"<key>{key}</key><false/>", self.build)

    def test_chooser_on_first_load_and_after_changes(self):
        # The real script reads the four select values and writes into an accessible output.
        runner = """
        const assert = require('node:assert/strict')
        const result = {}
        const inputs = {language:'en', memory:'large', storage:'yes', apple:'yes'}
        let refresh
        const form = {
          querySelectorAll: () => Object.entries(inputs).map(([id, value]) => ({id, value})),
          querySelector: () => result,
          addEventListener: (name, fn) => { if (name === 'change') refresh = fn }
        }
        global.document = {querySelector: () => form, querySelectorAll: () => []}
        global.window = {addEventListener: () => {}}
        require('./guide.js')
        assert.match(result.textContent, /Parakeet v2/)
        assert.equal(form.hidden, false)
        inputs.language = 'eu'
        refresh()
        assert.match(result.textContent, /Parakeet v3/)
        inputs.memory = 'small'
        refresh()
        assert.match(result.textContent, /Apple/)
        inputs.apple = 'no'
        refresh()
        assert.match(result.textContent, /Parakeet v3/)
        inputs.storage = 'no'
        refresh()
        assert.match(result.textContent, /No compatible/)
        inputs.language = 'other'
        inputs.storage = 'yes'
        refresh()
        assert.match(result.textContent, /No compatible/)
        """
        subprocess.run(["node", "-e", runner], check=True, cwd=DOCS)
