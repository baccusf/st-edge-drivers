-- Dispatches raw frames (from tuya.framing) to either the unsolicited-state
-- handler or a pending request's callback.
--
-- cmd is the discriminator, not "decodes to something with dps": STATUS (8)
-- is the fan pushing its authoritative state — caused by our own CONTROL, the
-- physical remote, or the Smart Life app, indistinguishably — and must always
-- reach on_push. Every other frame only matters as the reply to a specific
-- outstanding request, matched by seqno; an unmatched one is dropped.
local protocol = require "tuya.protocol"

local STATUS = protocol.STATUS

local Router = {}
Router.__index = Router

function Router.new()
  return setmetatable({ pending = {} }, Router)
end

-- Register callback(decoded) to run when a non-STATUS frame with this seqno
-- arrives. Overwrites any previous registration for the same seqno.
function Router:await(seqno, callback)
  self.pending[seqno] = callback
end

-- Drop a pending registration without invoking it (e.g. on timeout).
function Router:cancel(seqno)
  self.pending[seqno] = nil
end

-- raw = {seqno, cmd, payload} as produced by tuya.framing.feed.
-- decode_fn(raw) -> decoded table, or nil if the payload didn't decrypt/parse.
function Router:on_frame(raw, decode_fn, on_push)
  if raw.cmd == STATUS then
    local decoded = decode_fn(raw)
    if decoded and on_push then on_push(decoded) end
    return
  end

  local cb = self.pending[raw.seqno]
  if not cb then return end
  self.pending[raw.seqno] = nil
  cb(decode_fn(raw))
end

return Router
