-- Persist channel settings outside the profile. Only connection credentials are
-- SmartThings preferences, identical across all 25 profiles.
local M = {}
local defaults = {
  mode="unused", onMs=500, offMs=2000, shortMs=500, longMs=2000,
  autoResetMinutes=0, touchControl="keep", invert="keep",
}
local flags = {keep=true,on=true,off=true}
local modes = {unused=true,click=true,short=true,long=true,switch=true}

function M.valid(name, value)
  if name == "mode" then return modes[value] == true end
  if name == "touchControl" or name == "invert" then return flags[value] == true end
  if type(value) ~= "number" or value % 1 ~= 0 then return false end
  if name == "autoResetMinutes" then return value >= 0 and value <= 1440 end
  return defaults[name] ~= nil and value >= 100 and value <= 10000 and value % 100 == 0
end

function M.milliseconds(seconds)
  if type(seconds) ~= "number" or seconds < 0.1 or seconds > 10 then return nil end
  local ticks = math.floor(seconds*10 + 0.5)
  if math.abs(seconds*10 - ticks) > 0.000001 then return nil end
  return ticks * 100
end

function M.visible(mode, name)
  if name == "mode" then return true end
  if name == "touchControl" then return mode ~= "unused" end
  if name == "shortMs" or name == "longMs" then
    return mode == "click" or mode.."Ms" == name
  end
  return mode == "switch"
end

function M.read(device, ch)
  local key = "fingerbotChannel"..ch
  local saved = device:get_field(key)
  if saved then return saved end
  -- Import older preference values before switching away from the old profile.
  local old = device:get_field("channelSettings"..ch) or {}
  local values = {}
  for name, default in pairs(defaults) do
    local v = device.preferences[name..ch]
    if type(default) == "number" then v = tonumber(v) end
    if old[name] then v = old[name].value end
    values[name] = M.valid(name,v) and v or default
  end
  device:set_field(key,values,{persist=true})
  return values
end

function M.set(device,ch,name,value)
  local updated = {}
  for key,v in pairs(M.read(device,ch)) do updated[key]=v end
  updated[name] = value
  device:set_field("fingerbotChannel"..ch,updated,{persist=true})
end

function M.profile(device)
  local a,b = M.read(device,1).mode, M.read(device,2).mode
  if a == "unused" and b == "unused" then return "tuya-ble-touch" end
  return "touch-"..a.."-"..b
end

return M
