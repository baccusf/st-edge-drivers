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
local id = "platehouse25043.fingerbotTouch"
package.loaded["st.capabilities"] = {
  [id]=capability(id), switch=capability("switch"), battery=capability("battery"), refresh=capability("refresh"),
}
package.loaded["st.driver"] = function(_, h) handlers=h; return {run=function() end} end
local fields, events = {}, {main={},channel2={}}
local p = {ipAddress="192.168.1.7",localKey=("00"):rep(16),childCid="uuid0123456789ab"}
local device = {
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
local function send(component,action)
  local fn = actions.switch[action] or actions[id].press
  fn(nil,device,{component=component,args={value=action}})
end
lifecycle.added(nil,device);lifecycle.init(nil,device);drain()
assert(events.main.mode=="unused" and events.main.battery==84)
send("main","short");drain();assert(#touches==0)
p.mode1="click";p.mode2="switch";p.shortMs1=300;p.longMs2=2800;p.invert2="off"
lifecycle.infoChanged(nil,device);drain()
assert(configured[1].shortMs==300 and configured[2].longMs==2800 and configured[2].invert==false)
assert(#touches==0 and events.main.mode=="click" and events.channel2.mode=="switch")
send("main","on");send("main","click");send("main","off")
send("channel2","long");send("channel2","long")
assert(#jobs==1)
drain()
assert(#touches==2 and touches[1][1]==1 and touches[1][2]=="click" and touches[2][1]==2 and touches[2][2]=="long")
assert(events.main.switch=="off" and events.channel2.switch=="on")
send("channel2","long");drain()
assert(#touches==2)
now=now+6
send("channel2","off");drain()
assert(#touches==3 and events.channel2.switch=="off")
send("bad","long");send("main","bogus");drain()
assert(#touches==3)
now=now+6
failure=true
send("main","short");send("channel2","on");drain()
assert(#touches==4 and touches[4][2]=="short" and events.main.mode=="unknown")
failure=false
now=now+6
p.shortMs1=550
lifecycle.infoChanged(nil,device);drain()
send("main","short");drain()
assert(#touches==4)
send("channel2","short");send("channel2","long");drain()
assert(#touches==6 and touches[5][2]=="short" and touches[6][2]=="long")
send("channel2","short")
lifecycle.removed(nil,device);drain()
assert(#touches==6)
print("driver: passed")
