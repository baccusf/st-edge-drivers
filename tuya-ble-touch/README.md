# Fingerbot Touch · SmartThings Edge

Fingerbot Touch(`bs3ubslo`) 두 채널을 JMMGW-mini 게이트웨이와 Tuya 3.4 TCP 6668 연결로 제어한다.
허브에서 실행할 때 Python이나 Tuya Cloud는 필요 없다. 가전의 실제 상태는 알 수 없으며 자동 초기화를 사용하면 SmartThings와 Smart Life의 스위치 표시가 다를 수 있다.

## 처음 설정하기

1. 드라이버 설치 후 SmartThings에서 주변 기기를 검색한다. 허브당 LAN 기기 한 대 안에 채널 1(`main`)과 채널 2(`channel2`)가 생성된다.
2. 설정에 게이트웨이의 고정 사설 IPv4 주소와 Local Key(16바이트 또는 32자리 hex), 터치봇의 CID(Node ID 16자리)를 입력한다. 키와 CID는 저장소에 기록하지 않는다.
3. **기기 상세 화면**에서 채널 1 또는 채널 2의 **사용 모드**를 선택한다. 처음에는 두 채널 모두 미사용이다. Smart Life에서 더블 터치 간격을 0으로 둔다.
4. 선택한 모드에 맞는 버튼과 시간 조절기가 나타난다. 모드를 변경하면 SmartThings 프로필이 전환된다. 앱에 이전 조작이 남아 있으면 상세 화면을 다시 열고 새로고침한다. 설정 변경만으로 터치 명령이 실행되지는 않는다.

### 기기 추가 후 연결 문제

- 상세 화면이 열리지 않으면 허브와 기기의 온라인 상태를 먼저 확인한다. 개발자는 `smartthings devices:presentation <기기 ID>`와 `smartthings devices <기기 ID>`로 화면 조회 오류와 `vid`, `mnmn`을 확인한다. 이 드라이버의 프로필은 화면 ID와 함께 `mnmn: SmartThingsCommunity`를 지정한다.
- 상세 화면에 ‘IP, 키와 CID를 설정하세요’가 표시되면 기기 설정에서 세 항목을 입력한다. 새로 추가한 기기는 이전 기기의 연결 정보를 자동으로 가져오지 않는다. 기기를 삭제하면 연결된 루틴도 영향을 받을 수 있다.

## 채널별 상세 화면

시간 조절기의 **− / +**로 0.1초에서 10.0초까지 0.1초 단위로 조정한다. 채널 1과 2는 독립적이다.

| 사용 모드 | 실행할 수 있는 동작 | 시간 설정과 초기값 |
|---|---|---|
| 미사용 | 없음 | 없음 |
| Click · 짧은 터치만 | 짧은 터치 | 짧은 터치 0.5초 |
| Click · 긴 터치만 | 긴 터치 | 긴 터치 2.0초 |
| Click · 짧은 터치와 긴 터치 | 두 버튼을 독립적으로 실행 | 짧은 터치 0.5초, 긴 터치 2.0초 |
| Switch · ON / OFF | 표준 스위치 켜기와 끄기 | ON 0.5초, OFF 2.0초 |

- 예를 들어 채널 1에서 짧은 터치만 0.3초로 사용하고, 채널 2에서 Switch의 ON을 0.5초, OFF를 1.5초로 설정할 수 있다. 같은 상태로 다시 켜거나 끄면 터치하지 않는다.
- 사용 모드와 시간은 허브에 저장한다. 모드를 바꾸더라도 숨겨진 시간은 보존된다. 기존 기기의 이전 설정값은 드라이버가 처음 읽을 때 남아 있으면 가져온다. 업데이트 후 각 채널의 모드와 시간을 확인한다.
- Click은 선택한 길이로 실행할 때 유지 시간을 기기에 반영한다. 마지막 실행 시간이 Smart Life에 남는다. Switch는 ON과 OFF의 시간을 별도로 관리한다. 설정이 반영되지 않으면 터치하지 않는다.
- 수동 터치 허용은 활성 채널에서 사용할 수 있다. 스위치 반전과 자동 초기화는 Switch에만 표시한다. 설정 메뉴에는 IP, 게이트웨이 키, CID만 둔다.
- 루틴도 현재 모드에 맞춰 구성한다. 이전 버전의 터치 명령을 사용한 루틴은 새 버튼으로 다시 지정한다. 숨겨진 버튼이나 모드가 맞지 않는 명령은 실행하지 않는다.

## Switch 자동 상태 초기화

