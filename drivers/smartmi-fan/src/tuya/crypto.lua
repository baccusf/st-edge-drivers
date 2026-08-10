-- Tuya crypto primitives (AES-128-ECB + MD5), wrapping vendored lua-lockbox.
-- Pure Lua; runs in the SmartThings Edge sandbox (no native crypto).
local Lockbox = require "lockbox"
Lockbox.ALLOW_INSECURE = true  -- lockbox is pure-Lua; fine for Tuya LAN keys

local AES128 = require "lockbox.cipher.aes128"
local ECB = require "lockbox.cipher.mode.ecb"
local ZeroPad = require "lockbox.padding.zero"
local MD5 = require "lockbox.digest.md5"
local Array = require "lockbox.util.array"
local Stream = require "lockbox.util.stream"

local M = {}

-- Standard PKCS7 pad to the 16-byte block. Critically, a block-aligned input
-- gets a full extra 0x10 block appended (lockbox's own PKCS7 omits this, which
-- would corrupt any 16-byte-multiple payload — see test_protocol speed_2).
local function pkcs7_pad(s)
  local n = 16 - (#s % 16)
  return s .. string.rep(string.char(n), n)
end

-- AES-128-ECB encrypt with PKCS7 padding. key: 16-byte string. returns raw bytes.
-- We pad manually (correct PKCS7) then use ZeroPad, which is a no-op on the
-- already-block-aligned input.
function M.encrypt(key, plaintext)
  local cipher = ECB.Cipher()
    .setKey(Array.fromString(key))
    .setBlockCipher(AES128)
    .setPadding(ZeroPad)
  local bytes = cipher.init()
    .update(Stream.fromString(pkcs7_pad(plaintext)))
    .finish()
    .asBytes()
  return Array.toString(bytes)
end

-- Strip PKCS7 padding. Tolerant: returns input unchanged if the trailing
-- byte is not a valid pad length (so a non-padded payload is left intact).
local function pkcs7_unpad(s)
  if #s == 0 then return s end
  local pad = s:byte(#s)
  if pad >= 1 and pad <= 16 and pad <= #s then
    for i = #s - pad + 1, #s do
      if s:byte(i) ~= pad then return s end  -- not real PKCS7 padding
    end
    return s:sub(1, #s - pad)
  end
  return s
end

-- AES-128-ECB decrypt with manual PKCS7 unpadding. returns raw bytes.
-- lockbox's Decipher does not remove padding, so we strip it ourselves.
-- ZeroPad here is a pass-through (Tuya JSON never ends in NUL, and PKCS7's
-- trailing byte is 0x01..0x10, so nothing is wrongly stripped).
function M.decrypt(key, ciphertext)
  local decipher = ECB.Decipher()
    .setKey(Array.fromString(key))
    .setBlockCipher(AES128)
    .setPadding(ZeroPad)
  local bytes = decipher.init()
    .update(Stream.fromString(ciphertext))
    .finish()
    .asBytes()
  return pkcs7_unpad(Array.toString(bytes))
end

-- Single 16-byte block, no padding (used for known-answer tests).
function M.encrypt_block(key, block)
  local cipher = ECB.Cipher()
    .setKey(Array.fromString(key))
    .setBlockCipher(AES128)
    .setPadding(ZeroPad)
  local bytes = cipher.init()
    .update(Stream.fromString(block))
    .finish()
    .asBytes()
  return Array.toString(bytes)
end

-- MD5 digest, returns 16 raw bytes.
function M.md5(data)
  local bytes = MD5().init().update(Stream.fromString(data)).finish().asBytes()
  return Array.toString(bytes)
end

return M
