-- nsfix.lua IN OUT (kt4-patches): put back "kindle.amazon.com" in the Kindle web-app namespace names
-- (http://kindle.amazon.com/apis and http://kindle.amazon.com/ns/...) where a host-blanking tool renamed them to
-- "kindle.xx.invalid". Same length, so the program's layout is unchanged. Prints how many names it put back.
local inp, outp = arg[1], arg[2]
local f = assert(io.open(inp, "rb")); local d = f:read("*a"); f:close()
local n1, n2
d, n1 = d:gsub("kindle%.xx%.invalid/apis", "kindle.amazon.com/apis")
d, n2 = d:gsub("kindle%.xx%.invalid/ns/", "kindle.amazon.com/ns/")
local o = assert(io.open(outp, "wb")); o:write(d); o:close()
print(n1 + n2)
