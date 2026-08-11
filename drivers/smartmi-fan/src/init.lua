-- Smartmi Air Circulator Fan 2 — SmartThings Edge driver (v1).
-- v1 scope: power (DP1) + fan speed 1..4 (DP3), standard capabilities only,
-- so it installs without any custom-capability setup. Protocol fixed to 3.3.
local Driver = require "st.driver"
local capabilities = require "st.capabilities"
local log = require "log"
local tuya = require "tuya33"
local discovery = require "discovery"

local fanMode = capabilities["platehouse25043.fanMode"]

local POLLING_TIMER = "polling_timer"
local DEFAULT_POLL = 60

local DPS = { POWER = "1", SPEED = "3", MODE = "2" }
local MODES = { nature = true, normal = true, temp = true }

local function get_config(device)
  local ip = device.preferences.ipAddress
  local device_id = device.preferences.deviceId
  local key = device.preferences.localKey
  if not ip or ip == "" then return nil, "missing ipAddress" end
  if not device_id or device_id == "" then return nil, "missing deviceId" end
  if not key or key == "" then return nil, "missing localKey" end
  key = tuya.normalize_key(key)
  if #key ~= 16 then return nil, "localKey must be 16 bytes (or 32 hex chars)" end
  return { ip = ip, device_id = device_id, key = key }
end

local function clamp_speed(v)
  v = math.floor(tonumber(v) or 0)
  if v < 0 then v = 0 end
  if v > 4 then v = 4 end
  return v
end

local function emit_status(device, dps)
  if type(dps) ~= "table" then return end
  if dps[DPS.POWER] ~= nil then
    device:emit_event(dps[DPS.POWER]
      and capabilities.switch.switch.on()
      or capabilities.switch.switch.off())
  end
  if dps[DPS.SPEED] ~= nil then
    device:emit_event(capabilities.fanSpeed.fanSpeed(clamp_speed(dps[DPS.SPEED])))
  end
  if dps[DPS.MODE] ~= nil and MODES[dps[DPS.MODE]] then
    device:emit_event(fanMode.fanMode({ value = dps[DPS.MODE] }))
  end
end

local function poll(device, force)
  local cfg, err = get_config(device)
  if not cfg then
    log.info("Smartmi fan preferences incomplete: " .. err)
    return false
  end
  local ok, resp = pcall(tuya.status, cfg)
  if not ok or type(resp) ~= "table" or type(resp.dps) ~= "table" then
    -- Our fan often does not answer status queries. Do NOT mark offline on a
    -- failed read (that would lock the UI); state is driven by CONTROL
    -- responses instead. Just log for diagnostics.
    log.info("Smartmi fan status read empty/failed: " .. tostring(resp))
    return false
  end
  device:online()
  emit_status(device, resp.dps)
  return true
end

local function set_dps(device, values)
  local cfg, err = get_config(device)
  if not cfg then
    log.warn("Cannot send Smartmi fan command: " .. err)
    return false
  end
  local pok, sent, resp = pcall(tuya.set_values, cfg, values)
  if not pok then
    log.warn("Smartmi fan command failed: " .. tostring(sent))
    return false
  end
  if not sent then
    log.warn("Smartmi fan command not sent")
    return false
  end
  device:online()
  -- The CONTROL response usually carries the real dps — use it as truth.
  if type(resp) == "table" and type(resp.dps) == "table" then
    emit_status(device, resp.dps)
  end
  return true
end

-- Capability handlers -------------------------------------------------------

local function switch_on(_, device)
  if set_dps(device, { [DPS.POWER] = true }) then
    device:emit_event(capabilities.switch.switch.on())
  end
end

local function switch_off(_, device)
  if set_dps(device, { [DPS.POWER] = false }) then
    device:emit_event(capabilities.switch.switch.off())
  end
end

local function set_speed(_, device, command)
  local sp = clamp_speed(command.args.speed)
  if sp == 0 then
    if set_dps(device, { [DPS.POWER] = false }) then
      device:emit_event(capabilities.switch.switch.off())
      device:emit_event(capabilities.fanSpeed.fanSpeed(0))
    end
  else
    if set_dps(device, { [DPS.POWER] = true, [DPS.SPEED] = sp }) then
      device:emit_event(capabilities.switch.switch.on())
      device:emit_event(capabilities.fanSpeed.fanSpeed(sp))
    end
  end
end

local function set_mode(_, device, command)
  local mode = command.args.fanMode
  if not MODES[mode] then return end
  if set_dps(device, { [DPS.MODE] = mode }) then
    device:emit_event(fanMode.fanMode({ value = mode }))
  end
end

local function refresh(_, device)
  pcall(poll, device, true)
end

-- Lifecycle -----------------------------------------------------------------

local function start_polling(device)
  local interval = tonumber(device.preferences.pollingInterval) or DEFAULT_POLL
  interval = math.max(10, math.min(3600, interval))
  local timer = device.thread:call_on_schedule(interval, function()
    pcall(poll, device)
  end, "smartmi-fan polling")
  device:set_field(POLLING_TIMER, timer)
end

local function stop_polling(device)
  local timer = device:get_field(POLLING_TIMER)
  if timer then
    device.thread:cancel_timer(timer)
    device:set_field(POLLING_TIMER, nil)
  end
end

local function device_init(_, device)
  device:online() -- optimistic; commands work even if status queries don't
  if get_config(device) then
    start_polling(device)
    pcall(poll, device, true)
  end
end

local function device_added(_, device)
  device:emit_event(capabilities.switch.switch.off())
  device:emit_event(capabilities.fanSpeed.fanSpeed(0))
end

local function device_removed(_, device)
  stop_polling(device)
end

local function info_changed(_, device)
  stop_polling(device)
  if get_config(device) then
    start_polling(device)
    pcall(poll, device, true)
  end
end

local driver = Driver("smartmi-fan", {
  discovery = discovery.handle_discovery,
  lifecycle_handlers = {
    added = device_added,
    init = device_init,
    removed = device_removed,
    infoChanged = info_changed,
  },
  capability_handlers = {
    [capabilities.switch.ID] = {
      [capabilities.switch.commands.on.NAME] = switch_on,
      [capabilities.switch.commands.off.NAME] = switch_off,
    },
    [capabilities.fanSpeed.ID] = {
      [capabilities.fanSpeed.commands.setFanSpeed.NAME] = set_speed,
    },
    [fanMode.ID] = {
      [fanMode.commands.setFanMode.NAME] = set_mode,
    },
    [capabilities.refresh.ID] = {
      [capabilities.refresh.commands.refresh.NAME] = refresh,
    },
  },
})

driver:run()
