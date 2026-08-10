-- Conversion tests for dp_map (run via test/run.sh).
local dp = require "dp_map"

local n = 0
local function check(name, cond)
  n = n + 1
  if not cond then error("FAIL: " .. name, 2) end
end

-- DP numbers are the confirmed Phase 1 values.
check("DPS.power", dp.DPS.power == 1)
check("DPS.mode", dp.DPS.mode == 2)
check("DPS.speed", dp.DPS.speed == 3)
check("DPS.swing_v", dp.DPS.swing_v == 4)
check("DPS.swing_h", dp.DPS.swing_h == 5)

-- Speed round-trips over the valid range.
for level = 1, 4 do
  check("speed rt " .. level, dp.dp_to_speed(dp.speed_to_dp(level)) == level)
end
-- Speed clamps out-of-range input.
check("speed clamp low", dp.speed_to_dp(0) == 1)
check("speed clamp high", dp.speed_to_dp(9) == 4)

-- Mode maps both directions for every known mode.
for _, m in ipairs({ "nature", "normal", "temp" }) do
  check("mode rt " .. m, dp.dp_to_mode(dp.mode_to_dp(m)) == m)
end
-- Unknown mode from the device falls back safely.
check("mode fallback", dp.dp_to_mode("bogus") == "normal")

print(string.format("test_dp_map: %d checks passed", n))
