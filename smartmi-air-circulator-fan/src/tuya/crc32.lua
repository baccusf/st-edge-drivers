-- Pure-Lua CRC32 (IEEE polynomial 0xEDB88320), for Tuya v3.3 frame checksums.
-- The SmartThings Edge runtime exposes bit32 as a global; the local test
-- harness provides it as a module (test/support/bit32.lua) — support both.
local bit32 = _G.bit32 or require("bit32")
local band, bxor, rshift = bit32.band, bit32.bxor, bit32.rshift

local poly = 0xEDB88320
local tbl = {}
for i = 0, 255 do
  local c = i
  for _ = 1, 8 do
    if band(c, 1) == 1 then
      c = bxor(rshift(c, 1), poly)
    else
      c = rshift(c, 1)
    end
  end
  tbl[i] = c
end

local M = {}

-- Returns unsigned 32-bit CRC32 of the given string.
function M.hash(s)
  local crc = 0xFFFFFFFF
  for i = 1, #s do
    crc = bxor(rshift(crc, 8), tbl[band(bxor(crc, s:byte(i)), 0xFF)])
  end
  return bxor(crc, 0xFFFFFFFF)
end

return M
