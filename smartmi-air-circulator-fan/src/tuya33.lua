-- Tuya v3.3 local client for the Smartmi fan — persistent connection.
--
-- One TCP connection is held open for the device's lifetime instead of being
-- opened per request. This matters because this fan pushes its authoritative
-- state as an unsolicited cmd=8 STATUS frame whenever it changes — including
-- changes made by the physical remote or the Smart Life app, not just by our
-- own commands. A short-lived, per-request socket is only ever open around a
-- request WE initiated, so it never observes those externally-triggered
-- pushes; only a connection that stays open and is continuously read can.
--
-- A single background reader coroutine (cosock.spawn) owns the socket and is
-- the only reader of it; framing.lua turns its incremental byte stream into
-- discrete frames (buffered, resyncing past corruption) and router.lua
-- dispatches each one: STATUS frames always go to on_push (the driver's
-- emit_status), everything else resolves a matching pending request by
-- seqno. Sends (CONTROL / DP_QUERY / heartbeat) go out on the same socket
-- from whichever context calls them (capability handler or poll timer) —
-- safe because cosock is cooperative, so those calls never truly overlap
-- each other; only the read side runs concurrently with them.
local socket = require "cosock.socket"
local cosock = require "cosock"
local json = require "st.json"
local security = require "st.security"
local log = require "log"
local framing = require "tuya.framing"
local Router = require "tuya.router"

local M = {}

local PORT = 6668
local CONNECT_TIMEOUT = 7
-- Empirically this fan doesn't push a state change the instant it happens —
-- it appears to flush its pending status near the end of whatever session
-- it's currently holding open (which it closes on its own every ~30-90s),
-- not evenly throughout the connection's lifetime. So the read timeout here
-- doubles as a self-imposed session length: on timeout we tear down and
-- reconnect (immediately re-querying) rather than wait indefinitely for the
-- device to decide when to talk, bounding worst-case sync latency by how
-- often we force a fresh session instead of by the device's own schedule.
local CYCLE_INTERVAL = 3
local MIN_BACKOFF = 2
local MAX_BACKOFF = 60
local CMD_CONTROL = 0x07
local CMD_DP_QUERY = 0x0A
local CMD_DP_QUERY_NEW = 0x10
local PROTOCOL_33_HEADER = "3.3" .. string.rep("\0", 12)
local AES_ECB = { cipher = "aes128-ecb", padding = true }

-- Accept a raw 16-byte key or 32 hex chars; return 16 raw bytes.
function M.normalize_key(key)
  if type(key) == "string" and #key == 32 and key:match("^[0-9a-fA-F]+$") then
    return (key:gsub("..", function(h) return string.char(tonumber(h, 16)) end))
  end
  return key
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

local function compact_json(t)
  return (json.encode(t):gsub("%s+", ""))
end

local function encode_command(seqno, cmd, plaintext, key)
  local encrypted = security.encrypt_bytes(plaintext, key, AES_ECB)
  if cmd ~= CMD_DP_QUERY and cmd ~= CMD_DP_QUERY_NEW then
    encrypted = PROTOCOL_33_HEADER .. encrypted
  end
  return framing.pack(seqno, cmd, encrypted)
end

-- Try candidate ciphertext slices (whole payload, retcode-stripped, and
-- 3.3-header-stripped). Only block-aligned candidates are attempted; the
-- first that decrypts to a real dps object wins. The ciphertext is prefixed
-- by a retcode and/or a version header whose exact size varies by frame/
-- firmware (this fan's cmd=8 push uses an 11-byte prefix, not the classic
-- 4+15), so rather than assume a fixed layout, scan every block-aligned
-- suffix, longest first, and accept the first that decrypts to a table
-- containing a `dps` table. (Approach verified empirically against this fan.)
local function decode_payload(raw, key)
  local payload = raw and raw.payload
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
    tostring(raw.cmd), #payload, to_hex(payload, 16)))
  return nil
end

-- Connection --------------------------------------------------------------

local Connection = {}
Connection.__index = Connection

-- cfg = {ip, device_id, key}. on_push(decoded) is called for every frame that
-- decodes to a dps table — both unsolicited STATUS pushes and successful
-- query replies.
function M.connect(cfg, on_push)
  return setmetatable({
    cfg = cfg,
    on_push = on_push,
    seqno = 0,
    wanted = false,
    generation = 0,
    sock = nil,
  }, Connection)
end

function Connection:is_connected()
  return self.sock ~= nil
end

