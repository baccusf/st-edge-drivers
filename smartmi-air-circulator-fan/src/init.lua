-- Smartmi Air Circulator Fan 2 — SmartThings Edge driver.
-- Protocol fixed to Tuya v3.3. State is driven by CONTROL responses (the fan
-- pushes a cmd=8 status after each command); status queries are best-effort.
local Driver = require "st.driver"
local capabilities = require "st.capabilities"
local log = require "log"
local tuya = require "tuya33"
local discovery = require "discovery"

-- Oscillation ("바람 방향") uses the STANDARD fanOscillationMode capability,
-- which renders as inline BUTTONS (custom capabilities render as dropdowns) and
-- auto-localizes to Korean. Its presentation filters the buttons by the
-- supportedFanOscillationModes attribute (command.supportedValues binding), so
-- emitting only 4 supported values yields exactly 4 buttons.
local oscillation = capabilities.fanOscillationMode
local OSC_MODES = { "all", "vertical", "horizontal", "off" }

local NS = "platehouse25043."
-- NOTE: capability id suffix = camelCase(name), which differs from the
-- attribute/command names. Ids confirmed from `capabilities:create` output.
local fanMode  = capabilities[NS .. "fanMode"]          -- attr fanMode
local angleV   = capabilities[NS .. "verticalAngle"]    -- attr swingVAngle
local angleH   = capabilities[NS .. "horizontalAngle"]  -- attr swingHAngle
-- NOTE: no custom timer capability — SmartThings' built-in switch scheduler
-- ("예: 1시간 후에 켜기/끄기") already provides timer control.
local childCap = capabilities[NS .. "childLock"]        -- attr childLock
local beepCap  = capabilities[NS .. "buzzer"]           -- attr beepSound

local POLLING_TIMER = "polling_timer"
local LAST_SWING_V = "last_swing_v"
local LAST_SWING_H = "last_swing_h"
local LAST_PERCENT = "last_percent"   -- last non-zero speed, restored on power-on
local DEFAULT_PCT_ON = 100            -- shown speed at power-on when none is known
local DEFAULT_POLL = 60

local DPS = {
  POWER = "1", MODE = "2", SPEED = "3", SPEED_PCT = "107",
  SWING_V = "4", SWING_H = "5", ANGLE_V = "6", ANGLE_H = "7",
  CHILD_LOCK = "14", SOUND = "13",
}
local MODES = { nature = true, normal = true, temp = true }

-- Config -------------------------------------------------------------------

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

-- Helpers ------------------------------------------------------------------

local function clamp100(v)
  v = math.floor(tonumber(v) or 0)
  if v < 0 then v = 0 end
  if v > 100 then v = 100 end
  return v
end

local function onoff(b) return b and "on" or "off" end

local function osc_mode(v_on, h_on)
  if v_on and h_on then return "all" end
  if v_on then return "vertical" end
  if h_on then return "horizontal" end
  return "off"
end

local function safe_emit(device, event)
  local ok, err = pcall(function() device:emit_event(event) end)
  if not ok then
    log.warn("Smartmi emit failed: " .. tostring(err))
  end
end

