-- Tuya v3.3 local client for the Smartmi fan.
-- Socket + framing based on the proven WoongTs/tuya-fan-1570C implementation
-- (Edge-native st.security AES-128-ECB). Robustness additions:
--   * localKey accepted as raw 16 bytes OR 32 hex chars (keyboard-safe entry)
--   * response decode auto-detects the ciphertext offset (retcode / 3.3 header)
--     by trying block-aligned candidates and keeping the one that yields JSON
--   * decode never throws; SET is fire-and-poll (success once the frame is sent)
local socket = require "cosock.socket"
local json = require "st.json"
local security = require "st.security"
local log = require "log"

local M = {}

local PORT = 6668
local TIMEOUT = 7
local PREFIX = 0x000055AA
local SUFFIX = 0x0000AA55
local CMD_CONTROL = 0x07
local CMD_DP_QUERY = 0x0A
local CMD_DP_QUERY_NEW = 0x10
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

local function to_hex(s, n)
  n = math.min(n or #s, #s)
  return (s:sub(1, n):gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

local function strip_json(plain)
  if not plain then return nil end
  local first = plain:find("{", 1, true)
  local last
  for i = #plain, 1, -1 do
    if plain:sub(i, i) == "}" then last = i break end
  end
  if not first or not last or last < first then return nil end
  return plain:sub(first, last)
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

-- Returns { seqno, cmd, payload } where payload is everything between the
-- length field and the trailing crc(4)+suffix(4) — retcode NOT stripped here.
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
  return { seqno = seqno, cmd = cmd, payload = rest:sub(1, #rest - 8) }
end

local function encode_command(seqno, cmd, plaintext, key)
  local encrypted = security.encrypt_bytes(plaintext, key, AES_ECB)
  if cmd ~= CMD_DP_QUERY and cmd ~= CMD_DP_QUERY_NEW then
    encrypted = PROTOCOL_33_HEADER .. encrypted
  end
  return pack_message(seqno, cmd, encrypted)
end

-- Try candidate ciphertext slices (whole payload, retcode-stripped, and
-- 3.3-header-stripped). Only block-aligned candidates are attempted; the first
-- that decrypts to a real dps object wins. The ciphertext is prefixed by a
-- retcode and/or a version header whose exact size varies by frame/firmware
-- (our fan's cmd=8 push uses an 11-byte prefix, not the classic 4+15). Rather
-- than encode a fixed layout, scan every block-aligned suffix, longest first,
-- and accept the first that decrypts to a table containing a `dps` table.
-- (Approach verified with Codex.)
local function decode_payload(message, key)
  local payload = message and message.payload
  if not payload or #payload == 0 then return nil end

  for o = 0, #payload - 16 do
    local ciphertext = payload:sub(o + 1)
    if (#ciphertext % 16) == 0 then
      local ok, plain = pcall(security.decrypt_bytes, ciphertext, key, AES_ECB)
      if ok and plain then
        local body = strip_json(plain)
        if body then
          local dok, decoded = pcall(json.decode, body)
          if dok and type(decoded) == "table" then
            if type(decoded.dps) ~= "table"
                and type(decoded.data) == "table"
                and type(decoded.data.dps) == "table" then
              decoded.dps = decoded.data.dps
            end
            if type(decoded.dps) == "table" then
              return decoded
            end
          end
        end
      end
    end
  end

  log.warn(string.format("Smartmi decode: no dps (cmd=%s len=%d head=%s)",
    tostring(message.cmd), #payload, to_hex(payload, 16)))
  return nil
end

local function compact_json(t)
  return (json.encode(t):gsub("%s+", ""))
end

-- Sends the command; reads up to 3 frames looking for a decodable one.
-- Never throws on receive/decode. Throws only on connect/send failure.
-- Returns (send_ok, decoded_or_nil).
local function request(cfg, cmd, plaintext)
  local sock, terr = socket.tcp()
  if not sock then error("tcp() failed: " .. tostring(terr)) end
  sock:settimeout(TIMEOUT)
  log.info(string.format("Smartmi request: connect %s:%d cmd=0x%02X", cfg.ip, PORT, cmd))
  local ok, err = sock:connect(cfg.ip, PORT)
  if not ok then sock:close() error("TCP connect failed: " .. tostring(err)) end

  -- Preserve the real encode/send error instead of collapsing it (Codex note).
  local send_ok, send_err = pcall(function()
    local frame = encode_command(1, cmd, plaintext, cfg.key)
    assert(sock:send(frame))
    log.info(string.format("Smartmi request: sent cmd=0x%02X (%d bytes)", cmd, #frame))
  end)

  local decoded = nil
  if send_ok then
    -- This fan replies to a CONTROL with a bare ACK (cmd=7, len=4), then pushes
    -- the real state as a separate cmd=8 frame a beat later. Shorten the wait and
    -- drain several frames so that cmd=8 push is captured (not just the ACK).
    sock:settimeout(2)
    for _ = 1, 5 do
      local rok, msg = pcall(receive_message, sock)
      if not rok then break end
      if msg.payload and #msg.payload > 0 then
        local d = decode_payload(msg, cfg.key)
        if d then decoded = d break end
      end
    end
  end

  sock:close()
  if not send_ok then error("send failed: " .. tostring(send_err)) end
  return true, decoded
end

function M.status(cfg)
  local function query(cmd)
    local payload = compact_json({
      gwId = cfg.device_id, devId = cfg.device_id,
      uid = cfg.device_id, t = tostring(os.time()),
    })
    local ok, _, decoded = pcall(request, cfg, cmd, payload)
    if ok then return decoded end
    return nil
  end
  -- Our fan often ignores classic DP_QUERY; fall back to DP_QUERY_NEW.
  return query(CMD_DP_QUERY) or query(CMD_DP_QUERY_NEW)
end

-- Returns (sent_ok, decoded). The CONTROL response usually carries the
-- updated dps, which the caller can use as authoritative state.
function M.set_values(cfg, values)
  local payload = compact_json({
    devId = cfg.device_id, uid = cfg.device_id,
    t = tostring(os.time()), dps = values,
  })
  local sent, decoded = request(cfg, CMD_CONTROL, payload) -- throws on send failure
  return sent == true, decoded
end

return M
