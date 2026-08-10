# Phase 1 — Python으로 프로토콜 검증

목표: **localKey 확보 → 프로토콜 버전 확정 → DP 맵 작성 → 로컬 제어 실증**

> ⚠️ `devices.json` / `snapshot.json` / `tinytuya.json` 에는 **localKey와 API 시크릿**이
> 들어갑니다. git에 커밋 금지(.gitignore 처리됨), 외부 공유 금지.

## 0. 준비
가상환경과 tinytuya는 이미 설치됨. 항상 아래 파이썬을 사용:
```bash
cd /Users/seungho/Downloads/smartmi-fan-edge-driver/phase1-python
source .venv/bin/activate     # 또는 .venv/bin/python 직접 사용
```

## 1. Tuya IoT Platform 준비 (사용자가 직접)
1. https://iot.tuya.com 가입/로그인
2. **Cloud → Development → Create Cloud Project**
   - Industry/Development Method: 아무거나(Smart Home)
   - **Data Center: Smartmi Link 앱의 지역과 일치시킬 것** (한국이면 대체로 `China` 또는 `Western America` — 안 맞으면 3번에서 기기가 안 보임. 그때 다른 센터로 재시도)
3. 프로젝트 생성 후 **Devices → Link App Account → Add App Account** → QR 표시
   - Smartmi Link 앱에서 프로필/설정의 스캔 기능으로 이 QR을 스캔 → 앱의 기기가 프로젝트에 연결됨
4. 프로젝트 **Overview**에서 `Access ID/Client ID` 와 `Access Secret/Client Secret` 확보

## 2. localKey 추출
```bash
python -m tinytuya wizard
```
- API Key(Access ID), API Secret, 지역(cn/us/eu) 입력
- 완료되면 `devices.json`, `snapshot.json` 생성 → 여기에 **device id · localKey · IP · version** 포함
- LAN 스캔으로 IP/버전 확인:
```bash
python -m tinytuya scan
```

## 3. DP 맵 작성
```bash
python dp_monitor.py
```
- 초기 DPS가 출력됨
- 그 상태에서 **리모컨/앱으로 기능을 하나씩** 조작 (전원 → 풍량 1→2→3 → 수평회전 on/off → 회전각도 → 모드 → 타이머 → 차일드락 …)
- 변경된 DP만 실시간 출력되므로, "어떤 조작 → 어떤 DP 변화"를 기록
- 결과를 `DP_MAP.md` 로 정리 (아래 표 형식)

## 4. 로컬 제어 실증
DP를 알아냈으면 실제로 값을 써서 제어되는지 확인:
```bash
python - <<'PY'
import tinytuya, json
d = tinytuya.OutletDevice('DEVICE_ID','IP','LOCAL_KEY')
d.set_version(3.3)               # wizard가 알려준 버전으로
print(d.status())
d.set_value(1, True)             # 예: dp1=전원 켜기  (실제 dp/값은 3단계 결과로)
PY
```

## DP_MAP.md 형식 예시
| DP | 기능 | 타입 | 값/범위 | 비고 |
|----|------|------|---------|------|
| 1  | 전원 | bool | true/false | switch |
| 2  | 풍량 | enum/int | 1~4 또는 1~100 | fanSpeed |
| 3  | 수평회전 | bool | | |
| 8  | 회전각도 | enum | 30/60/90/120 | |
| 10 | 모드 | enum | nature/sleep/... | |
| ?  | 배터리 | int | 0~100 | |
