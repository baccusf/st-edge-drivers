local Driver = require "st.driver"
local caps = require "st.capabilities"
local log = require "log"
local Controller = require "controller"
local touch = caps["platehouse25043.fingerbotTouch"]
local components = {"main","channel2"}
local messages = {
  expired="자동 초기화 · 터치 없이 OFF",
  unused="미사용", setup="IP, 키와 CID를 설정하세요", ready="대기 중", working="확인 중",
  connected="연결 확인", connection="기기 응답 없음", configured="설정 확인 완료",
  unchanged="이미 요청한 상태", done="터치봇 응답 확인", remoteOnly="연결 확인 · 수동 터치 꺼짐",
  duplicate="중복 터치 차단", busy="처리 중", changed="상태 변경으로 중단",
  range="100~10000ms, 100ms 단위로 설정하세요", mode="채널 상태 확인 필요",
  double="더블 터치를 꺼주세요", settings="설정 반영 미확인 · 터치 중단",
  restore="터치 확인 · 기본 시간 복원 미확인", uncertain="실행 여부 미확인 · 새로고침 필요",
}

local function emit(device, ch, attr, value)
  local ok = pcall(function()
    device:emit_component_event(device.profile.components[components[ch]], attr({value=value}))
  end)
  if not ok then log.warn("Fingerbot event failed on channel " .. ch) end
end

local function publish(device, selected, status, dps, logical)
  if status == "expired" then
    emit(device,selected,caps.switch.switch,"off")
    emit(device,selected,touch.notice,messages.expired)
    return
  end
  if dps and type(dps["115"])=="number" then emit(device,1,caps.battery.battery,dps["115"]) end
  for ch=1,2 do
    local desired = device.preferences["mode"..ch] or "unused"
    local mode = dps and dps[tostring(100+ch)]
    local bit = logical and logical[ch]
    local focus = selected == 0 or selected == ch
    if desired == "unused" then
      if focus then
        emit(device,ch,touch.mode,"unused")
        emit(device,ch,caps.switch.switch,"off")
      end
    elseif dps then
      local valid = mode == "click" or mode == "switch"
      emit(device,ch,touch.mode,valid and mode or "unknown")
      if mode == "click" then
        emit(device,ch,caps.switch.switch,"off")
      elseif mode == "switch" and type(bit)=="boolean" then
        emit(device,ch,caps.switch.switch,bit and "on" or "off")
      end
    elseif focus and status ~= "working" and status ~= "duplicate" then
      emit(device,ch,touch.mode,"unknown")
    end
    if focus then
      local notice = desired == "unused" and "unused" or status
      if status == "connected" and desired ~= "unused" then
        if mode ~= desired then notice = "mode"
        elseif dps[tostring(104+ch)] == false then notice = "remoteOnly" end
      end
      emit(device,ch,touch.notice,messages[notice] or messages.uncertain)
    end
  end
end

local function init(_,device)
  if not device:get_field("controller") then
    device:set_field("controller",Controller.new(device,publish))
  end
end

local function changed(driver,device)
  local ctl = device:get_field("controller")
  if ctl then ctl:configure(true) else init(driver,device) end
end

local function removed(_,device)
  local ctl = device:get_field("controller")
  if ctl then ctl:remove() end
end

local function dispatch(device, command, action)
  local ctl = device:get_field("controller")
  local component = command.component or "main"
  if ctl then
    if component == "main" then ctl:submit(1,action)
    elseif component == "channel2" then ctl:submit(2,action) end
  end
end

local function press(_,device,command)
  local value = command.args.value
  if value == "click" or value == "short" or value == "long" then dispatch(device,command,value) end
end

local driver = Driver("tuya-ble-touch", {
  discovery = function(driver)
    if #driver:get_devices() == 0 then
      driver:try_create_device({
        type="LAN", device_network_id="tuya-ble-touch", profile="tuya-ble-touch",
        label="Fingerbot Touch", manufacturer="Tuya", model="Fingerbot Touch",
        vendor_provided_label="Fingerbot Touch",
      })
    end
  end,
  lifecycle_handlers = {init=init, added=init, removed=removed, infoChanged=changed},
  capability_handlers = {
    [caps.switch.ID] = {
      on=function(_,d,c) dispatch(d,c,"on") end,
      off=function(_,d,c) dispatch(d,c,"off") end,
    },
    [caps.refresh.ID] = {refresh=function(_,d) d:get_field("controller"):submit(0,"refresh") end},
    [touch.ID] = {press=press},
  },
})
driver:run()
