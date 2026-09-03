-- Buffered, resyncing Tuya 0x55AA frame-boundary extraction.
--
-- Structural only: splits a growing byte stream into raw {seqno, cmd, payload}
-- frames (ciphertext still undecrypted). Needed for a persistent connection's
-- reader loop, which — unlike a one-shot exact-length read — must cope with
-- partial TCP reads, multiple frames arriving in one read, and the occasional
-- corrupt/spurious byte sequence without ever wedging the stream.
local crc32 = require "tuya.crc32"
local bit32 = _G.bit32 or require("bit32")

local M = {}

local PREFIX = string.char(0x00, 0x00, 0x55, 0xAA)
local SUFFIX_U32 = 0x0000AA55
local MIN_LENGTH = 12
local MAX_LENGTH = 4096

local function read_u32(s, i)
  local a, b, c, d = s:byte(i, i + 3)
  return bit32.bor(bit32.lshift(a, 24), bit32.lshift(b, 16), bit32.lshift(c, 8), d)
end

local function write_u32(v)
  return string.char(
    bit32.band(bit32.rshift(v, 24), 0xFF),
    bit32.band(bit32.rshift(v, 16), 0xFF),
    bit32.band(bit32.rshift(v, 8), 0xFF),
    bit32.band(v, 0xFF))
end

-- Build one complete frame around an already-encrypted payload. Layout
-- mirrors try_parse below exactly (kept in the same module so the two can't
-- drift apart): PREFIX seqno(u32) cmd(u32) length(u32) payload crc32(u32) SUFFIX.
function M.pack(seqno, cmd, payload)
  local head = PREFIX .. write_u32(seqno) .. write_u32(cmd) .. write_u32(#payload + 8)
  local body = head .. payload
  return body .. write_u32(crc32.hash(body)) .. string.char(0x00, 0x00, 0xAA, 0x55)
end

-- Try to parse one frame at the start of buf.
-- Returns (msg, consumed) on success — msg = {seqno, cmd, payload}.
-- Returns (nil, 0) if buf doesn't yet hold a complete frame (wait for more data).
-- Returns (nil, skip) with skip > 0 if the head of buf cannot be part of a
-- valid frame (no prefix, or a corrupt one) — caller should drop `skip` bytes
-- and retry, resyncing past the bad data instead of stalling forever.
local function try_parse(buf)
  local start = buf:find(PREFIX, 1, true)
  if not start then
    -- No prefix anywhere. Keep buffering (a prefix could straddle the next
    -- read) unless the buffer has grown well past any plausible frame size,
    -- in which case there's clearly no frame here and we should stop holding
    -- garbage forever.
    if #buf > MAX_LENGTH then return nil, #buf - 3 end
    return nil, 0
  end
  if start > 1 then return nil, start - 1 end -- skip leading garbage, resync

  if #buf < 16 then return nil, 0 end -- header incomplete, wait for more
  local seqno = read_u32(buf, 5)
  local cmd = read_u32(buf, 9)
  local length = read_u32(buf, 13)
  if length < MIN_LENGTH or length > MAX_LENGTH then
    return nil, 4 -- bogus length; this wasn't a real frame, skip the prefix and resync
  end

  local frame_end = 16 + length
  if #buf < frame_end then return nil, 0 end -- body incomplete, wait for more

  local payload = buf:sub(17, frame_end - 8)
  local actual_crc = read_u32(buf, frame_end - 7)
  local suffix = read_u32(buf, frame_end - 3)
  if suffix ~= SUFFIX_U32 or actual_crc ~= crc32.hash(buf:sub(1, frame_end - 8)) then
    return nil, 4 -- corrupt frame; skip the prefix and resync rather than giving up
  end

  return { seqno = seqno, cmd = cmd, payload = payload }, frame_end
end

-- Extract every complete frame currently available in buf.
-- Returns (frames, leftover) — frames in arrival order, leftover is the
-- unconsumed tail of buf (an in-progress frame, or nothing).
function M.feed(buf)
  local frames = {}
  while true do
    local msg, n = try_parse(buf)
    if msg then
      frames[#frames + 1] = msg
      buf = buf:sub(n + 1)
    elseif n > 0 then
      buf = buf:sub(n + 1)
    else
      break
    end
  end
  return frames, buf
end

return M
