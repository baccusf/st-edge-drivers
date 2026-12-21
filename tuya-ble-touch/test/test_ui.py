"""Validate all channel layouts and the command schemas used by the driver."""
import json
import re
import sys
import unittest
from itertools import product
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import generate_ui


class PresentationTests(unittest.TestCase):
    def test_channel_titles(self):
        for tag in ("ko", "en"):
            titles = set()
            for cap in generate_ui.capabilities():
                translation = cap.translations[tag]
                title = translation["label"]
                self.assertNotIn("Fingerbot", title)
                self.assertNotIn(title, titles)
                titles.add(title)
                for group in ("attributes", "commands"):
                    self.assertEqual(set(translation[group]), set(cap.spec[group]))
                    for key, item in translation[group].items():
                        self.assertNotEqual(item["label"], key)

    def test_generated_sources_are_current(self):
        outputs = dict(generate_ui.files())
        for path, contents in outputs.items():
            self.assertEqual((ROOT / path).read_text(), contents, path)
        tracked = {str(p.relative_to(ROOT)) for folder in ("profiles", "capabilities")
                   for p in (ROOT / folder).glob("*") if p.is_file() and not p.name.startswith(".")}
        self.assertEqual(set(outputs), tracked)

    def test_all_channel_pairs(self):
        vids = json.loads(generate_ui.VID_FILE.read_text())
        self.assertEqual(len(set(vids.values())), 25)
        expected = {
            "unused": set(),
            "short": {"fingerbotShort", "fingerbotManual"},
            "long": {"fingerbotLong", "fingerbotManual"},
            "click": {"fingerbotShort", "fingerbotLong", "fingerbotManual"},
            "switch": {"switch", "fingerbotSwitch", "fingerbotManual"},
        }
        for a, b in product(expected, repeat=2):
            name = "tuya-ble-touch" if a == b == "unused" else f"touch-{a}-{b}"
            text = (ROOT / "profiles" / (name + ".yml")).read_text()
            self.assertIn(f"  vid: {vids[name]}\n", text)
            self.assertIn("  mnmn: SmartThingsCommunity\n", text)
            config = generate_ui.device_config(a, b)
            self.assertEqual([x["capability"] for x in config["detailView"]],
                             re.findall(r"\{id: ([\w.]+), version: 1\}", text))
            first, second = text.split("  - id: channel2")
            for idx, (layout, mode) in enumerate([(first, a), (second, b)]):
                ids = re.findall(r"\{id: (?:platehouse25043\.)?(\w+), version: 1\}", layout)
                common = {"fingerbotSettings"} | ({"refresh", "battery"} if idx == 0 else set())
                self.assertCountEqual(ids, common | expected[mode], name)
            self.assertEqual(re.findall(r"- name: (\w+)", text), ["ipAddress", "localKey", "childCid"])

    def test_controls_and_routines(self):
        presets = {"Short": ("short", "짧은 터치"), "Long": ("long", "긴 터치")}
        durations = set()
        for suffix in ["Settings", "Short", "Long", "Manual", "Switch"]:
            path = ROOT / "capabilities" / ("fingerbot" + suffix)
            spec = json.loads(path.with_suffix(".json").read_text())
            ui = json.loads(path.with_suffix(".presentation.json").read_text())
            if suffix in presets:
                value, label = presets[suffix]
                self.assertEqual(spec["commands"]["press"]["arguments"][0]["schema"]["enum"], [value])
                button, = [c for c in ui["detailView"] if c["displayType"] == "pushButton"]
                self.assertEqual(button["label"], label)
                self.assertEqual(button["pushButton"], {"command": "press", "argument": value})
                action, = ui["automation"]["actions"]
                self.assertEqual(action["list"]["alternatives"], [{"key": value, "value": label}])
            else:
                self.assertNotIn("press", spec["commands"])
            for item in ui["detailView"]:
                kind = item["displayType"]
                control = item[kind]
                if kind in ("state", "pushButton"):
                    continue
                key = (control["state"] if kind == "list" else control)["value"].split(".")[0]
                setter = spec["attributes"][key]["setter"]
                cmd = control["command"]
                self.assertEqual(cmd if isinstance(cmd, str) else cmd["name"], setter)
                arg, = spec["commands"][setter]["arguments"]
                self.assertEqual(arg["name"], "value")
                self.assertEqual(arg["schema"], spec["attributes"][key]["schema"]["properties"]["value"])
                if key.endswith("Seconds"):
                    durations.add(key)
                    self.assertEqual(kind, "stepper")
                    self.assertEqual(control["step"], 0.1)
                    self.assertEqual(control["range"], [0.1, 10])
        self.assertEqual(durations, {"shortSeconds", "longSeconds", "onSeconds", "offSeconds"})
