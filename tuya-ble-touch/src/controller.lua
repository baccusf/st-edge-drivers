local transport = require "transport"
local cosock = require "cosock"
local socket = require "cosock.socket"
local Reset = require "auto_reset"
local Settings = require "channel_settings"
local M = {}

local function config(p)
  local ip, key, cid = p.ipAddress or "", p.localKey or "", p.childCid or ""
  local a,b,c,d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if not a then return end
  a,b,c,d = tonumber(a),tonumber(b),tonumber(c),tonumber(d)
  if b > 255 or c > 255 or d > 255 or not (a == 10 or (a == 192 and b == 168)
      or (a == 172 and b >= 16 and b <= 31)) then return end
  if #key == 32 and key:match("^%x+$") then
    key = key:gsub("..", function(h) return string.char(tonumber(h,16)) end)
  end
  -- Tuya BLE node IDs can include a literal "uuid" prefix.
  if #key ~= 16 or #cid ~= 16 or not cid:match("^%w+$") then return end
  return {ip=ip, local_key=key, cid=cid}
end

local function settings(p)
  local flags = {on=true, off=false}
  local click = p.mode == "click" or p.mode == "short" or p.mode == "long"
  local values = {
    mode=click and "click" or p.mode, selection=p.mode,
    touchControl=flags[p.touchControl], invert=flags[p.invert],
    shortMs=p.shortMs, longMs=p.longMs, onMs=p.onMs, offMs=p.offMs,
  }
  return values
end

function M.new(device, publish, showSettings)
  local self = setmetatable({device=device, publish=publish, showSettings=showSettings,
    queue={}, recent={}, resets={}}, {__index=M})
  for ch=1,2 do
    self.resets[ch] = Reset.new(device,ch,function()
      if not self.removed then publish(device,ch,"expired") end
    end)
  end
  self:configure(false)
  return self
end

function M:remove()
  self.removed=true
  for _, reset in ipairs(self.resets) do reset:stop() end
end

function M:report(job, status, data)
  local logical = {}
  if data then
    for ch,reset in ipairs(self.resets) do
      local bit = data[tostring(ch)]
      if data[tostring(100+ch)] == "switch" and type(bit) == "boolean" then
        logical[ch] = reset:observe(bit, job.ch == ch and job.started or nil)
      end
    end
  end
  self.publish(self.device,job.ch,status,data,logical)
end

local function same(a, b)
  if not a or not b then return false end
  for k,v in pairs(a) do if b[k] ~= v then return false end end
  for k,v in pairs(b) do if a[k] ~= v then return false end end
  return true
end

function M:edit(ch,name,value)
  if self.removed then return end
  local current = Settings.read(self.device,ch)
  local problem
  if self.current and self.current.started then problem="busy"
  elseif not Settings.visible(current.mode,name) then problem="unavailable"
  elseif not Settings.valid(name,value) then
    problem = name == "autoResetMinutes" and "minutes" or "range"
  end
  if problem then
    self.showSettings(self.device,ch,current)
    self.publish(self.device,ch,problem)
    return
  end
  Settings.set(self.device,ch,name,value)
  self:configure(true,ch)
  return true
end

function M:configure(apply, edited)
  local p = self.device.preferences
  local previous, old = self.cfg, self.channels
  local nextCfg, channels = config(p), {}
  local timerChanged = false
  for ch=1,2 do
    local values = Settings.read(self.device,ch)
    if not edited or edited == ch then self.showSettings(self.device,ch,values) end
    channels[ch] = settings(values)
    local minutes = values.autoResetMinutes
    if values.mode ~= "switch" or not Settings.valid("autoResetMinutes",minutes) then minutes=0 end
    if self.resets[ch]:configure(p.childCid,minutes) then timerChanged=true end
  end
  if old and same(previous,nextCfg) and same(old[1],channels[1]) and same(old[2],channels[2]) then
    if timerChanged then self:submit(0,"refresh") end
    return
  end
  -- A second edit can arrive while the first channel is still being configured.
  -- Keep pending configuration work, but never replay a press.
  local pending = {}
  if self.current and self.current.action == "configure" then pending[self.current.ch] = true end
  for _, job in ipairs(self.queue) do
    if job.action == "configure" then pending[job.ch] = true end
  end
  self.cfg, self.channels = nextCfg, channels
  self.queue = {}
  for ch, pref in ipairs(self.channels) do
    local active = pref.mode ~= "unused"
    if not edited or edited == ch then
      self.publish(self.device,ch,not active and "unused" or (self.cfg and "ready" or "setup"))
    end
    if apply and active and self.cfg and
       (pending[ch] or not same(previous,self.cfg) or not same(old[ch],pref)) then
      self:submit(ch,"configure")
    end
  end
  if self.cfg and #self.queue == 0 then self:submit(0,"refresh") end
