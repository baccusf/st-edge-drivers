-- Tests for tuya.framing: buffered, resyncing frame-boundary extraction from
-- a byte stream (no decryption). Needed for the persistent-connection reader,
-- which must cope with partial reads, multiple frames per read, and garbage.
local framing = require "tuya.framing"
local crc32 = require "tuya.crc32"
local bit32 = _G.bit32 or require("bit32")

local n = 0
local function check(name, cond)
  n = n + 1
  if not cond then error("FAIL: " .. name, 2) end
end

local function u32(v)
  return string.char(
    bit32.band(bit32.rshift(v, 24), 0xFF),
    bit32.band(bit32.rshift(v, 16), 0xFF),
    bit32.band(bit32.rshift(v, 8), 0xFF),
    bit32.band(v, 0xFF))
end

local PREFIX = string.char(0x00, 0x00, 0x55, 0xAA)
local SUFFIX = string.char(0x00, 0x00, 0xAA, 0x55)

-- Build one valid, well-formed frame. payload is arbitrary opaque bytes here
-- (framing never decrypts, so any byte string is a valid stand-in ciphertext).
local function make_frame(seqno, cmd, payload)
  local length = #payload + 8
  local head = PREFIX .. u32(seqno) .. u32(cmd) .. u32(length)
  local crc = crc32.hash(head .. payload)
  return head .. payload .. u32(crc) .. SUFFIX
end

-- 1. A single complete frame parses in one feed call, leaving no leftover.
local f1 = make_frame(1, 7, "hello-payload-01")
local frames, rest = framing.feed(f1)
check("single frame: count", #frames == 1)
check("single frame: seqno", frames[1].seqno == 1)
check("single frame: cmd", frames[1].cmd == 7)
check("single frame: payload", frames[1].payload == "hello-payload-01")
check("single frame: no leftover", rest == "")

-- 2. A frame split across two feeds: first feed sees nothing, second
--    (leftover .. rest of bytes) sees the complete frame.
local f2 = make_frame(2, 8, "split-payload-abcdef")
local part1 = f2:sub(1, 10)
local part2 = f2:sub(11)
local frames_a, rest_a = framing.feed(part1)
check("split frame: no frame yet", #frames_a == 0)
check("split frame: leftover is part1", rest_a == part1)
local frames_b, rest_b = framing.feed(rest_a .. part2)
check("split frame: frame completes", #frames_b == 1)
check("split frame: seqno", frames_b[1].seqno == 2)
check("split frame: no leftover after completion", rest_b == "")

-- 3. Two frames delivered in a single feed call both get extracted, in order.
local fa = make_frame(10, 7, "first")
local fb = make_frame(11, 8, "second-frame-body")
local frames_c, rest_c = framing.feed(fa .. fb)
check("two frames: count", #frames_c == 2)
check("two frames: first seqno", frames_c[1].seqno == 10)
check("two frames: second seqno", frames_c[2].seqno == 11)
check("two frames: second payload", frames_c[2].payload == "second-frame-body")
check("two frames: no leftover", rest_c == "")

-- 4. Garbage bytes preceding a valid frame are skipped (resync via prefix scan).
local garbage = "not-a-tuya-frame-xyz"
local fc = make_frame(20, 7, "after-garbage")
local frames_d, rest_d = framing.feed(garbage .. fc)
check("garbage prefix: frame still found", #frames_d == 1)
check("garbage prefix: seqno", frames_d[1].seqno == 20)
check("garbage prefix: no leftover", rest_d == "")

-- 5. A frame with a corrupted CRC is skipped (not returned, not fatal), and a
--    subsequent valid frame is still parsed.
local bad = make_frame(30, 7, "corrupt-me")
-- Flip a byte inside the payload region (after the 16-byte header) to break the CRC.
bad = bad:sub(1, 16) .. "X" .. bad:sub(18)
local good = make_frame(31, 7, "still-fine")
local frames_e, rest_e = framing.feed(bad .. good)
check("corrupt crc: skipped, only good frame returned", #frames_e == 1)
check("corrupt crc: good seqno", frames_e[1].seqno == 31)
check("corrupt crc: no leftover", rest_e == "")

-- 6. An incomplete frame trailing a complete one is preserved verbatim in the
--    leftover (nothing is lost, nothing is misparsed as a second frame).
local complete = make_frame(40, 7, "whole")
local partial_next = make_frame(41, 7, "next-frame-body"):sub(1, 12)
local frames_f, rest_f = framing.feed(complete .. partial_next)
check("trailing partial: only complete frame returned", #frames_f == 1)
check("trailing partial: seqno", frames_f[1].seqno == 40)
check("trailing partial: leftover preserved exactly", rest_f == partial_next)

-- 7. framing.pack builds a frame that framing.feed parses back byte-for-byte
--    (round-trip), and matches the hand-built encoding above exactly.
local packed = framing.pack(50, 7, "packed-body")
check("pack: matches hand-built encoding", packed == make_frame(50, 7, "packed-body"))
local frames_g, rest_g = framing.feed(packed)
check("pack: round-trips through feed", #frames_g == 1)
check("pack: seqno", frames_g[1].seqno == 50)
check("pack: cmd", frames_g[1].cmd == 7)
check("pack: payload", frames_g[1].payload == "packed-body")
check("pack: no leftover", rest_g == "")

print(string.format("test_framing: %d checks passed", n))
