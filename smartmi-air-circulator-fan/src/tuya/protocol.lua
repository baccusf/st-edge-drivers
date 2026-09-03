-- Tuya v3.3 wire protocol: build/parse the 0x55AA framed messages.
-- Frame: PREFIX(0x000055AA) seq(u32) command(u32) length(u32) payload crc32(u32) SUFFIX(0x0000AA55)
--   length = #payload + 8 (crc + suffix)
--   crc32  = over PREFIX..payload (everything before the crc field)
-- v3.3 payload = AES-128-ECB(json). CONTROL prepends a 15-byte version header
-- ("3.3" + 12 NUL); DP_QUERY has no header. Verified byte-for-byte against
-- tinytuya golden vectors (see test/golden/goldens.lua).
local crypto = require "tuya.crypto"
local crc32 = require "tuya.crc32"
local bit32 = _G.bit32 or require("bit32")

local M = { CONTROL = 7, STATUS = 8, HEARTBEAT = 9, DP_QUERY = 10 }

local PREFIX = string.char(0x00, 0x00, 0x55, 0xAA)
local SUFFIX = string.char(0x00, 0x00, 0xAA, 0x55)
local V33_HEADER = "3.3" .. string.rep("\0", 12) -- 15 bytes, CONTROL only

local function u32(n)
  return string.char(
    bit32.band(bit32.rshift(n, 24), 0xFF),
    bit32.band(bit32.rshift(n, 16), 0xFF),
    bit32.band(bit32.rshift(n, 8), 0xFF),
    bit32.band(n, 0xFF))
end

local function read_u32(s, i)
  local a, b, c, d = s:byte(i, i + 3)
  return bit32.bor(bit32.lshift(a, 24), bit32.lshift(b, 16), bit32.lshift(c, 8), d)
end

local function encode_value(v)
  local t = type(v)
  if t == "boolean" then return v and "true" or "false"
  elseif t == "number" then return tostring(v)
  elseif t == "string" then return '"' .. v .. '"'
  else error("unsupported dp value type: " .. t) end
end

-- Deterministic single/multi-DP object, keys sorted ascending.
local function encode_dps(dps)
  local keys = {}
  for k in pairs(dps) do keys[#keys + 1] = k end
  table.sort(keys)
  local parts = {}
  for _, k in ipairs(keys) do
    parts[#parts + 1] = '"' .. k .. '":' .. encode_value(dps[k])
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

-- Build the exact JSON body tinytuya sends for v3.3.
function M.build_json(o)
  if o.command == M.DP_QUERY then
    return string.format('{"gwId":"%s","devId":"%s","uid":"%s","t":"%s"}',
      o.id, o.id, o.id, o.t)
  end
  return string.format('{"devId":"%s","uid":"%s","t":"%s","dps":%s}',
    o.id, o.id, o.t, encode_dps(o.dps))
end

-- Encode a full frame. o = { id, key, seqno, t, command, dps }
function M.encode(o)
  local enc = crypto.encrypt(o.key, M.build_json(o))
  if o.command == M.CONTROL then
    enc = V33_HEADER .. enc
  end
  local length = #enc + 8
  local head = PREFIX .. u32(o.seqno) .. u32(o.command) .. u32(length)
  local crc = crc32.hash(head .. enc)
  return head .. enc .. u32(crc) .. SUFFIX
end

-- Decode one frame from a buffer. Returns (msg, consumed) or (nil, 0).
-- msg = { command, seqno, dps } ; dps is nil for non-status frames.
function M.decode(key, buf)
  if #buf < 24 then return nil, 0 end
  local start = buf:find(PREFIX, 1, true)
  if not start then return nil, 0 end
  local seqno = read_u32(buf, start + 4)
  local command = read_u32(buf, start + 8)
  local length = read_u32(buf, start + 12)
  local frame_end = start + 16 + length - 1
  if #buf < frame_end then return nil, 0 end          -- incomplete
  local payload = buf:sub(start + 16, frame_end - 8)   -- strip crc(4)+suffix(4)
  -- retcode: device->app frames put a 4-byte return code before the ciphertext
  if #payload >= 4 and payload:sub(1, 3) ~= "3.3" then
    local rc = read_u32(payload, 1)
    if rc == 0 then payload = payload:sub(5) end
  end
  if payload:sub(1, 3) == "3.3" then payload = payload:sub(16) end -- strip v3.3 header
  local json = nil
  if #payload > 0 then json = crypto.decrypt(key, payload) end
  local dps = nil
  if json then dps = M.extract_dps(json) end
  return { command = command, seqno = seqno, json = json, dps = dps }, frame_end
end

-- Minimal extractor: pull the "dps":{...} object out of the decrypted JSON.
-- (Full JSON parsing is left to st.json in the driver; this keeps decode
-- self-contained and testable without the Edge runtime.)
function M.extract_dps(json)
  local obj = json:match('"dps"%s*:%s*(%b{})')
  if not obj then return nil end
  local dps = {}
  for k, v in obj:gmatch('"([^"]+)"%s*:%s*([^,}]+)') do
    v = v:gsub("%s+$", "")
    if v == "true" then dps[k] = true
    elseif v == "false" then dps[k] = false
    elseif v:sub(1, 1) == '"' then dps[k] = v:sub(2, -2)
    else dps[k] = tonumber(v) or v end
  end
  return dps
end

return M
