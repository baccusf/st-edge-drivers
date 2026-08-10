-- Datapoint (DP) map for the Smartmi Air Circulator Fan 2 and value conversions.
-- Confirmed empirically in Phase 1 (see phase1-python/DP_MAP.md), protocol v3.3.
local M = {}

-- DP numbers by logical function.
M.DPS = {
  power      = 1,   -- bool
  mode       = 2,   -- "nature" | "normal" | "temp"
  speed      = 3,   -- 1..4 (gear)
  speed_pct  = 107, -- 1..100 (linked to speed)
  swing_v    = 4,   -- bool (vertical oscillation on/off)
  swing_h    = 5,   -- bool (horizontal oscillation on/off)
  angle_v    = 6,   -- "60" | "90"
  angle_h    = 7,   -- "60" | "90" | "120"
  sound      = 13,  -- bool
  child_lock = 14,  -- bool
  timer      = 22,  -- "cancel" | "1h".."8h"
}

M.MODES = { "nature", "normal", "temp" }
M.SPEED_MIN, M.SPEED_MAX = 1, 4

-- Speed (SmartThings fanSpeed 1..4) <-> DP3 value. Identity here, but wrapped
-- so the mapping lives in one place and is validated.
function M.speed_to_dp(level)
  assert(type(level) == "number", "speed level must be a number")
  if level < M.SPEED_MIN then level = M.SPEED_MIN end
  if level > M.SPEED_MAX then level = M.SPEED_MAX end
  return math.floor(level)
end

function M.dp_to_speed(v)
  v = math.floor(tonumber(v) or M.SPEED_MIN)
  if v < M.SPEED_MIN then v = M.SPEED_MIN end
  if v > M.SPEED_MAX then v = M.SPEED_MAX end
  return v
end

-- Mode passthrough with validation against the known enum.
local MODE_SET = { nature = true, normal = true, temp = true }

function M.mode_to_dp(mode)
  assert(MODE_SET[mode], "unknown mode: " .. tostring(mode))
  return mode
end

function M.dp_to_mode(v)
  if MODE_SET[v] then return v end
  return "normal" -- safe default for unexpected values
end

return M
