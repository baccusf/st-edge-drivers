local wire = require "tuya.wire"
local vectors = require "golden"
for k, hex in pairs(vectors) do
  vectors[k] = hex:gsub("..", function(v) return string.char(tonumber(v,16)) end)
end
local function input(s)
  return { receive = function(_,n)
    local part = s:sub(1,n)
    s = s:sub(n+1)
    return part
  end }
end
local w = wire.new("0123456789abcdef", "abcdefghijklmnop")
assert(w:start() == vectors.start)
local cmd, reply = w:receive(input(vectors.reply))
assert(cmd==4)
assert(not pcall(w.finish,w,reply:sub(1,47).."X"))
assert(w:finish(reply)==vectors.finish)
assert(w:query("node")==vectors.query)
assert(w:control("node",103,500,1700000000)==vectors.duration)
assert(w:control("node",2,false,1700000000)==vectors.trigger)
assert(w:control("node",102,"switch",1700000000)==vectors.switchMode)
assert(w:control("node",118,2000,1700000000)==vectors.offDuration)
assert(not pcall(w.control,w,"node",101,"program"))
assert(not pcall(w.control,w,"node",117,2001))
local _, plain = w:receive(input(vectors.status))
assert(plain=='{"cid":"node","dps":{"1":true}}')
assert(not pcall(w.receive,w,input(vectors.status:sub(1,20).."X"..vectors.status:sub(22))))
assert(not pcall(w.control,w,"node",103,550))
assert(not pcall(w.control,w,"node",34,true))
print("wire: passed")
