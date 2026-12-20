"""Read-only Tuya gateway and Bluetooth child diagnostics."""
import argparse
import contextlib
import hashlib
import io
import ipaddress
import json
import logging
import re
import sys
from pathlib import Path

import tinytuya as tuya
from tinytuya import scanner

VERSIONS = ("3.3", "3.4", "3.5")


class ProbeError(Exception):
    """Safe to display without exposing raw device data."""


def tag(identifier):
    return hashlib.sha256(identifier.encode()).hexdigest()[:12]


def discover():
    records = scanner.devices(verbose=False, poll=False, forcescan=False,
                              byID=True, scantime=25, show_timer=False)
    return {key: {"ip": item["ip"], "version": str(item.get("version", item.get("ver")))}
            for key, item in records.items() if key}


def inventory(devices):
    return [{"tag": tag(d["id"]), "category": d.get("category"),
             "product": d.get("product_name"), "sub": d.get("sub"),
             "gateway": tag(d["gateway_id"]) if d.get("gateway_id") else None,
             "has_key": bool(d.get("key") or d.get("local_key")),
             "has_node": bool(d.get("node_id")), "has_cid": bool(d.get("cid"))}
            for d in devices]


def select(devices, label):
    matches = [d for d in devices if tag(d["id"]) == label]
    if len(matches) != 1 or not re.fullmatch(r"[A-Za-z0-9_-]+", matches[0]["id"]):
        raise ProbeError("missing or ambiguous device")
    return matches[0]


def result(response):
    if not response.get("success"):
        code = str(response.get("code") or response.get("Err") or "")
        raise ProbeError("Cloud " + (code if code.isdecimal() else "failed"))
    return response["result"]


def schema(spec):
    rows = {}
    for group in ("status", "functions"):
        for dp in spec.get(group) or []:
            number = dp.get("dp_id", dp.get("dpId"))
            key = (number, dp["code"])
            row = rows.setdefault(key, {"dp": number, "code": dp["code"],
                                       "status": False, "functions": False})
            row[group] = True
            row["type"] = dp.get("type")
            row["values"] = dp.get("values")
    return list(rows.values())


def shared_report(device):
    row = inventory([vars(device)])[0]
    row["online"] = getattr(device, "online", None)
    row["model"] = getattr(device, "model", None)
    row["product_id"] = getattr(device, "product_id", None)
    numbers = {item["status_code"]: number
               for number, item in device.local_strategy.items()}
    spec = {}
    for group, entries in (("functions", device.function), ("status", device.status_range)):
        spec[group] = [{"dp_id": numbers.get(code), "code": code,
                        "type": item.type, "values": item.values}
                       for code, item in entries.items()]
    row["schema"] = schema(spec)
    return row


def shared_devices():
    # Reuse the existing QR helper and its session refresh logic only in this mode.
    import tuya_devices
    path = tuya_devices.DEFAULT_SESSION
    session = tuya_devices.load_session(path)
    if not session:
        raise ProbeError("Smart Life QR login required")
    return tuya_devices.devices_from_session(session, path)


def cloud_report(args):
    cloud = tuya.Cloud(configFile=args.config)
    if not cloud.token:
        result(cloud.error or {})
    cloud.use_old_device_list = False
    devices = result(cloud.getdevices(verbose=True))
    if not args.gateway:
        return inventory(devices)
    gateway = select(devices, args.gateway)
    children = result(cloud.cloudrequest(
        f"/v1.0/iot-03/devices/{gateway['id']}/sub-devices", action="GET"))
    if not args.child:
        return inventory(children)
    child = select(children, args.child)
    if getattr(args, "model", False):
        data = result(cloud.cloudrequest(
            f"/v2.0/cloud/thing/{child['id']}/model", action="GET"))
        model = json.loads(data["model"])
        return [{key: prop.get(key) for key in ("abilityId", "code", "accessMode", "typeSpec")}
                for service in model["services"] for prop in service.get("properties", [])]
    if args.lan:
        # Some projects only expose the node identifier in the full inventory.
        details = next((d for d in devices if d["id"] == child["id"]), {})
        for field in ("node_id", "cid"):
            if not child.get(field) and details.get(field):
                child[field] = details[field]
        return query_endpoint(gateway, child, args)
    spec = result(cloud.cloudrequest(
        f"/v1.1/devices/{child['id']}/specifications", action="GET"))
    return {"child": inventory([child])[0], "schema": schema(spec)}


