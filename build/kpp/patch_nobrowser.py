#!/usr/bin/env python3
"""patch_nobrowser.py IN.hbc OUT.hbc - remove the web browser from the home app (KPPMainApp).

1. Drop "Web Browser" from the ⋮ (More) menu.

The More menu comes from native code (KPPMoreScreenDataProvider.getMenuJson) and is filtered in JS by
refreshOptions' callback (fw 5.18.1.1.1: fid 8812):
    item => typeof item === "object" && !Array.isArray(item) && typeof item.id !== "undefined"
Same-size byte patch of its last test into `item.id !== "webBrowser"`:
    TypeOf r2, r1                   ->  Mov r2, r1
    LoadConstString r1, "undefined" ->  LoadConstString r1, "webBrowser"
(every native menu item has an id, so the undefined check is not needed). Located by content, not offset.

2. navigateToKPPBrowser (the home app's browser screen, fid 4509) returns at once: its first two
   instructions `LoadThisNS r3; LoadConstUndefined r0` become `LoadConstUndefined r0; Ret r0` (same size).
"""
import logging
import sys

logging.disable(logging.INFO)
from hbctool import hbc  # noqa: E402
from hbctool.hbc.hbc84 import assemble  # noqa: E402

src, dst = sys.argv[1], sys.argv[2]
h = hbc.load(open(src, "rb"))
obj = h.getObj()
strings = {}
for sid in range(len(obj["stringTableEntries"])):
    s = h.getString(sid)[0]
    strings.setdefault(s, sid)
web = strings["webBrowser"]
undef = strings["undefined"]
assert web < 0x10000


def find_filter():
    hits = []
    for fid, hdr in enumerate(obj["functionHeaders"]):
        if hdr.get("paramCount") != 2 or hdr.get("bytecodeSizeInBytes", 999) > 64:
            continue
        try:
            ins = h.getDisassembledFunction(fid).instructions
        except Exception:
            continue
        names = [i.instruction for i in ins]
        if names[-4:] == ["GetByIdShort", "TypeOf", "LoadConstString", "StrictNeq"] + [] or \
           names[-5:] == ["GetByIdShort", "TypeOf", "LoadConstString", "StrictNeq", "Ret"]:
            g = ins[-5]
            if h.getString(g.arguments[3].arg_value)[0] == "id" and ins[-3].arguments[1].arg_value == undef \
               and any(i.instruction == "LoadConstString" and h.getString(i.arguments[1].arg_value)[0] == "object"
                       for i in ins):
                hits.append((fid, ins))
    return hits


hits = find_filter()
assert len(hits) == 1, f"expected one filter function, found {[f for f, _ in hits]}"
fid, ins = hits[0]
typeof, ldstr = ins[-4], ins[-3]
old = assemble([typeof, ldstr])
mov = typeof._replace(instruction="Mov")
new_ld = ldstr._replace(arguments=[ldstr.arguments[0], ldstr.arguments[1]._replace(arg_value=web)])
new = assemble([mov, new_ld])
assert len(new) == len(old), (old, new)

data = bytearray(open(src, "rb").read())
body_off = obj["functionHeaders"][fid]["offset"]
body = bytes(assemble(list(ins)))
at = data.find(body, body_off)
assert at == body_off, "function body not at its header offset"
pos = body_off + len(assemble(list(ins[:-4])))
assert data[pos:pos + len(old)] == bytes(old)
data[pos:pos + len(new)] = bytes(new)
print(f"fid {fid}: More-menu filter now drops id 'webBrowser' (string {web}); {len(new)} bytes at 0x{pos:x}")

nav = [f for f, hdr in enumerate(obj["functionHeaders"]) if h.getString(hdr["functionName"])[0] == "navigateToKPPBrowser"]
assert len(nav) == 1, nav
nins = h.getDisassembledFunction(nav[0]).instructions
assert [i.instruction for i in nins[:2]] == ["LoadThisNS", "LoadConstUndefined"], nins[:2]
assert nins[1].arguments[0].arg_value == 0
old = bytes(assemble(nins[:2]))
ret = nins[1]._replace(instruction="Ret")
new = bytes(assemble([nins[1], ret]))
assert len(old) == len(new)
off = obj["functionHeaders"][nav[0]]["offset"]
assert bytes(data[off:off + len(old)]) == old
data[off:off + len(new)] = new
print(f"fid {nav[0]}: navigateToKPPBrowser now returns immediately")
open(dst, "wb").write(data)
