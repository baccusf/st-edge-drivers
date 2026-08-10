-- TEST-ONLY bit32 shim for local Lua 5.4+/5.5 (native operators). The
-- SmartThings Edge runtime (Lua 5.3) provides a real bit32; this is never
-- shipped in the driver. Placed on LUA_PATH only by test/run.sh.
local M = {}
local MASK = 0xFFFFFFFF
local function norm(x) return x & MASK end

function M.band(...)
  local r = MASK
  for _, v in ipairs({...}) do r = r & (v & MASK) end
  return norm(r)
end
function M.bor(...)
  local r = 0
  for _, v in ipairs({...}) do r = r | (v & MASK) end
  return norm(r)
end
function M.bxor(...)
  local r = 0
  for _, v in ipairs({...}) do r = r ~ (v & MASK) end
  return norm(r)
end
function M.bnot(x) return norm(~(x & MASK)) end
function M.lshift(x, n)
  if n <= -32 or n >= 32 then return 0 end
  x = x & MASK
  if n >= 0 then return norm(x << n) else return norm(x >> -n) end
end
function M.rshift(x, n)
  if n <= -32 or n >= 32 then return 0 end
  x = x & MASK
  if n >= 0 then return norm(x >> n) else return norm(x << -n) end
end
function M.arshift(x, n)
  x = x & MASK
  if n >= 32 then return (x & 0x80000000) ~= 0 and MASK or 0 end
  if n <= -32 then return 0 end
  if n >= 0 then
    local r = x >> n
    if (x & 0x80000000) ~= 0 then r = r | norm(~(MASK >> n)) end
    return norm(r)
  else
    return norm(x << -n)
  end
end
function M.lrotate(x, n)
  n = n % 32; x = x & MASK
  return norm((x << n) | (x >> (32 - n)))
end
function M.rrotate(x, n)
  n = n % 32; x = x & MASK
  return norm((x >> n) | (x << (32 - n)))
end
function M.extract(n, field, width)
  width = width or 1
  return (norm((n & MASK) >> field)) & ((1 << width) - 1)
end
function M.replace(n, v, field, width)
  width = width or 1
  local mask = ((1 << width) - 1) << field
  return norm(((n & MASK) & ~mask) | ((v << field) & mask))
end

return M
