local socket = require "cosock.socket"
local uuid = require "st.utils.generate_uuid_v4"
local json = require "st.json"
local wire = require "tuya.wire"
local M = {}

local function send(sock, packet)
  assert(sock:send(packet) == #packet, "incomplete send")
end

local function read_child(sock, session, cid)
  send(sock, session:query(cid))
  for _ = 1, 6 do
    local cmd, body = session:receive(sock)
    if (cmd == 16 or cmd == 8 or cmd == 10) and body ~= "" then
      local r = json.decode(body)
      local data = type(r.data) == "table" and r.data or {}
      local dps = r.dps or data.dps
      if (r.cid or data.cid) == cid and (not data.cid or data.cid == cid)
          and type(dps) == "table" and next(dps) then return dps end
    end
  end
  error("no child status")
end

-- Each observation uses a new authenticated query, never a cached control ACK.
local function observe(cfg, callback)
  local sock = assert(socket.tcp())
  local ok, result = pcall(function()
    sock:settimeout(4)
    assert(sock:connect(cfg.ip, 6668))
    local nonce = uuid():gsub("-", ""):gsub("%x%x", function(x) return string.char(tonumber(x,16)) end)
    local session = wire.new(cfg.local_key, nonce)
    send(sock, session:start())
    local cmd, challenge = session:receive(sock)
    assert(cmd == 4, "unexpected handshake")
    send(sock, session:finish(challenge))
    local dps = read_child(sock, session, cfg.cid)
    if callback then
      callback(dps, function(dp, value)
        send(sock, session:control(cfg.cid, dp, value))
      end)
    end
    return dps
  end)
  pcall(sock.close, sock)
  if ok then return result end
  return nil
end

function M.status(cfg)
  return observe(cfg)
end

-- Recheck the entire channel before each write. Each DP is sent at most once
-- during preparation, even if an old report arrives after a newer one.
local function prepare(cfg, ch, p, action, allowed, before, offBit)
  local bit, mode, on, off = tostring(ch), 100+ch, 102+ch, 116+ch
  local manualTouch, invert = 104+ch, 106+ch
  local pending, target, original, triggered, duration, restore, outcome
  local written = {}
  local function step(dps, write)
    if not allowed() then outcome="changed"; return end
    local function get(dp) return dps[tostring(dp)] end
    if type(dps[bit]) ~= "boolean" or not get(mode) then outcome="mode"; return end
    if pending then
      if get(pending) ~= written[pending] then return end
      pending = nil
    end

    local function ensure(dp, value)
      if value == nil or get(dp) == value then return true end
      if written[dp] ~= nil or type(get(dp)) ~= type(value) then
        outcome="settings"
        return false
      end
      pending, written[dp] = dp, value
      write(dp, value)
      return false
    end

    if not ensure(mode, p.mode) then return end
    -- DP 105/106 controls local finger input only. Never change it for a press.
    if action == "configure" and not ensure(manualTouch, p.touchControl) then return end
    if p.mode == "switch" and not ensure(invert, p.invert) then return end
    if action == "configure" then
      if p.mode == "switch" and not ensure(on, p.onMs) then return end
      if p.mode == "switch" and not ensure(off, p.offMs) then return end
      outcome="configured"
      return
    end
    if get(118+ch) ~= 0 then outcome="double"; return end
    if original == nil then
      original = dps[bit]
      target = not original
      if action == "on" or action == "off" then
        target = (action == "on") ~= offBit
        if original == target then outcome="unchanged"; return end
      end
    elseif original ~= dps[bit] then
      -- An external command during a duration change invalidates our direction.
      outcome="changed"
      return
    end
    local useOff = p.mode == "switch" and not target
    local dp = useOff and off or on
    local normal = useOff and p.offMs or p.onMs
    -- Physical direction selects the DP. Logical direction selects the time.
    local logicalMs = (p.mode == "switch" and target == offBit) and p.offMs or p.onMs
    duration = ({short=p.shortMs, long=p.longMs})[action] or logicalMs
    if not ensure(dp, duration) then return end
    if p.mode == "switch" and duration ~= normal then restore = {dp=dp, value=normal} end
    before()
    triggered = true
    write(ch, target)
  end

  local delay = {2, 3, 5}
  local tries = 0
  while true do
    local previous = pending
    local dps = observe(cfg, step)
    if triggered then
      if not dps then return nil, "uncertain" end
      return {target=target, duration=duration, restore=restore}
    end
    if not dps then return nil, "connection" end
    if outcome then return {dps=dps}, outcome end
    tries = pending == previous and tries+1 or 1
    if not delay[tries] then return nil, "settings" end
    socket.sleep(delay[tries])
  end
end

function M.perform(cfg, ch, p, action, allowed, before, offBit)
  if action ~= "configure" then
    if p.mode == "click" then
      if (action ~= "short" and action ~= "long") or
          (p.selection and p.selection ~= "click" and p.selection ~= action) then return nil,"unavailable" end
    elseif p.mode ~= "switch" or (action ~= "on" and action ~= "off") then
      return nil,"unavailable"
    end
  end
  local plan, reason = prepare(cfg, ch, p, action, allowed, before, offBit == true)
  if reason then return plan and plan.dps, reason end
  local reset = plan.restore
  local sent, confirmed, changed
  local function verify(dps, write)
    if dps[tostring(ch)] ~= plan.target then return end
    if not reset then confirmed=true; return end
    local current = dps[tostring(reset.dp)]
    if current == reset.value then confirmed=true; return end
    if current ~= plan.duration or not allowed() or dps[tostring(100+ch)] ~= p.mode then
      changed = true
      return
    end
    if not sent then
      sent = true
      write(reset.dp, reset.value)
    end
  end
  -- Never re-send a trigger. Allow separate bounded readback windows for
  -- observing the trigger and restoring the default duration.
  local tries = 0
  local delays = {math.max(3, plan.duration/1000), 4, 7}
  repeat
    tries = tries + 1
    socket.sleep(delays[tries])
    local wasSent = sent
    local dps = observe(cfg, verify)
    if changed then return dps, "restore" end
    if confirmed then return dps, "done" end
    if sent and not wasSent then tries, delays = 0, {2,3,5} end
  until tries == #delays
  return nil, sent and "restore" or "uncertain"
end

return M
