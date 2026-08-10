# Smartmi Air Circulator Fan — SmartThings Edge Driver 설계

- **작성일:** 2026-08-10
- **대상 기기:** Smartmi Air Circulator Fan (모델 `ZLBPKQXHS02ZM`), 배터리 내장 DC 순환팬
- **제어 앱:** Smartmi Link (Tuya Smart Life 화이트라벨 → **Tuya 기반**)
- **목표:** 완전 로컬로 동작하는 **자작 SmartThings Edge Driver** 개발 (클라우드/브리지 미사용)
- **접근:** Phase 1(Python으로 프로토콜 검증) → Phase 2(Lua Edge Driver로 이식). 커뮤니티 Tuya Edge 드라이버를 프로토콜 계층 레퍼런스로 참고.

## 전제 조건 (확인됨)
- SmartThings 허브 보유 → Edge Driver 실행 가능
- localKey / device id 미보유 → **처음부터 추출 필요**
- 개발 환경: macOS

## Phase 1 — Python 검증 (tinytuya)
목표: **localKey 확보 + 프로토콜 버전 확정 + DP 맵 작성 + 로컬 제어 실증**

1. Tuya IoT Platform 개발자 계정 → Cloud 프로젝트 생성 → Smartmi Link 앱 계정 연동(QR 스캔)
2. `tinytuya wizard`로 device id · localKey · IP · 프로토콜 버전 획득
3. 각 기능을 조작하며 DP 스냅샷 → **DP 맵** 작성 (dp번호 → 기능 → 타입/범위)
4. 파이썬으로 로컬 제어(전원/풍량 등) 실증 → Phase 2의 골든 레퍼런스

**분기점:** 프로토콜 3.3 → AES-ECB+MD5(단순) / 3.4·3.5 → 세션 키 협상(HMAC-SHA256, 난이도↑)

**산출물:** `phase1-python/` 내 검증 스크립트, `DP_MAP.md`(DP 맵), 프로토콜 버전 기록

## Phase 2 — Lua Edge Driver
### 모듈 구조 (파일당 단일 책임)
```
profiles/smartmi-fan.yml    # ST capability 프로파일
src/init.lua                # 진입점: lifecycle + capability command 핸들러
src/tuya/crypto.lua         # AES-ECB, MD5 (+ 3.4/3.5면 HMAC-SHA256)
src/tuya/protocol.lua       # Tuya 메시지 프레이밍(55AA header/seq/cmd/payload/CRC/tail)
src/tuya/device.lua         # TCP(6668) 소켓 관리, heartbeat, 재연결 (cosock)
src/dp_map.lua              # DP번호 ↔ capability 매핑 테이블
src/handlers.lua            # ST명령→DP set, DP status→attribute emit
```

### 기기 등록 (onboarding)
Tuya는 자동 검색이 어렵고 기기마다 localKey가 다름 → 드라이버 설정 화면에서
**device id / localKey / IP / 프로토콜 버전** 입력. (UDP 6666/6667 브로드캐스트 IP 자동탐지는 후순위)

### Capability 매핑
| 기능 | SmartThings capability |
|---|---|
| 전원 On/Off | `switch` (표준) |
| 풍량 | `fanSpeed` 또는 `fanSpeedPercent` (표준, DP 범위 확인 후 결정) |
| 배터리 | `battery` (표준) |
| 수평/수직 회전, 회전각도, 모드, 타이머, 차일드락 | **커스텀 capability** (CLI로 정의) |

### 데이터 흐름
- 명령: ST앱 → 허브 → 핸들러 → dp_map → `protocol.encode(SET dp)` → TCP 전송
- 상태: 기기 소켓 푸시 + 주기적 폴링 → `protocol.decode` → dp_map → attribute emit

### 에러 처리
- 연결 끊김 → 백오프 재연결, 도달 불가 시 오프라인(healthCheck)
- localKey 불일치/복호화 실패 → 로그+오프라인, 재페어링 시 키 변경 → 재입력 유도

### 테스트 전략
- Phase 1 파이썬 결과를 **골든 벡터**로 사용: 동일 SET 명령의 Python 인코딩 바이트열 ==
  Lua `protocol.encode` 결과인지 유닛 테스트(실기기 없이 crypto/protocol 검증)
- 통합: `smartthings edge:drivers:package/install` + `:logcat`로 허브 실측

### 사전 준비물
- SmartThings CLI + 개발자 계정 + Personal Access Token
- Python 3 + `tinytuya`
- 프로젝트 위치: `/Users/seungho/Downloads/smartmi-fan-edge-driver/`

## 알려진 리스크
1. Smartmi Link ↔ Tuya IoT Platform 연동 가능성(지역/QR) — 실패 시 대체 추출법 필요
2. 프로토콜 3.4/3.5일 경우 Lua crypto 난이도
3. 커스텀 capability의 앱 UI 표현

## 참고
- SmartThings Community — "Edge Driver for Tuya Wi-Fi Devices Project"
- SmartThings LAN Edge Driver 개발 가이드
- tinytuya (로컬 키 추출 · 로컬 제어)
