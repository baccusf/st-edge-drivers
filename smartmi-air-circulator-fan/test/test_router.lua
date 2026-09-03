-- Tests for tuya.router: dispatches raw frames (as produced by tuya.framing)
-- to either an unsolicited-push handler or a pending request's callback.
--
-- Why cmd is the discriminator, not "has dps": cmd=8 (STATUS) is the fan
-- pushing its authoritative state — whether that state change was caused by
-- our own CONTROL, the physical remote, or the Smart Life app. It must always
-- reach on_push. Everything else (CONTROL ack, DP_QUERY reply) only matters
-- as the answer to a specific outstanding request, matched by seqno.
local router = require "tuya.router"
local protocol = require "tuya.protocol"

local n = 0
local function check(name, cond)
  n = n + 1
  if not cond then error("FAIL: " .. name, 2) end
end

local CONTROL, STATUS, DP_QUERY = protocol.CONTROL, protocol.STATUS, protocol.DP_QUERY
check("protocol exposes STATUS=8", STATUS == 8)

-- A fake decode_fn: turns a raw frame into a decoded table by tag, or nil to
-- simulate an undecryptable/corrupt payload. Keeps these tests free of any
-- real crypto dependency (which needs the Edge-only st.security module).
local function fake_decode(raw)
  if raw.payload == "UNDECODABLE" then return nil end
  return { seqno = raw.seqno, cmd = raw.cmd, dps = { marker = raw.payload } }
end

local function raw(seqno, cmd, payload)
  return { seqno = seqno, cmd = cmd, payload = payload }
end

-- 1. A STATUS frame with nothing pending goes straight to on_push.
do
  local r = router.new()
  local pushed = nil
  r:on_frame(raw(5, STATUS, "state-a"), fake_decode, function(msg) pushed = msg end)
  check("status->push: fired", pushed ~= nil)
  check("status->push: payload", pushed.dps.marker == "state-a")
end

-- 2. A STATUS frame arrives while a request is pending (even under the same
--    seqno): it still goes to on_push, and the pending callback is untouched.
do
  local r = router.new()
  local resolved = false
  r:await(5, function() resolved = true end)
  local pushed = nil
  r:on_frame(raw(5, STATUS, "state-b"), fake_decode, function(msg) pushed = msg end)
  check("status while pending: push still fires", pushed ~= nil)
  check("status while pending: pending callback not consumed", resolved == false)
end

-- 3. A non-STATUS frame matching a pending seqno resolves that request and
--    clears it (a second matching frame does nothing further).
do
  local r = router.new()
  local got = "unset"
  r:await(7, function(msg) got = msg end)
  r:on_frame(raw(7, CONTROL, "ack-body"), fake_decode, nil)
  check("resolve: callback ran", got ~= "unset")
  check("resolve: decoded payload", got.dps.marker == "ack-body")

  local second_call = false
  r:on_frame(raw(7, CONTROL, "ack-body-2"), fake_decode, function() second_call = true end)
  check("resolve: cleared after first match (no push either)", second_call == false)
end

-- 4. A non-STATUS frame with no matching pending request is dropped silently.
do
  local r = router.new()
  local pushed = false
  r:on_frame(raw(9, DP_QUERY, "unrequested"), fake_decode, function() pushed = true end)
  check("unmatched non-status: not pushed", pushed == false)
end

-- 5. A STATUS frame whose payload fails to decode never reaches on_push.
do
  local r = router.new()
  local pushed = false
  r:on_frame(raw(1, STATUS, "UNDECODABLE"), fake_decode, function() pushed = true end)
  check("undecodable status: not pushed", pushed == false)
end

-- 6. A matched pending request still fires its callback (with nil) when the
--    reply fails to decode — distinct from "no reply arrived at all".
do
  local r = router.new()
  local called, got = false, "unset"
  r:await(3, function(msg) called = true got = msg end)
  r:on_frame(raw(3, CONTROL, "UNDECODABLE"), fake_decode, nil)
  check("undecodable reply: callback still runs", called == true)
  check("undecodable reply: callback gets nil", got == nil)
end

-- 7. cancel() prevents a later matching frame from invoking the callback.
do
  local r = router.new()
  local called = false
  r:await(4, function() called = true end)
  r:cancel(4)
  r:on_frame(raw(4, CONTROL, "late-reply"), fake_decode, nil)
  check("cancel: callback not invoked", called == false)
end

print(string.format("test_router: %d checks passed", n))
