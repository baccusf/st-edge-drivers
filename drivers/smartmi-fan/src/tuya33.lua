-- Tuya v3.3 local client for the Smartmi fan.
-- Socket + framing based on the proven WoongTs/tuya-fan-1570C implementation
-- (uses the Edge-native st.security for AES-128-ECB). Additions:
--   * accepts the local key as raw 16 bytes OR 32 hex chars (avoids mobile
--     keyboard mangling of special characters)
--   * 3.3 only (our fan is always 3.3)
local socket = require "cosock.socket"
local json = require "st.json"
local security = require "st.security"

local M = {}

local PORT = 6668
local TIMEOUT = 7
local PREFIX = 0x000055AA
local SUFFIX = 0x0000AA55
local CMD_CONTROL = 0x07
local CMD_DP_QUERY = 0x0A
local PROTOCOL_33_HEADER = "3.3" .. string.rep("\0", 12)
local AES_ECB = { cipher = "aes128-ecb", padding = true }
local UINT32_MASK = 0xFFFFFFFF

-- Accept a raw 16-byte key or 32 hex chars; return 16 raw bytes.
function M.normalize_key(key)
  if type(key) == "string" and #key == 32 and key:match("^[0-9a-fA-F]+$") then
    return (key:gsub("..", function(h) return string.char(tonumber(h, 16)) end))
  end
  return key
end

local function crc32(data)
  local crc = UINT32_MASK
  for i = 1, #data do
    crc = crc ~ data:byte(i)
    for _ = 1, 8 do
      local mask = -(crc & 1)
      crc = ((crc >> 1) ~ (0xEDB88320 & mask)) & UINT32_MASK
    end
  end
  return (~crc) & UINT32_MASK
end

local function strip_json(payload)
  local first = payload:find("{", 1, true)
  local last
  for i = #payload, 1, -1 do
    if payload:sub(i, i) == "}" then last = i break end
  end
  if not first or not last or last < first then return nil end
  return payload:sub(first, last)
end

local function pack_message(seqno, cmd, payload)
  local length = #payload + 8
  local header = string.pack(">I4I4I4I4", PREFIX, seqno, cmd, length)
  local body = header .. payload
  return body .. string.pack(">I4I4", crc32(body), SUFFIX)
end

local function read_exact(sock, len)
  local chunks, remaining = {}, len
  while remaining > 0 do
    local data, err, partial = sock:receive(remaining)
    data = data or partial
    if not data or #data == 0 then
      error("socket receive failed: " .. tostring(err))
    end
    chunks[#chunks + 1] = data
    remaining = remaining - #data
  end
  return table.concat(chunks)
end

local function receive_message(sock)
  local header = read_exact(sock, 16)
  local prefix, seqno, cmd, length = string.unpack(">I4I4I4I4", header)
  if prefix ~= PREFIX then error(string.format("bad prefix 0x%08X", prefix)) end
  if length < 12 or length > 4096 then error("bad length " .. tostring(length)) end
  local rest = read_exact(sock, length)
  local signed = header .. rest:sub(1, #rest - 8)
  local actual_crc, suffix = string.unpack(">I4I4", rest:sub(#rest - 7))
  if suffix ~= SUFFIX then error(string.format("bad suffix 0x%08X", suffix)) end
  if actual_crc ~= crc32(signed) then error("CRC check failed") end
  return { seqno = seqno, cmd = cmd, payload = rest:sub(5, #rest - 8) }
end

local function encode_command(seqno, cmd, plaintext, key)
  local encrypted = security.encrypt_bytes(plaintext, key, AES_ECB)
  if cmd ~= CMD_DP_QUERY then
    encrypted = PROTOCOL_33_HEADER .. encrypted
  end
  return pack_message(seqno, cmd, encrypted)
end

local function decode_payload(message, key)
  if not message or not message.payload or #message.payload == 0 then return nil end
  local encrypted = message.payload
  if encrypted:sub(1, #PROTOCOL_33_HEADER) == PROTOCOL_33_HEADER then
    encrypted = encrypted:sub(#PROTOCOL_33_HEADER + 1)
  end
  local plain = security.decrypt_bytes(encrypted, key, AES_ECB)
  local body = strip_json(plain)
  if not body then return nil end
  return json.decode(body)
end

local function compact_json(t)
  return (json.encode(t):gsub("%s+", ""))
end

-- cfg = { ip, device_id, key(16 raw bytes) }
local function request(cfg, cmd, plaintext)
  local sock = assert(socket.tcp())
  sock:settimeout(TIMEOUT)
  local ok, err = sock:connect(cfg.ip, PORT)
  if not ok then sock:close() error("TCP connect failed: " .. tostring(err)) end

  local rok, resp = pcall(function()
    assert(sock:send(encode_command(1, cmd, plaintext, cfg.key)))
    for _ = 1, 3 do
      local msg = receive_message(sock)
      if msg.payload and #msg.payload > 0 then
        local decoded = decode_payload(msg, cfg.key)
        if decoded then return decoded end
      end
    end
    return nil
  end)
  sock:close()
  if not rok then error(resp) end
  return resp
end

function M.status(cfg)
  local payload = compact_json({
    gwId = cfg.device_id, devId = cfg.device_id,
    uid = cfg.device_id, t = tostring(os.time()),
  })
  return request(cfg, CMD_DP_QUERY, payload)
end

function M.set_values(cfg, values)
  local payload = compact_json({
    devId = cfg.device_id, uid = cfg.device_id,
    t = tostring(os.time()), dps = values,
  })
  local resp = request(cfg, CMD_CONTROL, payload)
  return resp ~= nil, resp
end

return M
