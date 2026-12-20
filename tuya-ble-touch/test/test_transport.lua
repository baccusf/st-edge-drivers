-- Exercise the actual transport loop with CID-tagged fake gateway responses.
local observations, writes, sleeps, failed, current
package.loaded["st.utils.generate_uuid_v4"] = function() return ("ab"):rep(16) end
package.loaded["st.json"] = {decode=function() return current end}
package.loaded["cosock.socket"] = {
  sleep=function(n) table.insert(sleeps,n) end,
  tcp=function()
    local sock = {settimeout=function() end,connect=function() return true end,close=function() end}
    function sock:send(s)
      if s == "write" and failed then return nil end
      return #s
    end
    return sock
  end,
}
package.loaded["tuya.wire"] = {new=function()
  local session = {}
  function session:start() return "start" end
  function session:finish() return "finish" end
  function session:query() return "query" end
  function session:receive()
    if not self.open then self.open=true; return 4,"nonce" end
    current = assert(table.remove(observations,1))
    return 16,"response"
  end
  function session:control(_, dp, value)
    writes[#writes+1] = {dp,value}
    return "write"
  end
  return session
end}
local transport = require "transport"
local pref={mode="click",onMs=500,offMs=2000,shortMs=300,longMs=2400}
local function sample(ms, bit, mode, off, ch)
  ch=ch or 1
  local dps={}
  for offset,v in pairs({[0]=bit,[100]=mode or "click",[102]=ms,[104]=true,
      [106]=false,[116]=off or 2000,[118]=0}) do
    dps[tostring(ch+offset)] = v
  end
  return {cid="node",dps=dps}
end
local function run(frames, action, ch, fail, guard)
  observations,writes,sleeps,failed=frames,{},{},fail
  local _,result=transport.perform({cid="node"},ch or 1,pref,action or "click",
    guard or function() return true end,function() end)
  return result
end
local function wrote(i,dp,value)
  assert(writes[i][1]==dp and writes[i][2]==value)
end
assert(run({{cid="other",dps={["1"]=false}},sample(2000,false),sample(2000,false),
  sample(500,false),sample(500,false),sample(500,true)})=="done")
assert(#writes==2 and #sleeps==4)
wrote(1,103,500);wrote(2,1,true)
assert(run({sample(600,true),sample(600,true),sample(600,true),sample(600,true)})=="settings")
assert(#writes==1)
assert(run({sample(500,true),sample(500,false)},"click",1,true)=="uncertain")
assert(#writes==1 and #sleeps==0)
assert(run({sample(500,true),sample(500,true),sample(500,true),sample(500,true)})=="uncertain")
assert(#writes==1)
local locked, after = sample(500,false), sample(500,true)
locked.dps["105"], after.dps["105"] = false, false
assert(run({locked,after},"click")=="done" and #writes==1)
wrote(1,1,true)
for k,v in pairs({["119"]=2,["1"]=1}) do
  local f=sample(500,false)
  f.dps[k]=v
  assert(run({f})~="done" and #writes==0)
end
assert(run({sample(500,false)},"click",1,false,function() return false end)=="changed")
assert(#writes==0)
local other=sample(500,true)
other.data={cid="wrong"}
assert(run({other})=="connection" and #writes==0)
-- Click mode uses the same duration for both bit transitions.
assert(run({sample(500,true),sample(2400,true),sample(2400,false),sample(500,false)},"long")=="done")
assert(#writes==3)
wrote(1,103,2400);wrote(2,1,false);wrote(3,103,500)
assert(run({sample(500,true),sample(300,false)},"short")=="changed" and #writes==1)
pref.mode="switch"
local function sw(bit,on,off) return sample(on or 500,bit,"switch",off,2) end
assert(run({sw(true)},"on",2)=="unchanged" and #writes==0)
assert(run({sw(false),sw(true)},"on",2)=="done" and #writes==1)
wrote(1,2,true)
assert(run({sw(true,nil,500),sw(true),sw(false)},"off",2)=="done" and #writes==2)
wrote(1,118,2000);wrote(2,2,false)
assert(run({sw(true),sw(true,500,300),sw(false,500,300),sw(false)},"short",2)=="done")
assert(#writes==3)
wrote(1,118,300);wrote(2,2,false);wrote(3,118,2000)
assert(run({sw(false),sw(false,2400),sw(true,2400),sw(true)},"long",2)=="done")
wrote(1,104,2400);wrote(2,2,true);wrote(3,104,500)
assert(run({sw(true),sw(true,500,300),sw(false,500,300)},"short",2)=="restore")
assert(#writes==3)
assert(run({sample(500,false,"click",500,2),sw(false,500,500),sw(false)},"configure",2)=="configured")
wrote(1,102,"switch");wrote(2,118,2000);assert(#writes==2)
pref.touchControl=false
pref.invert=true
local f,g=sw(false),sw(false)
f.dps["106"]=false
g.dps["106"]=false
g.dps["108"]=true
assert(run({sw(false),f,g},"configure",2)=="configured")
wrote(1,106,false);wrote(2,108,true);assert(#writes==2)
local h=sw(true)
h.dps["106"],h.dps["108"]=false,true
assert(run({h,g},"off",2)=="done" and #writes==1)
wrote(1,2,false)
-- A remote action must not re-enable manual input even if a preference differs.
pref.touchControl=true
assert(run({g,h},"on",2)=="done" and #writes==1)
wrote(1,2,true)
print("transport: passed")
