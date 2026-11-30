-- jarmerge.lua BASE.jar ADD.zip OUT.jar - OUT = BASE with the entries of ADD added; an entry of BASE with the
-- same name is replaced. BASE entries are copied byte for byte (no recompression). Lua 5.1, no zip64.
local function u16(s, i) local a, b = s:byte(i, i + 1); return a + b * 256 end
local function u32(s, i) local a, b, c, d = s:byte(i, i + 3); return a + b * 256 + c * 65536 + d * 16777216 end
local function p16(n) return string.char(n % 256, math.floor(n / 256) % 256) end
local function p32(n)
  return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256)
end

local function entries(path)
  local z = assert(io.open(path, "rb")):read("*a")
  local e
  for i = #z - 21, math.max(1, #z - 65557), -1 do
    if z:sub(i, i + 3) == "PK\5\6" then e = i; break end
  end
  assert(e, path .. ": not a zip file")
  local n, cdoff = u16(z, e + 10), u32(z, e + 16)
  local list, p = {}, cdoff + 1
  for _ = 1, n do
    assert(z:sub(p, p + 3) == "PK\1\2", path .. ": bad central directory")
    local nl, el, cl = u16(z, p + 28), u16(z, p + 30), u16(z, p + 32)
    local rec = z:sub(p, p + 45 + nl + el + cl)
    list[#list + 1] = { name = z:sub(p + 46, p + 45 + nl), rec = rec, off = u32(z, p + 42) }
    p = p + 46 + nl + el + cl
  end
  -- each entry's local data runs up to the next local header (or the central directory)
  local offs = {}
  for _, x in ipairs(list) do offs[#offs + 1] = x.off end
  table.sort(offs)
  local nexto = {}
  for i, o in ipairs(offs) do nexto[o] = offs[i + 1] or cdoff end
  for _, x in ipairs(list) do
    assert(z:sub(x.off + 1, x.off + 4) == "PK\3\4", path .. ": bad local header")
    x.data = z:sub(x.off + 1, nexto[x.off])
  end
  return list
end

local base, add = entries(arg[1]), entries(arg[2])
local replaced = {}
for _, x in ipairs(add) do replaced[x.name] = true end
local out = assert(io.open(arg[3], "wb"))
local cd, pos, count = {}, 0, 0
local function put(x)
  out:write(x.data)
  cd[#cd + 1] = x.rec:sub(1, 42) .. p32(pos) .. x.rec:sub(47)
  pos = pos + #x.data; count = count + 1
end
for _, x in ipairs(base) do if not replaced[x.name] then put(x) end end
for _, x in ipairs(add) do put(x) end
local cdata = table.concat(cd)
out:write(cdata)
out:write("PK\5\6" .. p16(0) .. p16(0) .. p16(count) .. p16(count) .. p32(#cdata) .. p32(pos) .. p16(0))
assert(out:close())
print(count .. " entries")
