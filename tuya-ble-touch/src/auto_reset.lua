-- The gateway's switch DP is an alternating trigger. Remember which physical
-- bit means logical OFF, so an expiry never needs a compensating touch.
local Reset = {}
Reset.__index = Reset

function Reset.new(device, channel, expired)
  local key = "switchReset" .. channel
  return setmetatable({
    device=device, key=key, expired=expired, saved=device:get_field(key),
    offBit=false, seconds=0,
  }, Reset)
end

function Reset:stop()
  if self.timer then
    self.device.thread:cancel_timer(self.timer)
    self.timer = nil
  end
end

function Reset:save()
  local record
  if self.seconds > 0 then
    record = {cid=self.cid, offBit=self.offBit, since=self.since}
  end
  self.device:set_field(self.key, record, {persist=true})
end

function Reset:schedule()
  self:stop()
  if not self.since then return end
  local left = self.since + self.seconds - os.time()
  if left <= 0 then
    -- ON was the opposite bit. The device stays there while the app goes OFF.
    self.offBit, self.since = not self.offBit, nil
    self:save()
    self.expired()
    return
  end
  local timer
  timer = self.device.thread:call_with_delay(left, function()
    if self.timer ~= timer then return end
    self.timer = nil
    self:schedule()
  end, self.key)
  self.timer = timer
end

function Reset:configure(cid, minutes)
  local seconds = minutes * 60
  if self.cid == cid and self.seconds == seconds and not self.saved then return false end
  local saved = self.saved
  self.saved = nil
  if seconds == 0 or self.cid ~= cid then
    self.offBit, self.since = false, nil
    if seconds > 0 and saved and saved.cid == cid then
      self.offBit = saved.offBit == true
      if type(saved.since) == "number" then self.since = saved.since end
    end
  end
  self.cid, self.seconds = cid, seconds
  self:save()
  self:schedule()
  return true
end

-- A refresh of an already-ON channel must not extend its timer.
function Reset:observe(bit, started)
  if self.seconds == 0 then return bit end
  local on = bit ~= self.offBit
  if on ~= (self.since ~= nil) then
    self.since = on and (started or os.time()) or nil
    self:save()
    self:schedule()
  end
  return bit ~= self.offBit
end

return Reset