def child_report(reply, cid):
    if not isinstance(reply, dict) or "Err" in reply or "Error" in reply:
        return {"status": "no_valid_reply"}
    nested = reply.get("data")
    nested = nested if isinstance(nested, dict) else {}
    ids = [obj["cid"] for obj in (reply, nested) if "cid" in obj]
    if not ids or any(value != cid for value in ids):
        return {"status": "unconfirmed_cid"}
    dps = reply.get("dps") or nested.get("dps")
    if not isinstance(dps, dict) or not dps:
        return {"status": "no_dps"}
    if not all(str(k).isdecimal() for k in dps):
        return {"status": "invalid_dps"}
    return {"status": "child_dps", "types": {str(k): type(v).__name__ for k, v in dps.items()}}


def lan_probe(gateway, child, address, version):
    key = gateway.get("key") or gateway.get("local_key")
    cid = child.get("cid") or child.get("node_id")
    if gateway["id"] == child["id"] or child.get("gateway_id") not in (None, gateway["id"]):
        raise ProbeError("wrong gateway")
    if not cid or not isinstance(cid, str) or not key or len(key.encode()) != 16:
        raise ProbeError("missing CID or invalid key")
    if version not in VERSIONS or not ipaddress.IPv4Address(address).is_private:
        raise ProbeError("invalid LAN endpoint")
    parent = tuya.Device(gateway["id"], address, key, version=float(version),
                         connection_timeout=4, connection_retry_limit=1)
    try:
        device = tuya.Device(child["id"], parent=parent, cid=cid)
        return child_report(device.status(), cid)
    finally:
        parent.close()


def run(args):
    if args.mode == "scan":
        return [{"tag": tag(k), "version": v["version"]} for k, v in discover().items()]
    if args.mode == "cloud":
        return cloud_report(args)
    if args.mode == "shared":
        devices = shared_devices()
        if not args.device:
            return inventory([vars(d) for d in devices])
        selected = select([vars(d) for d in devices], args.device)
        return shared_report(next(d for d in devices if d.id == selected["id"]))
    devices = json.loads(Path(args.file).read_text(encoding="utf-8"))
    if args.mode == "list":
        return inventory(devices)
    gateway = select(devices, args.gateway)
    child = select(devices, args.child)
    return query_endpoint(gateway, child, args)


def query_endpoint(gateway, child, args):
    if args.ip and args.version:
        return lan_probe(gateway, child, args.ip, args.version)
    endpoint = discover().get(gateway["id"])
    if not endpoint:
        raise ProbeError("gateway absent from discovery")
    return lan_probe(gateway, child, endpoint["ip"], endpoint["version"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="mode", required=True)
    commands.add_parser("scan")
    commands.add_parser("shared").add_argument("device", nargs="?")
    cloud = commands.add_parser("cloud")
    source = cloud.add_mutually_exclusive_group()
    source.add_argument("--lan", action="store_true")
    source.add_argument("--model", action="store_true", help="read the complete child DP model")
    cloud.add_argument("config")
    cloud.add_argument("gateway", nargs="?")
    cloud.add_argument("child", nargs="?")
    commands.add_parser("list").add_argument("file")
    lan = commands.add_parser("lan")
    for name in ("file", "gateway", "child"):
        lan.add_argument(name)
    for command in (lan, cloud):
        command.add_argument("--ip")
        command.add_argument("--version", choices=VERSIONS)
    args = parser.parse_args()
    if args.mode == "cloud" and args.model and not args.child:
        parser.error("--model requires gateway and child tags")
    is_lan = args.mode == "lan" or (args.mode == "cloud" and args.lan)
    if args.mode == "cloud" and ((args.lan and not args.child) or
                                 (not args.lan and (args.ip or args.version))):
        parser.error("cloud LAN lookup requires gateway, child and --lan")
    if is_lan and bool(args.ip) != bool(args.version):
        parser.error("supply --ip and --version together")
    logging.disable(logging.CRITICAL)
    try:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            report = run(args)
    except Exception as exc:
        message = str(exc) if isinstance(exc, ProbeError) else type(exc).__name__
        print(f"Probe failed ({message}). Check inputs, credentials and connectivity.", file=sys.stderr)
        return 1
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return int(is_lan and report["status"] != "child_dps")


if __name__ == "__main__":
    sys.exit(main())
