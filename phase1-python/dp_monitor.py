#!/usr/bin/env python3
"""
DP 맵 작성 도우미.

tinytuya wizard로 devices.json / snapshot.json을 만든 뒤 실행한다.
선풍기에 연결해 DP(datapoint) 값 변화를 실시간으로 출력하므로,
리모컨/앱으로 기능을 하나씩 조작하면 어떤 DP가 어떤 기능인지 매핑할 수 있다.

사용법:
    # 자동: snapshot.json 에서 첫 기기 사용
    python dp_monitor.py

    # 수동: 값 직접 지정
    python dp_monitor.py --id DEVICE_ID --ip 192.168.x.x --key LOCAL_KEY --version 3.3
"""
import argparse
import json
import os
import sys
import time

import tinytuya


def load_from_snapshot():
    for name in ("snapshot.json", "devices.json"):
        if os.path.exists(name):
            with open(name) as f:
                data = json.load(f)
            devices = data.get("devices", data) if isinstance(data, dict) else data
            if devices:
                d = devices[0]
                return {
                    "id": d.get("id") or d.get("gwId"),
                    "ip": d.get("ip"),
                    "key": d.get("key") or d.get("local_key"),
                    "version": str(d.get("ver") or d.get("version") or "3.3"),
                    "name": d.get("name", "?"),
                }
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--id")
    ap.add_argument("--ip")
    ap.add_argument("--key")
    ap.add_argument("--version", default="3.3")
    args = ap.parse_args()

    if args.id and args.ip and args.key:
        cfg = {"id": args.id, "ip": args.ip, "key": args.key,
               "version": args.version, "name": "manual"}
    else:
        cfg = load_from_snapshot()
        if not cfg:
            sys.exit("snapshot.json/devices.json 이 없고 --id/--ip/--key 도 없습니다. "
                     "먼저 `python -m tinytuya wizard` 를 실행하세요.")

    print(f"연결 대상: {cfg['name']}  id={cfg['id']}  ip={cfg['ip']}  ver={cfg['version']}")
    d = tinytuya.OutletDevice(cfg["id"], cfg["ip"], cfg["key"])
    d.set_version(float(cfg["version"]))
    d.set_socketPersistent(True)

    print("초기 상태 조회 중...")
    status = d.status()
    print("초기 DPS:", json.dumps(status.get("dps", status), ensure_ascii=False))
    print("\n이제 리모컨/앱으로 기능을 '하나씩' 조작하세요. 변화한 DP만 출력됩니다.")
    print("(Ctrl+C 로 종료)\n")

    last = status.get("dps", {}) or {}
    d.set_socketTimeout(1)
    while True:
        try:
            data = d.receive()
            if data and "dps" in data:
                changed = {k: v for k, v in data["dps"].items() if last.get(k) != v}
                if changed:
                    ts = time.strftime("%H:%M:%S")
                    print(f"[{ts}] 변경된 DP -> {json.dumps(changed, ensure_ascii=False)}")
                    last.update(data["dps"])
            # 주기적 heartbeat 로 연결 유지
            d.heartbeat()
        except KeyboardInterrupt:
            print("\n종료합니다.")
            break
        except Exception as e:
            # 타임아웃 등은 무시하고 계속
            if "timed out" not in str(e).lower():
                print("경고:", e)
            time.sleep(0.2)


if __name__ == "__main__":
    main()
