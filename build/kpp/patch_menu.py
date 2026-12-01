#!/usr/bin/env python3
"""patch_menu.py IN.hbc OUT.hbc MAP [KEY ...] - let the installer hide items of the top-right ⋮ menu (KPPMainApp).

Written by Claude for kt4-patches, firmware 5.18.1.1.1.

The ⋮ menu's items come from native code (the chrome config's `contextMenuList`) and pass through
getContextMenuConfigWithLegacyHandlers:
    items => items.map(item => { item.onClick = () => KPPChromeDataProvider.handleContextMenuAction(item.id); return item; })
This patch:
  1. turns `items.map` into `items.filter`. The callback still sets onClick on every item and filter() keeps the
     same item objects map() returned, so kept items behave exactly as before;
  2. makes the callback return false for the hidden items. One "slot" per menu item, in this order:
        GetByIdShort r1, r0, <new cache>, 'id'
        TypeOf r2, r1 ; LoadConstString r0, 'string' ; JStrictNotEqual KEEP, r2, r0
        per item:  LoadConstString r2, <id or ''> ; JStrictEqual HIDE, r1, r2
        household (last, because a length mismatch goes straight to KEEP): GetByIdShort r2, r1, <new cache>, 'length' ; LoadConstUInt8 r0, <13 or 0> ; JStrictNotEqual KEEP, r2, r0
                   LoadConstUInt8 r0, 0 ; GetByVal r2, r1, r0 ; LoadConstString r0, 'f' ; JStrictEqual HIDE, r2, r0
        KEEP: LoadConstTrue r0 ; Jmp RET
        HIDE: LoadConstFalse r0
        RET:  Ret r0
     A slot that is off compares with '' (no menu id is empty) or a length of 0, so it never matches. The installer
     switches a slot on or off by writing its operand (2 bytes or 1 byte) at the offset given in MAP; nothing else in
     the file changes, so one build per home-screen variant covers every combination.
Household Sharing's id ("familySharing") isn't in the app's string table, and adding a string would move the whole
file. On this firmware it is the only menu id that is 13 characters long and starts with "f", so that is the test.
r0 (the item) is no longer needed after its id is read, and the function makes no calls, so r0-r2 are free.

MAP lines: KEY OFFSET SIZE ON OFF   (decimal; the operand is little-endian)
KEYs given on the command line are switched on in OUT (for testing); the release builds have all slots off.
"""
import logging
import os
import sys

logging.disable(logging.INFO)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hbctool import hbc  # noqa: E402
from hbctool.hbc.hbcbase import InstructionDisassembled, InstructionArgumentDisassembled as Arg  # noqa: E402
from hbcgrow import grow_function, rewrite_function, _size  # noqa: E402

# key -> menu item id (None: the household length test, emitted after the others).
ITEMS = [("menu_lists", "customYourLists"), ("menu_goodreads", "goodreads"), ("menu_kids", "freetime"),
         ("menu_browser", "browser"), ("menu_household", None), ("menu_settings", "settings"),
         ("menu_legal", "legal"), ("menu_collection", "com.amazon.library.actions.create_collection")]
HOUSEHOLD_LEN = len("familySharing")

src, dst, mapf = sys.argv[1:4]
on = set(sys.argv[4:])
assert on <= {k for k, _ in ITEMS}, on - {k for k, _ in ITEMS}
h = hbc.load(open(src, "rb"))
obj = h.getObj()
sid = {}
for s in range(len(obj["stringTableEntries"])):
    sid.setdefault(h.getString(s)[0], s)
for need in ["", "f", "id", "length", "string", "filter"] + [i for _, i in ITEMS if i]:
    assert need in sid, f"string {need!r} missing (blanked by another patch?)"
hdr = lambda f: obj["functionHeaders"][f]
name = lambda f: h.getString(hdr(f)["functionName"])[0]


def ins(op, *args):
    return InstructionDisassembled(instruction=op, arguments=[Arg(t, s, v) for t, s, v in args])


outer = [f for f in range(len(obj["functionHeaders"])) if name(f) == "getContextMenuConfigWithLegacyHandlers"]
assert len(outer) == 1, outer
outer = outer[0]
oi = list(h.getDisassembledFunction(outer).instructions)
assert [i.instruction for i in oi] == ["LoadParam", "GetByIdShort", "CreateEnvironment", "CreateClosure", "Call2", "Ret"], oi
g = oi[1]
assert h.getString(g.arguments[3].arg_value)[0] == "map"
inner = oi[3].arguments[2].arg_value
ii = list(h.getDisassembledFunction(inner).instructions)
assert [i.instruction for i in ii] == ["CreateEnvironment", "LoadParam", "StoreToEnvironment", "CreateClosure", "PutById", "Ret"], ii
assert h.getString(ii[4].arguments[3].arg_value)[0] == "onClick" and ii[1].arguments[0].arg_value == 0 \
    and ii[5].arguments[0].arg_value == 0 and hdr(inner)["frameSize"] >= 3