-- Map a decoded dps table to capability events. Tolerant of missing/unknown
-- values (unexpected enum values are swallowed by safe_emit).
local function emit_status(device, dps)
  if type(dps) ~= "table" then return end
  if dps[DPS.POWER] ~= nil then
    safe_emit(device, dps[DPS.POWER]
      and capabilities.switch.switch.on() or capabilities.switch.switch.off())
  end
  if dps[DPS.SPEED_PCT] ~= nil then
    local p = clamp100(dps[DPS.SPEED_PCT])
    if p > 0 then device:set_field(LAST_PERCENT, p, { persist = true }) end
    safe_emit(device, capabilities.fanSpeedPercent.percent({ value = p, unit = "%" }))
  end
  if dps[DPS.MODE] ~= nil and MODES[dps[DPS.MODE]] then
    safe_emit(device, fanMode.fanMode({ value = dps[DPS.MODE] }))
  end
  if dps[DPS.SWING_V] ~= nil or dps[DPS.SWING_H] ~= nil then
    if dps[DPS.SWING_V] ~= nil then device:set_field(LAST_SWING_V, dps[DPS.SWING_V] == true, { persist = true }) end
    if dps[DPS.SWING_H] ~= nil then device:set_field(LAST_SWING_H, dps[DPS.SWING_H] == true, { persist = true }) end
    local v_on = device:get_field(LAST_SWING_V) == true
    local h_on = device:get_field(LAST_SWING_H) == true
    safe_emit(device, oscillation.fanOscillationMode(osc_mode(v_on, h_on)))
  end
  if dps[DPS.ANGLE_V] ~= nil then safe_emit(device, angleV.swingVAngle({ value = tostring(dps[DPS.ANGLE_V]) })) end
  if dps[DPS.ANGLE_H] ~= nil then safe_emit(device, angleH.swingHAngle({ value = tostring(dps[DPS.ANGLE_H]) })) end
  if dps[DPS.CHILD_LOCK] ~= nil then safe_emit(device, childCap.childLock({ value = onoff(dps[DPS.CHILD_LOCK]) })) end
  if dps[DPS.SOUND] ~= nil then safe_emit(device, beepCap.beepSound({ value = onoff(dps[DPS.SOUND]) })) end
end

local function poll(device)
  local cfg, err = get_config(device)
  if not cfg then
    log.info("Smartmi fan preferences incomplete: " .. err)
    return false
  end
  local ok, resp = pcall(tuya.status, cfg)
  if not ok or type(resp) ~= "table" or type(resp.dps) ~= "table" then
    log.info("Smartmi fan status read empty/failed: " .. tostring(resp))
    return false
  end
  device:online()
  emit_status(device, resp.dps)
  return true
end

-- Sends a DP set; on success uses the CONTROL response dps as authoritative.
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
  if type(resp) == "table" and type(resp.dps) == "table" then
    emit_status(device, resp.dps)
  end
  return true
end

-- Capability handlers -------------------------------------------------------

local function switch_on(_, device)
  if set_dps(device, { [DPS.POWER] = true }) then
    safe_emit(device, capabilities.switch.switch.on())
    -- The power-on push only carries DP1 (no speed), and this fan rejects status
    -- queries, so restore the last known speed for display (the fan itself
    -- physically resumes that same speed).
    local last = tonumber(device:get_field(LAST_PERCENT))
    if not last or last <= 0 then last = DEFAULT_PCT_ON end
    safe_emit(device, capabilities.fanSpeedPercent.percent({ value = last, unit = "%" }))
  end
end

local function switch_off(_, device)
  if set_dps(device, { [DPS.POWER] = false }) then
    safe_emit(device, capabilities.switch.switch.off())
  end
end

local function set_percent(_, device, command)
  local p = clamp100(command.args.percent)
  if p == 0 then
    if set_dps(device, { [DPS.POWER] = false }) then
      safe_emit(device, capabilities.switch.switch.off())
      safe_emit(device, capabilities.fanSpeedPercent.percent({ value = 0, unit = "%" }))
    end
  else
    if set_dps(device, { [DPS.POWER] = true, [DPS.SPEED_PCT] = p }) then
      device:set_field(LAST_PERCENT, p, { persist = true })
      safe_emit(device, capabilities.switch.switch.on())
      safe_emit(device, capabilities.fanSpeedPercent.percent({ value = p, unit = "%" }))
    end
  end
end

-- Generic setter for enum-string DPs (mode, angles, timer).
local function str_setter(dp, cap, attr)
  return function(_, device, command)
    local v = command.args[attr]
    if set_dps(device, { [dp] = v }) then
      safe_emit(device, cap[attr]({ value = v }))
    end
  end
end

-- Generic setter for on/off DPs stored as booleans (child lock, buzzer).
local function onoff_setter(dp, cap, attr)
  return function(_, device, command)
    local v = command.args[attr]
    if set_dps(device, { [dp] = (v == "on") }) then
      safe_emit(device, cap[attr]({ value = v }))
    end
  end
