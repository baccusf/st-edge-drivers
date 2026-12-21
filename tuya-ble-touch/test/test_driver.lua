-- Load the real driver against a minimal SmartThings runtime.
local now, jobs, touches, handlers = 1000, {}, {}
os.time = function() return now end
local function drain()
  while #jobs > 0 do table.remove(jobs,1)() end
end
package.loaded["cosock"] = {spawn=function(fn) jobs[#jobs+1]=fn end}
package.loaded["cosock.socket"] = {sleep=function(n) now=now+n end}
package.loaded["log"] = {warn=error}
local function capability(name)
  return setmetatable({ID=name}, {__index=function(_,k)
    return function(v) return {name=k, value=v.value} end
  end})
end
local ns = "platehouse25043.fingerbot"
local caps = {switch=capability("switch"), battery=capability("battery"), refresh=capability("refresh")}
for _,suffix in ipairs({"Settings","Short","Long","Manual","Switch"}) do
  caps[ns..suffix]=capability(ns..suffix)
end
package.loaded["st.capabilities"]=caps
package.loaded["st.driver"] = function(_, h) handlers=h; return {run=function() end} end
local fields, events = {}, {main={},channel2={}}
local p = {ipAddress="192.168.1.7",localKey=("00"):rep(16),childCid="uuid0123456789ab"}
local active
local function loadProfile(name)
  local file=assert(io.open("profiles/"..name..".yml"))
  local profile=file:read("a")
  file:close()
  local split=assert(profile:find("  - id: channel2",1,true))
  active={main=profile:sub(1,split-1),channel2=profile:sub(split)}
end
loadProfile("tuya-ble-touch")
local device = {
  supports_capability_by_id=function(_,id,component)
    return active[component]:find("{id: "..id..",",1,true) ~= nil
  end,
  try_update_metadata=function(_,meta) fields.updated=meta.profile end,
  preferences=p,
  profile={components={main="main",channel2="channel2"}},
  set_field=function(_,k,v) fields[k]=v end,
  get_field=function(_,k) return fields[k] end,
  emit_component_event=function(_,component,e) events[component][e.name]=e.value end,
}
local failure
local bits={["1"]=true,["2"]=false,["101"]="click",["102"]="switch",["115"]=84}
local configured={}
package.loaded.transport = {
  status=function() return bits end,
  perform=function(cfg,channel,pref,action,allowed,before)
    assert(#cfg.local_key==16 and allowed())
    if action=="configure" then
      configured[channel]=pref
      return bits,"configured"
    end
    before()
    touches[#touches+1]={channel,action}
    if failure then error("no response") end
    local key=tostring(channel)
    bits[key]=not bits[key]
    return bits,"done"
  end,
}
require "init"
local lifecycle,actions=handlers.lifecycle_handlers,handlers.capability_handlers
local function edit(component,cap,cmd,value)
  actions[ns..cap][cmd](nil,device,{component=component,args={value=value}})
end
local function mode(ch,v) edit(ch,"Settings","setMode",v) end
local function press(ch,k) edit(ch,k,"press",k:lower()) end
local function power(ch,k) actions.switch[k](nil,device,{component=ch}) end
device.preferences={}
lifecycle.init(nil,device);drain()
assert(events.main.notice=="IP, 키와 CID를 설정하세요")
actions.refresh.refresh(nil,device);drain()
assert(events.main.notice=="IP, 키와 CID를 설정하세요" and #touches==0)
device.preferences=p
lifecycle.infoChanged(nil,device);drain()
assert(events.main.mode=="unused" and events.main.battery==84)
press("main","Short");drain();assert(#touches==0)
mode("main","click");mode("channel2","switch");drain()
assert(fields.updated=="touch-click-switch" and configured[2].mode=="switch")
assert(events.main.shortSeconds==nil)
loadProfile(fields.updated)
lifecycle.infoChanged(nil,device);drain()
assert(fields.requestedProfile==nil)
assert(events.main.shortSeconds==0.5 and events.main.longSeconds==2)
edit("main","Short","setShortSeconds",0.3)
edit("main","Long","setLongSeconds",2.1)
edit("channel2","Switch","setOnSeconds",0.7)
edit("channel2","Switch","setOffSeconds",1.5)
edit("channel2","Switch","setInvert","off")
edit("main","Manual","setTouchControl","off")
drain()
assert(configured[1].shortMs==300 and configured[1].longMs==2100 and configured[1].touchControl==false)
assert(configured[2].onMs==700 and configured[2].offMs==1500 and configured[2].invert==false)
assert(#touches==0)
power("main","on");power("main","off");press("channel2","Long")
press("bad","Short");drain();assert(#touches==0)
press("main","Short");press("main","Short");power("channel2","on")
assert(#jobs==1)
drain()
assert(#touches==2 and touches[1][2]=="short" and touches[2][2]=="on")
assert(events.channel2.switch=="on")
press("main","Short");drain();assert(#touches==2)
now=now+6
mode("main","long");drain()
assert(fields.updated=="touch-long-switch")
press("main","Short")
edit("main","Short","setShortSeconds",0.9)
edit("main","Long","setLongSeconds",2.15)
drain()
assert(#touches==2 and fields.fingerbotChannel1.shortMs==300 and events.main.longSeconds==2.1)
press("main","Long");drain();assert(#touches==3 and touches[3][2]=="long")
mode("main","short");drain()
assert(fields.updated=="touch-short-switch")
press("main","Long");drain();assert(#touches==3)
now=now+6
failure=true
press("main","Short");power("channel2","off");drain()
assert(#touches==4 and events.main.notice:find("미확인"))
failure=false
lifecycle.removed(nil,device)
fields.controller=nil
lifecycle.init(nil,device);drain()
assert(events.main.mode=="short" and events.main.shortSeconds==0.3 and events.channel2.offSeconds==1.5)
mode("channel2","unused");drain()
assert(fields.updated=="touch-short-unused")
power("channel2","on");drain();assert(#touches==4)
local values=require "channel_settings"
for n=1,100 do assert(values.milliseconds(n/10)==n*100) end
for _,bad in ipairs({0,0.05,0.15,10.1,"1",true}) do assert(not values.milliseconds(bad)) end
now=now+6
press("main","Short");lifecycle.removed(nil,device);drain();assert(#touches==4)
-- Every profile name selected by Lua must match the generated file and the
-- actual component set. A matching profile must not cause an update loop.
for _,a in ipairs({"unused","short","long","click","switch"}) do
  for _,b in ipairs({"unused","short","long","click","switch"}) do
    values.set(device,1,"mode",a)
    values.set(device,2,"mode",b)
    local expected=values.profile(device)
    loadProfile(expected)
    fields.updated=nil
    fields.controller=nil
    lifecycle.init(nil,device)
    assert(not fields.updated)
    actions.refresh.refresh(nil,device)
    assert(not fields.updated)
  end
end
print("driver: passed")
