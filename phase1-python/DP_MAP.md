# DP 맵 — Smartmi 공기 순환 팬 2

- **device id:** `ebd8e7f3313e21bd8casdj`
- **local IP:** `192.168.1.43`
- **protocol version:** **3.3** (AES-ECB + MD5, 세션협상 없음)
- **productId:** `ld6lwruyddlfx7a2` / **category:** `fs` (fan)

> localKey는 이 파일에 저장하지 않음(보안). 드라이버 설정에서 별도 입력.

## 확정된 DP (high confidence)
| DP | 기능 | 타입 | 값/범위 | ST capability(안) |
|----|------|------|---------|-------------------|
| 1   | 전원 power | bool | true / false | `switch` |
| 2   | 모드 (자연풍/기본/온도) | enum str | "nature" / "normal" / "temp" | custom (fanMode) |
| 3   | 풍량(단수) | int enum | 1 / 2 / 3 / 4 | `fanSpeed` |
| 107 | 풍량(%) | int | 1~100 (DP3와 연동: 1→1, 2→37, 3→77, 4→100) | `fanSpeedPercent` (대안) |
| 5   | 좌우(수평) 회전 on/off | bool | true / false | custom (swing H) |
| 4   | 상하(수직) 회전 on/off | bool | true / false | custom (swing V) |
| 7   | 좌우(수평) 회전 각도 | enum str | "60" / "90" / "120" | custom |
| 6   | 상하(수직) 회전 각도 | enum str | "60" / "90" | custom |
| 110 | 좌 회전 각도(경계) | int/enum | (각도) | custom (advanced) |
| 111 | 우 회전 각도(경계) | int/enum | (각도) | custom (advanced) |
| 112 | 하 회전 각도(경계) | int/enum | (각도) | custom (advanced) |
| 113 | 상 회전 각도(경계) | int/enum | (각도) | custom (advanced) |
| 13  | 소리(부저) | bool | true / false | custom |
| 14  | 차일드 락 | bool | true / false | custom |
| 22  | 타이머 | enum str | cancel / 1h / … / 8h | custom |

## 애매 — 확인 필요
| DP | 관찰값 | 추정 |
|----|--------|------|
| 101 | true/false | 수직(상하) 회전 on/off ? (별도 토글 존재 시) |
| 102 | true/false (순간형) | 순간 버튼 ? |
| 115 | 220 | 전압(V) 센서 추정 (읽기전용) |
| 116 | 888~912 변동 | 전력/RPM 등 센서 추정 (읽기전용) |

## 아직 못 찾음
- **배터리 잔량 DP** — 초기 DPS(`초기 DPS: {...}`)에서 0~100 값 가진 DP 확인 필요 (여유 될 때)
- DP101 / DP102 정체 (v1 불필요, 나중에)

## v1 매핑 (핵심 — 확정)
| ST capability | DP | 값 |
|---|---|---|
| switch | 1 | true/false |
| custom fanMode | 2 | nature / normal / temp |
| fanSpeed | 3 | 1~4 |
| custom swingHorizontal | 5 | true/false |
| custom swingVertical | 4 | true/false |
| custom swingHAngle | 7 | 60/90/120 |
| custom swingVAngle | 6 | 60/90 |
| custom timer | 22 | cancel/1h~8h |
| custom childLock | 14 | true/false |
| custom sound | 13 | true/false |
| battery | (TBD) | 0~100 |
