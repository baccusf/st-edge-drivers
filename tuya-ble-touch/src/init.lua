local Driver = require "st.driver"
local caps = require "st.capabilities"
local log = require "log"
local Controller = require "controller"
local Settings = require "channel_settings"
local ns = "platehouse25043.fingerbot"
local settings = caps[ns.."Settings"]
local short, long = caps[ns.."Short"], caps[ns.."Long"]
local switch, manual = caps[ns.."Switch"], caps[ns.."Manual"]
local components = {"main","channel2"}
local messages = {
  expired="자동 초기화 · 터치 없이 OFF", unused="미사용", unavailable="현재 모드에서 사용할 수 없습니다",
  setup="IP, 키와 CID를 설정하세요", ready="대기 중", working="확인 중",
  connected="연결 확인", connection="기기 응답 없음", configured="설정 확인 완료",
  unchanged="이미 요청한 상태", done="터치봇 응답 확인", remoteOnly="연결 확인 · 수동 터치 꺼짐",
  duplicate="중복 터치 차단", busy="처리 중 · 완료 후 다시 설정하세요", changed="상태 변경으로 중단",
  range="0.1~10초, 0.1초 단위로 설정하세요", mode="채널 상태 확인 필요",
  minutes="자동 초기화는 0~1440분으로 설정하세요",
  double="더블 터치를 꺼주세요", settings="설정 반영 미확인 · 터치 중단",
  restore="터치 확인 · 시간 복원 미확인", uncertain="실행 여부 미확인 · 새로고침 필요",
}

local function emit(device,ch,cap,attr,value)
  local component = components[ch]
  if not device:supports_capability_by_id(cap.ID,component) then return end
  local ok = pcall(function()
    device:emit_component_event(device.profile.components[component],cap[attr]({value=value}))
  end)
  if not ok then log.warn("Fingerbot event failed: "..attr) end
end

local fields = {
  mode={settings,"mode"}, touchControl={manual,"touchControl"},
  shortMs={short,"shortSeconds"}, longMs={long,"longSeconds"},
  onMs={switch,"onSeconds"}, offMs={switch,"offSeconds"},
  autoResetMinutes={switch,"autoResetMinutes"}, invert={switch,"invert"},
}

local function showSettings(device,ch,values)
  for name,field in pairs(fields) do
    if Settings.visible(values.mode,name) then
      local value = values[name]
      if name:match("Ms$") then value=value/1000 end
      emit(device,ch,field[1],field[2],value)
    end
  end
end

local function publish(device,selected,status,dps,logical)
  if status == "expired" then
    emit(device,selected,caps.switch,"switch","off")
    emit(device,selected,settings,"notice",messages.expired)
    return
  end
  if dps and type(dps["115"])=="number" then emit(device,1,caps.battery,"battery",dps["115"]) end
  for ch=1,2 do
    local values = Settings.read(device,ch)
    if selected == 0 then showSettings(device,ch,values) end
    local mode = dps and dps[tostring(100+ch)]
    local bit = logical and logical[ch]
    if values.mode == "switch" and mode == "switch" and type(bit)=="boolean" then
      emit(device,ch,caps.switch,"switch",bit and "on" or "off")
    end
    if selected == 0 or selected == ch then
      local notice = status
      if status == "setup" or status == "connection" then notice=status
      elseif values.mode == "unused" then notice="unused"
      elseif status == "connected" then
        local desired = values.mode=="switch" and "switch" or "click"
        if mode ~= desired then notice="mode"
        elseif dps[tostring(104+ch)] == false then notice="remoteOnly" end
      end
      emit(device,ch,settings,"notice",messages[notice] or messages.uncertain)
    end
  end
end

-- Rebind only when the actual capability set differs; profile changes are asynchronous.
local function updateProfile(device)
  for ch,component in ipairs(components) do
    local mode = Settings.read(device,ch).mode
    local expected = {
      [settings.ID]=true, [manual.ID]=mode~="unused",
      [short.ID]=Settings.visible(mode,"shortMs"), [long.ID]=Settings.visible(mode,"longMs"),
      [switch.ID]=mode=="switch", [caps.switch.ID]=mode=="switch",
    }
    for id,wanted in pairs(expected) do
      if (device:supports_capability_by_id(id,component) or false) ~= wanted then
        local profile = Settings.profile(device)
        if device:get_field("requestedProfile") ~= profile then
          device:set_field("requestedProfile",profile)
          local ok = pcall(device.try_update_metadata,device,{profile=profile})
          if not ok then
            device:set_field("requestedProfile",nil)
            log.warn("Fingerbot profile change failed")
          end
        end
        return
      end
    end
  end
  device:set_field("requestedProfile",nil)
end

local function init(_,device)
  if not device:get_field("controller") then
    device:set_field("controller",Controller.new(device,publish,showSettings))
    updateProfile(device)
  end
end

local function changed(driver,device)
  local ctl = device:get_field("controller")
  if not ctl then return init(driver,device) end
  local requested = device:get_field("requestedProfile")
  ctl:configure(true)
  updateProfile(device)
  if requested and not device:get_field("requestedProfile") then ctl:submit(0,"refresh") end
end

local function channel(command)
  local component = command.component or "main"
  if component == "main" then return 1 end
  if component == "channel2" then return 2 end
end

local function execute(action)
  return function(_,device,command)
    local ctl,ch = device:get_field("controller"),channel(command)
    if ctl and ch then ctl:submit(ch,action) end
  end
end

local handlers = {
  [caps.switch.ID]={on=execute("on"),off=execute("off")},
  [caps.refresh.ID]={refresh=function(_,d)
    d:set_field("requestedProfile",nil)
    updateProfile(d)
    d:get_field("controller"):submit(0,"refresh")
  end},
  [short.ID]={press=execute("short")}, [long.ID]={press=execute("long")},
}
for name,field in pairs(fields) do
  local id,attr = field[1].ID,field[2]
  local cmd = "set"..attr:sub(1,1):upper()..attr:sub(2)
  handlers[id] = handlers[id] or {}
  handlers[id][cmd] = function(_,device,command)
    local ctl,ch = device:get_field("controller"),channel(command)
    if not ctl or not ch then return end
    local value = command.args.value
    if name:match("Ms$") then value=Settings.milliseconds(value) end
    if ctl:edit(ch,name,value) and name=="mode" then updateProfile(device) end
  end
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
  lifecycle_handlers = {init=init, added=init, infoChanged=changed, removed=function(_,device)
    local ctl=device:get_field("controller")
    if ctl then ctl:remove() end
  end},
  capability_handlers=handlers,
})
driver:run()
