"""Build static SmartThings profiles for all channel combinations, using only stdlib."""
import argparse
import json
import subprocess
import tempfile
from itertools import product
from pathlib import Path

ROOT = Path(__file__).resolve().parent
NS = "platehouse25043."
VID_FILE = ROOT / "presentation_ids.json"
MODES = {
    "unused": "미사용",
    "click": "Click · 짧은 터치와 긴 터치",
    "short": "Click · 짧은 터치만",
    "long": "Click · 긴 터치만",
    "switch": "Switch · ON / OFF",
}
FLAGS = {"keep": "기기 설정 유지", "on": "켜기", "off": "끄기"}
TITLES = {
    "Settings": ("사용 모드 및 상태", "Mode and status"),
    "Switch": ("스위치 동작 설정", "Switch behavior"),
    "Manual": ("본체 수동 터치", "Manual touch control"),
    "Short": ("짧은 터치", "Short press"),
    "Long": ("긴 터치", "Long press"),
}
ENGLISH = {
    "mode": "Operating mode", "notice": "Status", "touchControl": "Allow manual touch",
    "onSeconds": "ON duration (s)", "offSeconds": "OFF duration (s)",
    "shortSeconds": "Short press duration (s)", "longSeconds": "Long press duration (s)",
    "autoResetMinutes": "Auto reset (min, 0 disables)", "invert": "Invert switch",
    "unused": "Disabled", "short": "Short press only", "long": "Long press only",
    "click": "Short and long presses", "switch": "Switch", "keep": "Keep device setting",
    "on": "On", "off": "Off",
}


def view(label, kind, body):
    return {"label": label, "displayType": kind, kind: body}


class Capability:
    def __init__(self, suffix):
        self.name = "fingerbot" + suffix
        self.translations = {
            tag: dict(tag=tag, label=title, attributes={}, commands={})
            for tag, title in zip(("ko", "en"), TITLES[suffix])
        }
        self.spec = dict(id=self.name, name="Fingerbot " + suffix, attributes={}, commands={})
        self.ui = dict(dashboard=dict(states=[], actions=[]), detailView=[],
                       automation=dict(conditions=[], actions=[]))

    def command(self, name, schema):
        self.spec["commands"][name] = dict(
            name=name, arguments=[dict(name="value", optional=False, schema=schema)])

    def field(self, key, label, options=None):
        cmd = "set" + key[0].upper() + key[1:]
        ref = key + ".value"
        if options:
            schema = dict(type="string", enum=list(options))
            choices = [dict(key=k, value=v) for k, v in options.items()]
            control = view(label, "list", dict(
                state=dict(value=ref, alternatives=choices),
                command=dict(name=cmd, argumentType="string", alternatives=choices)))
            if key == "mode":
                self.ui["dashboard"]["states"].append(dict(label="{{mode.value}}", alternatives=choices))
                self.ui["automation"]["conditions"].append(view(
                    label, "list", dict(value=ref, valueType="string", alternatives=choices)))
        elif key == "notice":
            schema = dict(type="string")
            control = view(label, "state", dict(label="{{notice.value}}"))
        elif key == "autoResetMinutes":
            schema = dict(type="integer", minimum=0, maximum=1440)
            control = view(label, "numberField", dict(command=cmd, value=ref, range=[0, 1440]))
        else:
            schema = dict(type="number", minimum=0.1, maximum=10)
            control = view(label, "stepper", dict(command=dict(name=cmd), value=ref,
                                                  range=[0.1, 10], step=0.1))
        attr = dict(schema=dict(type="object", properties=dict(value=schema),
                                additionalProperties=False, required=["value"]))
        if key != "notice":
            attr["setter"] = cmd
            self.command(cmd, schema)
        self.spec["attributes"][key] = attr
        self.ui["detailView"].append(control)
        for tag, translation in self.translations.items():
            title = label if tag == "ko" else ENGLISH[key]
            entry = dict(label=title, displayTemplate=(
                "{{device.label}} · {{attribute}} {{value}}" if tag == "ko"
                else "{{attribute}} of {{device.label}} is {{value}}"))
            if options:
                entry["i18n"] = {"value": {
                    k: {"label": v if tag == "ko" else ENGLISH[k]} for k, v in options.items()
                }}
            translation["attributes"][key] = entry
            if key != "notice":
                translation["commands"][cmd] = dict(
                    label=title + " 설정" if tag == "ko" else "Set " + title,
                    arguments={"value": {"label": title}})

    def press(self, value, label):
        self.command("press", dict(type="string", enum=[value]))
        for translation in self.translations.values():
            title = translation["label"]
            translation["commands"]["press"] = dict(label=title, arguments={"value": {"label": title}})
        self.ui["detailView"].append(view(label, "pushButton", dict(command="press", argument=value)))
        self.ui["automation"]["actions"].append(view(
            label, "list", dict(command="press", alternatives=[dict(key=value, value=label)])))

    def files(self):
        outputs = [("", self.spec), (".presentation", self.ui)]
        outputs.extend((".i18n." + lang, data) for lang, data in self.translations.items())
        for suffix, data in outputs:
            yield f"capabilities/{self.name}{suffix}.json", json.dumps(
                data, ensure_ascii=False, indent=2) + "\n"


