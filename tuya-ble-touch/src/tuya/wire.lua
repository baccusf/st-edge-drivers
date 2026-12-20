-- Tuya 3.4 only. Reuse the fan driver's vendored lockbox primitives.
local aes = require "lockbox.cipher.aes128"
local sha = require "lockbox.digest.sha2_256"
local hmac = require "lockbox.mac.hmac"
local array = require "lockbox.util.array"
local stream = require "lockbox.util.stream"
local bit = require "lockbox.util.bit"
local M = {}
local VERSION = "3.4" .. string.rep("\0", 12)
local SUFFIX = string.pack(">I4", 0xaa55)

local function mac(key, bytes)
  return hmac().setDigest(sha).setKey(array.fromString(key)).init()
    .update(stream.fromString(bytes)).finish().asString()
end

local function check(a, b)
  assert(#a == #b, "authentication")
  local diff = 0
  for i = 1, #a do diff = bit.bor(diff, bit.bxor(a:byte(i), b:byte(i))) end
  assert(diff == 0, "authentication")
end

local function blocks(fn, key, bytes)
  assert(#bytes % 16 == 0, "block size")
  local k, result = array.fromString(key), {}
  for i = 1, #bytes, 16 do
    local block = array.fromString(bytes:sub(i, i + 15))
    result[#result + 1] = array.toString(fn(k, block))
  end
  return table.concat(result)
end

function M.new(key, nonce)
  assert(#key == 16 and #nonce == 16)
  return setmetatable({key = key, nonce = nonce, seq = 0}, {__index = M})
end

local function pack(self, cmd, plain)
  self.seq = self.seq + 1
  local n = 16 - #plain % 16
  local payload = blocks(aes.encrypt, self.key, plain .. string.rep(string.char(n), n))
  local body = string.pack(">I4I4I4I4", 0x55aa, self.seq, cmd, #payload + 36) .. payload
  return body .. mac(self.key, body) .. SUFFIX
end

-- Exact-length reads allow several frames on a socket without consuming the next one.
function M:receive(sock)
  local header = assert(sock:receive(16))
  local prefix, seq, cmd, size = string.unpack(">I4I4I4I4", header)
  assert(prefix == 0x55aa and size >= 40 and size <= 8192, "frame")
  local tail = assert(sock:receive(size))
  assert(tail:sub(-4) == SUFFIX, "suffix")
  check(mac(self.key, header .. tail:sub(1,-37)), tail:sub(-36,-5))
  assert(string.unpack(">I4", tail) == 0, "gateway error")
  local plain = blocks(aes.decrypt, self.key, tail:sub(5,-37))
  if #plain > 0 then
    local n = plain:byte(-1)
    assert(n >= 1 and n <= 16 and plain:sub(-n) == string.rep(string.char(n), n), "padding")
    plain = plain:sub(1, -n-1)
    if plain:sub(1,15) == VERSION then plain = plain:sub(16) end
  end
  return cmd, plain, seq
end

function M:start()
  return pack(self, 3, self.nonce)
end

function M:finish(reply)
  assert(#reply == 48, "handshake length")
  local remote = reply:sub(1,16)
  check(mac(self.key, self.nonce), reply:sub(17))
  local frame = pack(self, 5, mac(self.key, remote))
  local mixed = {}
  for i = 1,16 do mixed[i] = bit.bxor(remote:byte(i), self.nonce:byte(i)) end
  self.key = blocks(aes.encrypt, self.key, array.toString(mixed))
  self.nonce = nil
  return frame
end

function M:query(cid)
  assert(not self.nonce and cid:match("^[%w_-]+$"))
  return pack(self, 16, '{"cid":"' .. cid .. '"}')
end

function M:control(cid, dp, value, timestamp)
  assert(not self.nonce and cid:match("^[%w_-]+$"))
  local boolean = dp == 1 or dp == 2 or dp == 105 or dp == 106 or dp == 107 or dp == 108
  local mode = dp == 101 or dp == 102
  local duration = dp == 103 or dp == 104 or dp == 117 or dp == 118
  assert((boolean and type(value) == "boolean") or
    (mode and (value == "click" or value == "switch")) or
    (duration and type(value) == "number" and
      value >= 100 and value <= 10000 and value % 100 == 0), "invalid DP")
  local encoded = mode and ('"' .. value .. '"') or tostring(value)
  local json = string.format(
    '{"protocol":5,"t":%d,"data":{"cid":"%s","ctype":0,"dps":{"%d":%s}},"cid":"%s"}',
    timestamp or os.time(), cid, dp, encoded, cid)
  return pack(self, 13, VERSION .. json)
end

return M
