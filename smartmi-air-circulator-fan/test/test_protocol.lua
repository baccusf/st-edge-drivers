-- Byte-exact protocol tests against tinytuya golden vectors (test/run.sh).
local protocol = require "tuya.protocol"
local goldens = require "goldens"

local KEY = "0123456789abcdef"

local function tohex(s)
  return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end
local function fromhex(h)
  return (h:gsub("..", function(cc) return string.char(tonumber(cc, 16)) end))
end
local n = 0
local function check(name, cond)
  n = n + 1
  if not cond then error("FAIL: " .. name, 2) end
end

-- Encode: every golden frame must match byte-for-byte.
for _, g in ipairs(goldens) do
  local out = protocol.encode({
    id = g.id, key = KEY, seqno = g.seqno, t = g.t,
    command = g.command, dps = g.dps,
  })
  check("encode " .. g.desc, tohex(out) == g.frame_hex)
end

-- Decode: round-trip the CONTROL frames back to their dps.
local by_desc = {}
for _, g in ipairs(goldens) do by_desc[g.desc] = g end

local m1 = protocol.decode(KEY, fromhex(by_desc.control_power_on.frame_hex))
check("decode power_on cmd", m1.command == protocol.CONTROL)
check("decode power_on dps", m1.dps and m1.dps["1"] == true)

local m2 = protocol.decode(KEY, fromhex(by_desc.control_speed_2.frame_hex))
check("decode speed_2 dps", m2.dps and m2.dps["3"] == 2)

local m3 = protocol.decode(KEY, fromhex(by_desc.control_mode_nature.frame_hex))
check("decode mode_nature dps", m3.dps and m3.dps["2"] == "nature")

print(string.format("test_protocol: %d checks passed", n))
