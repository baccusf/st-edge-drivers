"""Validate both channel profiles and SmartThings touch commands offline."""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class PresentationTests(unittest.TestCase):
    def setUp(self):
        caps = ROOT / "capabilities"
        self.cap = json.loads((caps / "fingerbotTouch.json").read_text())
        self.ui = json.loads((caps / "fingerbotTouch.presentation.json").read_text())
        self.profile = (ROOT / "profiles/tuya-ble-touch.yml").read_text()

    def test_detail_and_routines(self):
        arg, = self.cap["commands"]["press"]["arguments"]
        self.assertEqual(arg["name"], "value")
        self.assertEqual(arg["schema"]["enum"], ["click", "short", "long"])
        buttons = [item["pushButton"] for item in self.ui["detailView"]
                   if item["displayType"] == "pushButton"]
        self.assertEqual(buttons, [{"command": "press", "argument": k}
                                   for k in arg["schema"]["enum"]])
        action, = self.ui["automation"]["actions"]
        self.assertEqual(action["list"]["command"], "press")
        self.assertEqual([a["key"] for a in action["list"]["alternatives"]], arg["schema"]["enum"])
        condition, = self.ui["automation"]["conditions"]
        self.assertEqual(condition["list"]["value"], "mode.value")
        modes = self.cap["attributes"]["mode"]["schema"]["properties"]["value"]["enum"]
        self.assertCountEqual([a["key"] for a in condition["list"]["alternatives"]], modes)

    def test_channels(self):
        components, prefs = self.profile.split("preferences:")
        for i, channel in enumerate(["main", "channel2"], 1):
            section = components.split("  - id: " + channel + "\n")[1].split("\n  - id: ")[0]
            self.assertIn("id: switch\n", section)
            self.assertIn("id: platehouse25043." + self.cap["id"], section)
            for key, default in (("mode", "unused"), ("autoResetMinutes", 0), ("onMs", 500), ("offMs", 2000),
                                 ("shortMs", 500), ("longMs", 2000), ("invert", "keep"),
                                 ("touchControl", "keep")):
                entry = prefs.split(f"name: {key}{i}\n")[1].split("  - name:")[0]
                self.assertIn(f"default: {default}\n", entry)
        self.assertEqual(components.count("id: battery\n"), 1)
        self.assertEqual(components.count("id: refresh\n"), 1)