def capabilities():
    settings = Capability("Settings")
    settings.field("mode", "사용 모드", MODES)
    settings.field("notice", "동작 상태")
    yield settings
    for action, label in [("short", "짧은 터치"), ("long", "긴 터치")]:
        press = Capability(action.title())
        press.press(action, label)
        press.field(action + "Seconds", label + " 시간 (초)")
        yield press
    switch = Capability("Switch")
    switch.field("onSeconds", "ON 시간 (초)")
    switch.field("offSeconds", "OFF 시간 (초)")
    switch.field("autoResetMinutes", "자동 초기화 (분, 0은 해제)")
    switch.field("invert", "스위치 반전", FLAGS)
    yield switch
    manual = Capability("Manual")
    manual.field("touchControl", "수동 터치 허용", FLAGS)
    yield manual


def components(first, second):
    for i, mode in enumerate((first, second), 1):
        component = "main" if i == 1 else "channel2"
        ids = [NS + "fingerbotSettings"]
        if mode == "switch":
            ids.extend(["switch", NS + "fingerbotSwitch"])
        for kind in ("short", "long"):
            if mode in ("click", kind):
                ids.append(NS + "fingerbot" + kind.title())
        if mode != "unused":
            ids.append(NS + "fingerbotManual")
        if i == 1:
            ids.extend(["battery", "refresh"])
        yield component, ids


def profile_name(first, second):
    return "tuya-ble-touch" if first == second == "unused" else f"touch-{first}-{second}"


def profile(first, second, vids):
    name = profile_name(first, second)
    lines = ["# Generated by generate_ui.py", "name: " + name]
    if name in vids:
        # Fresh LAN devices need both identifiers for the device presentation API.
        lines.extend(["metadata:", "  vid: " + vids[name], "  mnmn: SmartThingsCommunity"])
    lines.append("components:")
    for i, (component, ids) in enumerate(components(first, second), 1):
        lines.extend([f"  - id: {component}", f'    label: "채널 {i}"', "    capabilities:"])
        lines.extend(f"      - {{id: {key}, version: 1}}" for key in ids)
        lines.append("    categories: [{name: Switch}]")
    lines.append("preferences:")
    for key, title, kind in [("ipAddress", "게이트웨이 IPv4 주소", "text"),
                             ("localKey", "게이트웨이 Local Key (16바이트 또는 32자리 hex)", "password"),
                             ("childCid", "Fingerbot Touch CID (Node ID 16자리)", "text")]:
        lines.extend([f"  - name: {key}", f'    title: "{title}"', "    required: true",
                      "    preferenceType: string", f'    definition: {{stringType: {kind}, default: ""}}'])
    return f"profiles/{name}.yml", "\n".join(lines) + "\n"


def device_config(first, second):
    # Preserve the Edge-generated layout and routine bindings. Compiling this
    # after uploading translations gives each profile a localized presentation.
    base = dict(component="main", capability=NS + "fingerbotSettings",
                version=1, idx=0, group="main")
    detail = [dict(component=component, capability=key, version=1, values=[], patch=[])
              for component, ids in components(first, second) for key in ids]
    return dict(type="profile", detailView=detail, dashboard=dict(
        states=[dict(base, values=[], composite=False)], actions=[dict(base, inline=None)],
        basicPlus=[]), automation=dict(
        conditions=[dict(d, exclusion=[]) for d in detail if d["capability"] != "refresh"],
        actions=[dict(d, exclusion=[]) for d in detail if d["capability"] != "battery"]))


def refresh_presentations():
    vids = {}
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "config.json"
        for pair in product(MODES, repeat=2):
            path.write_text(json.dumps(device_config(*pair)), encoding="utf-8")
            response = subprocess.check_output([
                "smartthings", "presentation:device-config:create", "-i", str(path), "-j"])
            vids[profile_name(*pair)] = json.loads(response)["vid"]
    VID_FILE.write_text(json.dumps(vids, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def files():
    vids = json.loads(VID_FILE.read_text()) if VID_FILE.exists() else {}
    for cap in capabilities():
        yield from cap.files()
    for a, b in product(MODES, repeat=2):
        yield profile(a, b, vids)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--refresh-presentations", action="store_true",
                        help="register device configurations after updating translations")
    if parser.parse_args().refresh_presentations:
        refresh_presentations()
    for path, contents in files():
        (ROOT / path).write_text(contents, encoding="utf-8")