end

-- Oscillation ("바람 방향") maps to the two swing DPs at once.
local function set_oscillation(_, device, command)
  local mode = command.args.fanOscillationMode
  local v_on = (mode == "vertical" or mode == "all")
  local h_on = (mode == "horizontal" or mode == "all")
  if set_dps(device, { [DPS.SWING_V] = v_on, [DPS.SWING_H] = h_on }) then
    device:set_field(LAST_SWING_V, v_on, { persist = true })
    device:set_field(LAST_SWING_H, h_on, { persist = true })
    safe_emit(device, oscillation.fanOscillationMode(mode))
  end
end

local function refresh(_, device)
  pcall(poll, device)
end

-- Lifecycle -----------------------------------------------------------------

local function start_polling(device)
  local interval = tonumber(device.preferences.pollingInterval) or DEFAULT_POLL
  interval = math.max(10, math.min(3600, interval))
  local timer = device.thread:call_on_schedule(interval, function()
    pcall(poll, device)
  end, "smartmi-air-circulator-fan polling")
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
  -- Always (re)declare the 4 supported oscillation modes so the presentation
  -- filters the "바람 방향" buttons to exactly these, even after an app restart.
  safe_emit(device, oscillation.supportedFanOscillationModes(OSC_MODES))
  if get_config(device) then
    start_polling(device)
    pcall(poll, device)
  end
end

-- Seed every attribute with a value so the app renders all controls (it hides
-- custom capability controls until they have state — "device hasn't updated
-- all state yet"). Real values arrive from CONTROL responses once configured.
local function seed_defaults(device)
  log.info("Smartmi seed_defaults: emitting initial state for all capabilities")
  safe_emit(device, capabilities.switch.switch.off())
  safe_emit(device, capabilities.fanSpeedPercent.percent({ value = 0, unit = "%" }))
  safe_emit(device, fanMode.fanMode({ value = "normal" }))
  safe_emit(device, oscillation.supportedFanOscillationModes(OSC_MODES))
  safe_emit(device, oscillation.fanOscillationMode("off"))
  safe_emit(device, angleV.swingVAngle({ value = "60" }))
  safe_emit(device, angleH.swingHAngle({ value = "60" }))
  safe_emit(device, childCap.childLock({ value = "off" }))
  safe_emit(device, beepCap.beepSound({ value = "off" }))
end

local function device_added(_, device)
  seed_defaults(device)
end

local function device_removed(_, device)
  stop_polling(device)
end

local function info_changed(_, device)
  stop_polling(device)
  if get_config(device) then
    start_polling(device)
    pcall(poll, device)
  end
end

local driver = Driver("smartmi-air-circulator-fan", {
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
    [capabilities.fanSpeedPercent.ID] = {
      [capabilities.fanSpeedPercent.commands.setPercent.NAME] = set_percent,
    },
    [fanMode.ID] = {
      [fanMode.commands.setFanMode.NAME] = str_setter(DPS.MODE, fanMode, "fanMode"),
    },
    [oscillation.ID] = {
      [oscillation.commands.setFanOscillationMode.NAME] = set_oscillation,
    },
    [angleV.ID] = {
      [angleV.commands.setSwingVAngle.NAME] = str_setter(DPS.ANGLE_V, angleV, "swingVAngle"),
    },
    [angleH.ID] = {
      [angleH.commands.setSwingHAngle.NAME] = str_setter(DPS.ANGLE_H, angleH, "swingHAngle"),
    },
    [childCap.ID] = {
      [childCap.commands.setChildLock.NAME] = onoff_setter(DPS.CHILD_LOCK, childCap, "childLock"),
    },
    [beepCap.ID] = {
      [beepCap.commands.setBeepSound.NAME] = onoff_setter(DPS.SOUND, beepCap, "beepSound"),
    },
    [capabilities.refresh.ID] = {
      [capabilities.refresh.commands.refresh.NAME] = refresh,
    },
  },
})

driver:run()