# 1) map -> filter
rewrite_function(h, outer, {1: [ins("GetById", ("Reg8", False, g.arguments[0].arg_value), ("Reg8", False, g.arguments[1].arg_value),
                                    ("UInt8", False, g.arguments[2].arg_value), ("UInt16", True, sid["filter"]))]})

# 2) the filter callback
rc1 = hdr(inner)["highestReadCacheIndex"] + 1
rc2 = rc1 + 1
assert rc2 < 256 and sid["id"] < 256 and sid["length"] < 256
hdr(inner)["highestReadCacheIndex"] = rc2
KEEP, HIDE = ("lbl", "keep"), ("lbl", "hide")
new, slots = [], []   # slots: (key, index in new, on value, off value, size)
new.append(ins("GetByIdShort", ("Reg8", False, 1), ("Reg8", False, 0), ("UInt8", False, rc1), ("UInt8", True, sid["id"])))
new.append(ins("TypeOf", ("Reg8", False, 2), ("Reg8", False, 1)))
new.append(ins("LoadConstString", ("Reg8", False, 0), ("UInt16", True, sid["string"])))
new.append(ins("JStrictNotEqual", ("Addr8", False, KEEP), ("Reg8", False, 2), ("Reg8", False, 0)))
for key, mid in sorted(ITEMS, key=lambda x: x[1] is None):   # household test last: it ends in KEEP
    if mid is None:
        new.append(ins("GetByIdShort", ("Reg8", False, 2), ("Reg8", False, 1), ("UInt8", False, rc2), ("UInt8", True, sid["length"])))
        slots.append((key, len(new), HOUSEHOLD_LEN, 0, 1))
        new.append(ins("LoadConstUInt8", ("Reg8", False, 0), ("UInt8", False, HOUSEHOLD_LEN if key in on else 0)))
        new.append(ins("JStrictNotEqual", ("Addr8", False, KEEP), ("Reg8", False, 2), ("Reg8", False, 0)))
        new.append(ins("LoadConstUInt8", ("Reg8", False, 0), ("UInt8", False, 0)))
        new.append(ins("GetByVal", ("Reg8", False, 2), ("Reg8", False, 1), ("Reg8", False, 0)))
        new.append(ins("LoadConstString", ("Reg8", False, 0), ("UInt16", True, sid["f"])))
        new.append(ins("JStrictEqual", ("Addr8", False, HIDE), ("Reg8", False, 2), ("Reg8", False, 0)))
    else:
        slots.append((key, len(new), sid[mid], sid[""], 2))
        new.append(ins("LoadConstString", ("Reg8", False, 2), ("UInt16", True, sid[mid] if key in on else sid[""])))
        new.append(ins("JStrictEqual", ("Addr8", False, HIDE), ("Reg8", False, 1), ("Reg8", False, 2)))
keep_at = len(new)
new.append(ins("LoadConstTrue", ("Reg8", False, 0)))
new.append(ins("Jmp", ("Addr8", False, ("after", 0))))
hide_at = len(new)
new.append(ins("LoadConstFalse", ("Reg8", False, 0)))
labels = {KEEP: ("rel_new", keep_at), HIDE: ("rel_new", hide_at)}
new = [x._replace(arguments=[a._replace(arg_value=labels.get(a.arg_value, a.arg_value)) if a.arg_type == "Addr8" else a
                             for a in x.arguments]) for x in new]
out = grow_function(h, inner, 5, new)

# where each slot's operand ends up in the file: the body is relocated to hdr(inner)['offset']
with open(dst, "wb") as f:
    hbc.dump(h, f)
data = open(dst, "rb").read()
base = hdr(inner)["offset"]
pos = [base]
for x in out:
    pos.append(pos[-1] + _size(x))
first_new = 5   # grow_function inserted `new` before old instruction 5
lines = []
for key, k, onv, offv, size in slots:
    at = pos[first_new + k] + 2          # opcode, register, then the operand
    cur = int.from_bytes(data[at:at + size], "little")
    assert cur == (onv if key in on else offv), (key, cur)
    lines.append(f"{key} {at} {size} {onv} {offv}")
open(mapf, "w").write("\n".join(lines) + "\n")
print(f"fid {outer}: context menu map -> filter; fid {inner}: {len(slots)} hide slots at {base}"
      + (f", on: {sorted(on)}" if on else ""))
