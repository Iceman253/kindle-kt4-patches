-- kdelta.lua OLD DELTA OUT - rebuild a patched file from the device's own OLD file and a KTD1 delta
-- (made by build/mkdelta.py). Lua 5.1. The caller checks the md5 of OLD before and of OUT after.
local function u32(s, i)
  local a, b, c, d = s:byte(i, i + 3)
  return a + b * 256 + c * 65536 + d * 16777216
end
local old = assert(io.open(arg[1], "rb")):read("*a")
local d = assert(io.open(arg[2], "rb")):read("*a")
assert(d:sub(1, 4) == "KTD1", "not a KTD1 delta")
assert(u32(d, 5) == #old, "input file has the wrong size")
local out = assert(io.open(arg[3], "wb"))
local p, written = 13, 0
while true do
  local t = d:sub(p, p)
  if t == "C" then
    local o, l = u32(d, p + 1), u32(d, p + 5)
    assert(o + l <= #old, "copy out of range")
    out:write(old:sub(o + 1, o + l)); written = written + l; p = p + 9
  elseif t == "L" then
    local l = u32(d, p + 1)
    out:write(d:sub(p + 5, p + 4 + l)); written = written + l; p = p + 5 + l
  elseif t == "E" then
    break
  else
    error("corrupt delta")
  end
end
assert(written == u32(d, 9), "output has the wrong size")
assert(out:close())