local function push_if_decoded(self, decoded)
  if decoded and decoded.dps and self.on_push then self.on_push(decoded) end
end

local function send_frame(self, cmd, plaintext)
  local sock = self.sock
  if not sock then return false, nil end
  self.seqno = self.seqno + 1
  local seqno = self.seqno
  local ok, err = pcall(function()
    assert(sock:send(encode_command(seqno, cmd, plaintext, self.cfg.key)))
  end)
  if not ok then
    log.warn(string.format("Smartmi send failed (cmd=0x%02X): %s", cmd, tostring(err)))
    return false, nil
  end
  return true, seqno
end

function Connection:send_control(values)
  local payload = compact_json({
    devId = self.cfg.device_id, uid = self.cfg.device_id,
    t = tostring(os.time()), dps = values,
  })
  local sent = send_frame(self, CMD_CONTROL, payload)
  return sent
end

local function send_query_cmd(self, cmd)
  local payload = compact_json({
    gwId = self.cfg.device_id, devId = self.cfg.device_id,
    uid = self.cfg.device_id, t = tostring(os.time()),
  })
  local sent, seqno = send_frame(self, cmd, payload)
  if sent and self.router then
    self.router:await(seqno, function(decoded) push_if_decoded(self, decoded) end)
  end
  return sent
end

-- Best-effort status resync. This fan is known to ignore classic DP_QUERY
-- much of the time, hence trying both forms; any reply that does arrive is
-- routed to on_push like any other frame. Not required for correctness —
-- unsolicited STATUS pushes are the primary sync path — only for nudging a
-- refresh (e.g. manual "refresh" command, or catching up after a reconnect).
function Connection:send_query()
  local a = send_query_cmd(self, CMD_DP_QUERY)
  local b = send_query_cmd(self, CMD_DP_QUERY_NEW)
  return a or b
end

-- Reads until either a real disconnect/error or CYCLE_INTERVAL passes with
-- nothing arriving. Returns "timeout" for the latter (expected, not an
-- error) so the caller can reconnect immediately without backoff; any other
-- return value is a genuine close/error worth backing off from.
local function read_loop(self, my_gen)
  local buf = ""
  while self.wanted and self.generation == my_gen do
    local data, err, partial = self.sock:receive(4096)
    data = data or partial
    if not data or #data == 0 then
      if err == "timeout" then
        log.debug("Smartmi connection cycling (idle " .. CYCLE_INTERVAL .. "s)")
      else
        log.info("Smartmi connection read ended: " .. tostring(err))
      end
      return err
    end
    local frames
    frames, buf = framing.feed(buf .. data)
    for _, raw in ipairs(frames) do
      self.router:on_frame(raw, function(r) return decode_payload(r, self.cfg.key) end,
        function(decoded) push_if_decoded(self, decoded) end)
    end
  end
end

local function run(self, my_gen)
  local backoff = MIN_BACKOFF
  while self.wanted and self.generation == my_gen do
    local sock, terr = socket.tcp()
    if not sock then
      log.warn("Smartmi tcp() failed: " .. tostring(terr))
    else
      sock:settimeout(CONNECT_TIMEOUT)
      local ok, cerr = sock:connect(self.cfg.ip, PORT)
      if not ok then
        log.info(string.format("Smartmi connect failed (%s): %s", self.cfg.ip, tostring(cerr)))
        pcall(function() sock:close() end)
      else
        log.info(string.format("Smartmi connected %s:%d", self.cfg.ip, PORT))
        sock:settimeout(CYCLE_INTERVAL)
        self.sock = sock
        self.router = Router.new()
        backoff = MIN_BACKOFF
        self:send_query() -- catch up on state immediately after (re)connecting
        local reason = read_loop(self, my_gen)
        self.sock = nil
        pcall(function() sock:close() end)
        if reason == "timeout" then
          goto continue -- expected cycle boundary, reconnect right away
        end
      end
    end
    if self.wanted and self.generation == my_gen then
      socket.sleep(backoff)
      backoff = math.min(backoff * 2, MAX_BACKOFF)
    end
    ::continue::
  end
end

function Connection:start()
  if self.wanted then return end
  self.wanted = true
  self.generation = self.generation + 1
  local my_gen = self.generation
  cosock.spawn(function() run(self, my_gen) end, "smartmi-fan-connection")
end

function Connection:stop()
  self.wanted = false
  self.generation = self.generation + 1
  if self.sock then
    pcall(function() self.sock:close() end)
    self.sock = nil
  end
end

M.Connection = Connection

return M