end

function M:execute(job)
  local cfg, ch, action = self.cfg, job.ch, job.action
  if not cfg then return nil,"setup" end
  if action == "refresh" then
    local dps = transport.status(cfg)
    return dps, dps and "connected" or "connection"
  end
  local pref = self.channels[ch]
  if pref.mode ~= "click" and pref.mode ~= "switch" then return nil,"unused" end

  local recent = self.recent[ch]
  if action ~= "configure" and recent and os.time() < recent.untilTime then
    if recent.action == action then return nil,"duplicate" end
    socket.sleep(recent.untilTime - os.time())
    if self.removed or cfg ~= self.cfg then return nil,"changed" end
  end
  self.publish(self.device,ch,"working")
  local reset = self.resets[ch]
  -- The timer callback can be queued behind a command at the same second.
  if reset.since and os.time() >= reset.since + reset.seconds then reset:schedule() end
  local offBit = reset.offBit
  return transport.perform(cfg,ch,pref,action,function()
    return not self.removed and self.cfg == cfg and reset.offBit == offBit
  end,function()
    job.started = os.time()
    -- Keep an in-flight manual OFF from racing the local expiry callback.
    reset:stop()
    self.recent[ch] = {action=action, untilTime=job.started+5}
  end,offBit)
end

local success = {connected=true, configured=true, done=true, unchanged=true}
local function supported(pref, action)
  if action == "configure" then return true end
  if pref.mode == "switch" then return action == "on" or action == "off" end
  return pref.mode == "click" and (action == "short" or action == "long")
    and (pref.selection == "click" or pref.selection == action)
end

function M:submit(ch, action)
  if self.removed then return end
  if ch == 0 then
    if action ~= "refresh" or self.busy then return end
  else
    if not self.channels[ch] or not supported(self.channels[ch],action) then return end
  end
  local function duplicate(job)
    return job and job.ch == ch and job.action == action and job.cfg == self.cfg
  end
  if duplicate(self.current) then return end
  for _, job in ipairs(self.queue) do if duplicate(job) then return end end
  if #self.queue >= 4 then return self.publish(self.device,ch,"busy") end
  table.insert(self.queue,{ch=ch, action=action, cfg=self.cfg})
  if self.busy then return end
  self.busy = true
  cosock.spawn(function()
    while not self.removed and #self.queue > 0 do
      local job = table.remove(self.queue,1)
      self.current = job
      local ok, data, status = pcall(self.execute,self,job)
      if not ok then data,status = nil,job.started and "uncertain" or "connection" end
      if not self.removed and job.cfg == self.cfg then
        if job.started then
          local recent = self.recent[job.ch]
          recent.untilTime = math.max(recent.untilTime,os.time()+2)
        end
        if not success[status] then
          -- A failed action must never leave delayed physical presses queued.
          local keep = {}
          for _,q in ipairs(self.queue) do
            if q.action == "configure" then keep[#keep+1]=q end
          end
          self.queue = keep
        end
        self:report(job,status,data)
      end
      if job.started and not self.removed then
        local reset = self.resets[job.ch]
        if reset.since and not reset.timer then reset:schedule() end
      end
    end
    self.current,self.busy = nil,false
  end, "Fingerbot commands")
end

return M