SmartThings 기기 상세 화면에서 각 채널의 **자동 초기화 (분, 0은 해제)** 값을 지정한다. 0은 사용 안 함(기본값), 1~1440은 초기화까지의 시간이다. Click과 미사용 채널에는 적용하지 않는다.

예를 들어 채널 1을 20분으로 지정하면 ON 터치 후 20분이 지날 때 SmartThings만 OFF가 된다. 만료 자체는 게이트웨이와 통신하지 않는다. 일반 OFF 이벤트이므로 이 이벤트에 연결된 루틴은 별도로 실행될 수 있다.

- ON이 확인되면 터치 전송 시각부터 계산한다. 이미 ON인 기기에서 기능을 켜면 처음 확인한 시점부터 계산한다. 새로고침과 중복 ON은 시간을 연장하지 않는다. 시간을 바꾸면 원래 시작 시각을 기준으로 다시 계산한다.
- 만료 전 직접 OFF하면 OFF 시간으로 터치하고 타이머를 해제한다. 만료 후 OFF는 추가 터치를 보내지 않는다. 다음 ON은 터치봇이 여전히 ON이어도 ON 길이로 한 번 실행한다. 이때 터치봇의 실제 전환 방향에 맞춰 유지 시간을 임시 변경한 뒤 원래 방향의 기본 시간으로 복원한다.
- 허브 재시작 시 저장한 시작 시각과 채널별 OFF 기준값을 복원한다. 허브가 꺼진 동안 만료된 경우에도 터치하지 않는다. 0으로 바꾸면 기준값을 지우고 실제 터치봇 상태를 다시 표시한다.
- 가전 자체 조작이나 Smart Life에서 보낸 명령은 자동으로 추적할 수 없다. 상태가 어긋나면 가전을 직접 확인한다.

## 터치 제어와 확인

- **수동 터치 허용**은 Smart Life의 Touch control(DP 105/106), **스위치 반전**은 Invert switch(DP 107/108)와 대응한다. 두 설정은 기본적으로 기기 설정을 유지한다. 반전은 Switch 모드에서 기기 설정으로 전달하며 드라이버가 상태를 한 번 더 뒤집지 않는다.
- Touch control을 끄면 터치봇의 수동 입력만 차단된다. Smart Life, SmartThings 및 루틴 명령은 계속 동작한다. 원격 명령은 이 설정을 변경하지 않는다. 물리 터치 없이 상태만 초기화하는 용도로 OFF 명령을 사용하면 안 된다. 드라이버에서 해당 채널을 사용하지 않으려면 미사용을 선택한다.
- 명령 직전에 실제 모드, 더블 터치, 방향, 유지 시간을 검사한다. 변경한 값은 새 인증 세션에서 확인한다. Switch 자동 초기화로 실제 전환 방향과 표시가 다르면 터치 후 해당 방향의 시간을 복원한다. 통신 실패나 도중 설정 변경 시 임시 시간이 남을 수 있으므로 Smart Life에서 확인한다.
- 게이트웨이 연결을 직렬화하고 같은 채널의 중복 명령을 차단한다. 에러가 발생하면 대기 중인 터치를 취소한다. 확인을 위해 상태 조회만 반복하며 터치 명령은 자동 재전송하지 않는다. 기기 응답이 있어도 가전 동작을 보장하지 않는다.

## 빌드 및 등록

아래 명령은 `tuya-ble-touch`에서 실행한다. 로컬 빌드는 기존 팬 프로젝트에서 사용하는 SmartThings CLI를 사용한다.

```sh
python3 generate_ui.py
test/run.sh
python3 -m unittest discover -s test -v
smartthings edge:drivers:package --build-only /tmp/tuya-ble-touch.zip .
```

커스텀 capability와 UI는 ZIP과 별도로 SmartThings에 등록한다. 다음은 기존 프로젝트의 네임스페이스를 사용하는 최초 등록 예시다. 다른 네임스페이스라면 generate_ui.py와 src/init.lua, 테스트의 네임스페이스도 맞추고 프로필을 다시 생성한다. 기존에 등록되어 있으면 생성 단계를 반복하지 않는다.

```sh
for suffix in Settings Short Long Switch Manual; do
  name="fingerbot${suffix}"
  smartthings capabilities:create -n platehouse25043 -i "capabilities/${name}.json" || exit 1
  smartthings capabilities:presentation:create "platehouse25043.${name}" --capability-version 1 -i "capabilities/${name}.presentation.json" || exit 1
  for lang in ko en; do
    smartthings capabilities:translations:upsert "platehouse25043.${name}" --capability-version 1 -i "capabilities/${name}.i18n.${lang}.json" || exit 1
  done
done
smartthings edge:drivers:package --install .
```

