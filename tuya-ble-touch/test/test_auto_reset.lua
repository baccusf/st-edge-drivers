-- Run both channels through the real driver and transport with a virtual clock
-- and a gateway whose physical bits can only change through explicit writes.
local now, timers, fields, events = 1000, {}, {}, {main={},channel2={}}
local writes, connections, handlers = {}, 0
local bits = {["1"]=false,["2"]=false}
local prefs = {ipAddress="192.168.1.7",localKey=("00"):rep(16),childCid="0123456789abcdef",
  mode1="switch",mode2="switch",autoResetMinutes1=20,autoResetMinutes2=40}
for i=1,2 do
  bits[tostring(100+i)]="switch"
  bits[tostring(102+i)]=500
  bits[tostring(116+i)]=2000
  bits[tostring(118+i)]=0
end
os.time=function() return now end
local function advance(t)
  assert(t>=now)
  now=t
  for timer in pairs(timers) do
    if timer.at<=t then timers[timer]=nil; timer.callback() end
  end
end
local device={
  supports_capability_by_id=function(_,id) return not id:match("Short$") and not id:match("Long$") end,
  try_update_metadata=function() end,
  preferences=prefs,profile={components={main="main",channel2="channel2"}},
  get_field=function(_,key) return fields[key] end,
  set_field=function(_,key,value,opts)
    if key~="controller" and key~="requestedProfile" then assert(opts.persist) end
    fields[key]=value
  end,
  emit_component_event=function(_,ch,e) events[ch][e.name]=e.value end,
  thread={
    call_with_delay=function(_,seconds,fn)
      local timer={at=now+seconds,callback=fn}
      timers[timer]=true
      return timer
    end,
    cancel_timer=function(_,timer) timers[timer]=nil end,
  },
}
local function cap(id)
  return setmetatable({ID=id},{__index=function(_,key)
    return function(v) return {name=key,value=v.value} end
  end})
end
local ns="platehouse25043.fingerbot"
package.loaded["st.driver"]=function(_,h) handlers=h; return {run=function() end} end
package.loaded["st.capabilities"]={switch=cap("switch"),refresh=cap("refresh"),battery=cap("battery")}
package.loaded.log={warn=error}
package.loaded.cosock={spawn=function(fn) fn() end}
package.loaded["cosock.socket"]={
  sleep=function(n) advance(now+n) end,
  tcp=function()
    connections=connections+1
    return {settimeout=function() end,connect=function() return true end,
      send=function(_,packet) return #packet end,close=function() end}
  end,
}
package.loaded["st.utils.generate_uuid_v4"]=function() return ("ab"):rep(16) end
package.loaded["st.json"]={decode=function() return {cid=prefs.childCid,dps=bits} end}
package.loaded["tuya.wire"]={new=function()
  local handshake=true
  return {
    start=function() return "start" end,finish=function() return "finish" end,
    query=function() return "query" end,
    receive=function()
      if handshake then handshake=false; return 4,"challenge" end
      return 16,"status"
    end,
    control=function(_,_,dp,v)
      writes[#writes+1]={dp,v}
      bits[tostring(dp)]=v
      return "control"
    end,
  }
end}

local settingsId = ns.."Switch"
for _,suffix in ipairs({"Settings","Short","Long","Manual","Switch"}) do
  package.loaded["st.capabilities"][ns..suffix]=cap(ns..suffix)
end
require "init"
local lifecycle, commands=handlers.lifecycle_handlers,handlers.capability_handlers
local function switch(ch,action) commands.switch[action](nil,device,{component=ch}) end
local function refresh() commands.refresh.refresh(nil,device) end
local function reboot(t)
  lifecycle.removed(nil,device)
  assert(not next(timers))
  fields.controller=nil
  advance(t)
  lifecycle.init(nil,device)
end
lifecycle.init(nil,device)
switch("main","on")
local first=fields.switchReset1.since
assert(first==1000 and events.main.switch=="on")
switch("channel2","on")
assert(events.channel2.switch=="on" and #writes==2)
advance(1600)
refresh()
switch("main","on")
assert(fields.switchReset1.since==first and #writes==2)
reboot(2100)
advance(2199)
assert(events.main.switch=="on")
local sockets=connections
advance(2200)
assert(events.main.switch=="off" and events.channel2.switch=="on")
assert(bits["1"] and bits["2"] and #writes==2 and connections==sockets)
refresh()
switch("main","off")
assert(events.main.switch=="off" and #writes==2)
reboot(2210)
assert(events.main.switch=="off")
-- Physical ON -> OFF must use the logical ON duration and restore the OFF DP.
switch("main","on")
assert(events.main.switch=="on" and not bits["1"] and #writes==5)
assert(writes[3][1]==117 and writes[3][2]==500)
assert(writes[4][1]==1 and writes[4][2]==false)
assert(writes[5][1]==117 and writes[5][2]==2000)
refresh()
assert(events.main.switch=="on")
advance(2300)
switch("main","off")
assert(events.main.switch=="off" and bits["1"] and not fields.switchReset1.since)
assert(#writes==8 and writes[6][1]==103 and writes[6][2]==2000 and bits["103"]==500)
-- Channel 2 expires while the hub is down, and the original deadline is honored.
reboot(3500)
assert(events.channel2.switch=="off" and events.main.switch=="off" and #writes==8)
switch("channel2","on")
assert(events.channel2.switch=="on" and not bits["2"] and writes[9][1]==118)
local count=#writes
-- The temporary DP was confirmed two seconds before the trigger was sent.
assert(fields.switchReset2.since==3502)
advance(5901)
assert(events.channel2.switch=="on")
advance(5902)
assert(events.channel2.switch=="off" and #writes==count)
switch("channel2","on")
assert(bits["2"] and #writes==count+1 and events.channel2.switch=="on")
commands[settingsId].setAutoResetMinutes(nil,device,{component="channel2",args={value=0}})
advance(10000)
assert(events.channel2.switch=="on" and not fields.switchReset2 and #writes==count+1)
-- A shorter preference is measured from the same start. No DP is sent.
commands[settingsId].setAutoResetMinutes(nil,device,{component="channel2",args={value=20}})
advance(10601)
commands[settingsId].setAutoResetMinutes(nil,device,{component="channel2",args={value=10}})
assert(events.channel2.switch=="off" and #writes==count+1)
commands[settingsId].setAutoResetMinutes(nil,device,{component="channel2",args={value=0}})
assert(events.channel2.switch=="on" and #writes==count+1)
-- An OFF triggered just before expiry may only be confirmed after its deadline.
commands[settingsId].setAutoResetMinutes(nil,device,{component="channel2",args={value=1}})
advance(10660)
switch("channel2","off")
assert(events.channel2.switch=="off" and bits["2"]==false and #writes==count+2)
assert(not fields.switchReset2.since and not fields.switchReset2.offBit)
commands[ns.."Settings"].setMode(nil,device,{component="main",args={value="unused"}})
assert(not fields.switchReset1 and not next(timers))
print("auto reset: passed")
