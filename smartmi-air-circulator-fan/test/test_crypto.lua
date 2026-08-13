-- Known-answer + round-trip tests for tuya.crypto (run via test/run.sh).
local crypto = require "tuya.crypto"

local function tohex(s)
  return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end
local n = 0
local function check(name, cond)
  n = n + 1
  if not cond then error("FAIL: " .. name, 2) end
end

-- AES-128-ECB single block, all-zero key & plaintext -> known vector.
local zero_key = string.rep("\0", 16)
local zero_blk = string.rep("\0", 16)
check("AES-128-ECB(0,0)",
  tohex(crypto.encrypt_block(zero_key, zero_blk)) == "66e94bd4ef8a2c3b884cfa59ca342b2e")

-- MD5 known vectors.
check("md5(empty)", tohex(crypto.md5("")) == "d41d8cd98f00b204e9800998ecf8427e")
check("md5(abc)",   tohex(crypto.md5("abc")) == "900150983cd24fb0d6963f7d28e17f72")

-- PKCS7 encrypt/decrypt round-trip for varied lengths.
local key = "0123456789abcdef"
for _, msg in ipairs({ "", "a", "hello", '{"dps":{"1":true}}', string.rep("x", 33) }) do
  check("roundtrip len=" .. #msg, crypto.decrypt(key, crypto.encrypt(key, msg)) == msg)
end

print(string.format("test_crypto: %d checks passed", n))