`generate_ui.py`가 5개 Capability 정의와 화면, 한국어·영어 제목, 두 채널의 25가지 프로필 조합을 생성한다. 생성된 파일 대신 스크립트를 수정한 뒤 다시 생성한다. 기존 버전의 `fingerbotTouch`는 새 프로필에서 참조하지 않는다.

**제목을 수정할 때**는 번역 파일을 다시 생성하고 위의 번역 등록 단계만 실행한다. 이어서 `python3 generate_ui.py --refresh-presentations`로 SmartThings에 25개 화면을 다시 생성하고 새 ID를 `presentation_ids.json`과 프로필에 반영한다. 마지막으로 드라이버를 다시 패키징해 설치한다. 기존 화면 ID를 그대로 쓰면 앱이 예전 제목을 표시할 수 있다.

## 검증 범위

- `test/run.sh`는 Lua 문법, TinyTuya 기준 패킷, 두 모드의 채널별 명령, 시간 복원, 지연·유실·잘못된 CID·중복 명령, 모의 SmartThings 이벤트를 검사한다. 기존 팬 드라이버의 테스트 전용 bit32 호환 모듈을 사용한다. 드라이버 ZIP은 독립적이다.
- `test/vectors.py`는 테스트용 키로 `test/golden.lua`를 재생성한다. `src/lockbox`는 기존 팬 프로젝트의 [lua-lockbox](https://github.com/somesocks/lua-lockbox) 중 필요한 모듈만 재사용한다.
- 선택한 실기기의 인증 및 상태 조회 검증에는 아래의 PY, CFG, GW, CHILD를 사용해 `"$PY" test/read_gateway.py "$CFG" "$GW" "$CHILD"`를 실행한다. 로컬 Lua가 세션과 패킷을 처리하고 Python이 TCP와 JSON 처리를 대신한다. 인증과 조회 외의 명령은 전송하지 않는다.
- 게이트웨이에서 Lua 3.4 프로토콜로 CID와 15개 DP를 확인했다. 물리 터치 확인은 1단계 Python Click 실험 결과다. Switch 모드와 임시 시간 복원은 모의 테스트로 확인했다. 실제 허브의 앱 화면, 루틴, 쓰기 및 재부팅 동작은 설치 후 별도로 검증해야 한다.

## 1단계 Python 진단 도구

터치, 유지 시간 변경, Cloud 명령 전송 기능은 포함하지 않는다. 출력의 tag는 기기 ID의 SHA-256 앞 12자리로, 동일 기기를 대조하는 용도다. 원본 ID, IP, Local Key, Node ID와 DP 현재값은 출력하지 않는다. 제품명과 DP 사양은 출력한다.

### 실행

저장소 루트에서 기존 외부 tuya-tools 가상환경(TinyTuya 1.20.0)을 사용한다.
다른 환경에서는 경로만 바꾼다. 설정 파일은 저장소 밖에 둔다.

```sh
cd tuya-ble-touch
PY=../../tuya-tools/.venv/bin/python
CFG=../../tuya-tools/tinytuya.json
"$PY" -m unittest -v
"$PY" probe.py scan
"$PY" probe.py cloud "$CFG"
```

1. scan은 25초 동안 Tuya UDP 검색을 수행한다. 강제 IP 스캔과 TCP 상태 폴링은 꺼져 있다. 빈 목록이면 같은 LAN인지, 브로드캐스트가 허용되는지 확인한다.
2. Cloud 목록에서 제품과 category를 확인하고 scan 결과와 tag를 대조한다. 기존 프로젝트의 IoT Core가 유효하고 대상 Smart Life 계정이 연결되어 있어야 한다. 오류 28841002는 IoT Core 만료다.
3. 아래 GW, CHILD에 각 단계에서 확인한 tag를 넣는다. 첫 번째 명령은 게이트웨이에 연결된 하위 기기를 조회한다. 두 번째는 표준 사양, 세 번째는 제조사 확장 DP가 포함된 전체 모델을 읽는다. 마지막 명령만 Cloud에서 가져온 키와 식별자를 메모리에서 사용해 LAN 상태를 조회한다.

```sh
GW=게이트웨이태그
"$PY" probe.py cloud "$CFG" "$GW"
CHILD=터치기기태그
"$PY" probe.py cloud "$CFG" "$GW" "$CHILD"
"$PY" probe.py cloud "$CFG" "$GW" "$CHILD" --model
"$PY" probe.py cloud "$CFG" "$GW" "$CHILD" --lan
```

Cloud 없이도 TinyTuya devices.json 배열이 있으면 다음 두 명령을 쓸 수 있다.
게이트웨이는 id와 key 또는 local_key, 하위 기기는 id와 cid 또는 node_id가 필요하다.
gateway_id가 없으면 기기 간 연결 관계를 별도로 확인해야 한다.

```sh
"$PY" probe.py list ../../tuya-tools/devices.json
"$PY" probe.py lan ../../tuya-tools/devices.json "$GW" "$CHILD"
```

두 LAN 조회 방식 모두 UDP 검색이 안 될 때만 확인된 게이트웨이의
`--ip 192.168.1.10 --version 3.4` 같은 옵션을 함께 지정한다. 예시 주소와 버전을 그대로 사용하지 않는다.
자동 검색은 ID가 일치하는 기기만 선택한다. 여러 버전을 순차 시도하지 않는다.

## 판정 기준

- [TinyTuya BLE 안내](https://github.com/jasonacox/tinytuya/discussions/687)에 따르면 호환 게이트웨이를 통한 접근이 가능하다. [BLE 게이트웨이 사례](https://github.com/jasonacox/tinytuya/issues/677)처럼 모델별 검증이 필요하다. Smart Life 제어 성공만으로 LAN 중계 지원을 판정할 수 없다.
- [하위 기기 목록](https://developer.tuya.com/en/docs/cloud/ac516a1e3a?id=Kag2y1eyp1xck)의 id는 Cloud 기기 ID다. TinyTuya는 명시적 cid가 없으면 node_id를 CID 후보로 사용한다. 게이트웨이의 Local Key로 통신한다. child_dps는 CID 일치와 비어 있지 않은 숫자 DP 응답을 뜻한다. 타임아웃이나 CID 누락은 미확정이며 LAN 미지원의 증거로 단정하지 않는다.
- [DP 사양](https://developer.tuya.com/en/docs/archived-documents/f2c0abfbbd?id=Kb26d4cf4wnrd)의 functions는 Cloud 명령으로 노출된 항목, status는 보고 항목이다. 이 API는 보관 문서에 있으므로 프로젝트별 응답을 확인한다. functions에 없거나 DP 번호가 비어 있어도 LAN 쓰기 가능 여부는 별도 검증이 필요하다.
- 채널별 트리거, 유지 시간의 공용 여부, 단위, scale, min/max/step을 확인한다. 단위가 초라면 0.5와 2.0에 각각 10^scale을 곱한 값이 범위와 간격에 맞아야 한다. 단위가 불명확하거나 raw인 경우 값을 추측하지 않는다.
- 실제 쓰기 실험은 대상과 동작을 명시하고 사용자 확인 후 진행한다. 유지 시간만 변경해 재조회 또는 새 보고로 반영을 확인한 뒤, 확인된 채널에 한 번만 터치한다. 반영 불명, 응답 유실, 타임아웃 시 중단하며 자동 재전송하지 않는다. 터치 기기의 DP로 가전의 실제 상태를 확정할 수 없다.
- LAN 경로를 확보할 수 없다면 [Cloud 명령 API](https://developer.tuya.com/en/docs/cloud/e2512fb901?id=Kag2yag3tiqn5)의 하위 기기 ID와 function code를 사용 가능한지 검토한다. 온라인 게이트웨이, 유효한 프로젝트 권한, 인터넷 연결이 필요하다. 명령 성공 응답만으로 물리 동작을 확인할 수 없다.

## 기존 Lua 모듈 재사용 범위

기존 smartmi-air-circulator-fan/src/tuya33.lua는 TCP 6668 연결에서 단일 기기의 상태를 처리한다. send_query는 팬 특성에 맞춰 두 명령을 보내며 CID를 지정하지 않는다. tuya/router.lua는 STATUS를 push로 전달하고 나머지는 seqno로 구분한다. 게이트웨이에서는 비동기 보고도 CID별로 분리해야 한다.

| 버전 | TinyTuya 1.20.0 하위 기기 조회 패킷 테스트 | Edge 이식 시 고려사항 |
| --- | --- | --- |
| 3.3 | 0x0A, t와 cid | tuya/crypto.lua, crc32.lua, framing.lua 재사용 후보. protocol.lua의 단일 기기 JSON 구성은 교체 |
| 3.4 | 0x10, cid | 세션 협상과 HMAC 검증 필요. 기존 CRC 전용 처리로는 부족 |
| 3.5 | 0x10, cid | 0x6699 프레임과 AES-GCM, 응답 순번 처리 검토 필요 |

패킷 테스트는 송수신 직전에 전송을 대체한다. 실기기 세션 협상이나 쓰기를 검증하지 않는다.
Edge 드라이버는 검증한 3.4만 지원한다. 3.3과 3.5 조회 패킷은 Python 진단 도구에서만 사용한다.

## Smart Life QR 세션으로 조회

기존 tuya-local-key 도구의 로그인 세션과 공유 SDK를 사용한다. IoT Core 구독은 필요하지 않다.
아래 경로는 이 작업 환경의 Python 3.14 기준이다. 첫 명령으로 목록을 보고 두 번째 명령에서 대상의 tag를 사용한다.

```sh
# tuya-ble-touch 디렉터리에서 실행
SHARE=../../tuya-tools/tuya-local-key
export PYTHONPATH="$SHARE:$SHARE/.venv/lib/python3.14/site-packages"
../../tuya-tools/.venv/bin/python probe.py shared
../../tuya-tools/.venv/bin/python probe.py shared 터치기기태그
```

이 경로는 기존 도구가 세션을 갱신할 수 있다. 키와 Node ID는 출력하지 않는다.
공유 SDK의 functions는 공유 API가 노출하는 명령이며, 실제 LAN 쓰기 가능 여부와 다를 수 있다.

### 1단계 실기기 검증 결과

Smart Life를 개발 프로젝트에 연결한 후 Cloud 하위 기기 목록과 LAN을 대조했다.
공유 SDK에서 누락된 JMMGW-mini의 Local Key는 IoT Core 기기 목록에서 조회했다.
오프라인 ZXGWMM-01에도 같은 제품이 등록돼 있어 이름이나 Node ID만으로 대상을 선택하면 안 된다.
LAN 검색의 게이트웨이 ID와 Cloud ID 일치, 해당 게이트웨이의 하위 기기 ID와 Node ID 일치를 모두 확인했다.

- JMMGW-mini(wg2)에서 Tuya 3.4 인증 성공. 게이트웨이 상태는 DP 4, 32를 반환했다.
- subdev_query의 online 목록에 Fingerbot Touch(kg, bs3ubslo)의 Node ID가 있었다. 이 값을 CID로 사용한 상태 조회에서 같은 CID와 DP 15개(1, 2, 101~108, 115, 117~120)를 받았다.
- 표준 사양은 DP 1, 2만 노출했다. [전체 모델 API](https://developer.tuya.com/en/docs/cloud/bd68171262?id=Kcp4utbhzzfgo)는 22개를 반환했다. 109~114와 116은 이번 LAN 상태 응답에 없었다.

| 기능 | 채널 1 DP | 채널 2 DP | 확인 범위 |
| --- | --- | --- | --- |
| 터치 | 1 | 2 | Boolean, 모델상 rw. 두 채널 모두 실제 동작 확인 |
| 모드 | 101 | 102 | 두 채널 모두 click |
| Click / ON 유지 시간 | 103 | 104 | 모델상 rw, 100~10000ms, 100ms 단위. 500ms / 2000ms |
| 수동 터치 허용 | 105 | 106 | 모두 true |
| 스위치 반전 | 107 | 108 | Boolean |
| OFF 유지 시간 | 117 | 118 | Switch 모드 |
| 더블 터치 간격 | 119 | 120 | 모두 0 |

사용자 승인 범위 내에서 일회성 LAN 쓰기 시험을 진행했다. 저장소의 CLI는 계속 읽기 전용이다.
채널 1의 DP 103만 600ms로 한 번 전송했다. 새 세션의 최초 조회는 500ms였고 다음 조회에서 600ms가 확인됐다.
DP 103을 500ms로 한 번 복원한 후 LAN 재조회와 Cloud 보고값 모두 500ms / 2000ms였다.

별도 승인을 받아 채널 1은 500ms, 채널 2는 2000ms 설정으로 각각 시험했다.
매번 click 모드와 유지 시간, 수동 터치 허용, 더블 터치 비활성화를 확인하고 해당 채널의 Boolean 값만 한 번 반전했다.
두 채널 모두 LAN과 Cloud에서 Fingerbot 상태 변경을 확인했고 사용자가 가전의 실제 반응을 확인했다.
가전의 작동 상태는 자동으로 보고되지 않는다. 채널 2 유지 시간 변경과 인터넷 단절 환경은 시험하지 않았다.

이후 드라이버는 같은 CID의 해당 DP가 목표값을 보고할 때까지 제한된 시간 동안 읽기만 반복한다.
첫 응답이 이전 값이어도 쓰기를 반복하지 않는다. 시간 내 확인하지 못하면 터치 없이 종료한다.
설정 변경부터 터치 완료까지 직렬화하고, 터치 전송 후 응답이 유실되어도 자동 재전송하지 않는다.
