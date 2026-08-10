-- Known-answer tests for tuya.crc32 (run via test/run.sh).
local crc32 = require "tuya.crc32"

local n = 0
local function check(name, cond)
  n = n + 1
  if not cond then error("FAIL: " .. name, 2) end
end

-- Canonical CRC32 check value.
check("crc32('123456789')", crc32.hash("123456789") == 0xCBF43926)
-- Empty string.
check("crc32('')", crc32.hash("") == 0x00000000)
-- Single byte.
check("crc32('a')", crc32.hash("a") == 0xE8B7BE43)

print(string.format("test_crc32: %d checks passed", n))
