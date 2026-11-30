#!/usr/bin/env python3
"""patch_nostore_gap.py ORIG.hbc IN.hbc OUT.hbc - let the "Search Kindle" bar take the store button's space.

KPP_Patch's store patch blanks the string "KPP_STORE" (TopChromeButtons enum value). Native code still sends the
Library's top-bar button with id "KPP_STORE", which then matches no known button and is drawn as an empty, still
tappable slot - the search bar (flex: 1) can't grow into it. Fix (Claude, 2026-11-30):
 1. restore the string "KPP_STORE" (only used by the enum, an icon-type map and RenderTopNavBarButtons - no
    navigation; the store app ids "com.lab126.store" / "KPPStoreShopping" stay blanked);
 2. RenderTopNavBarButtons: the KPP_STORE branch returns null, so no element is created for it at all.
ORIG is the stock file (to look up the string id); IN is the output of patch_library2.py (+ patch_nobrowser.py).
"""
import sys, logging
logging.disable(logging.INFO)
sys.path.insert(0, __file__.rsplit('/', 1)[0])
from hbctool import hbc
from kpp_patch.patcher.common import _bare_to_typed
from hbcgrow import rewrite_function, _size

orig_path, src, dst = sys.argv[1:4]
o = hbc.load(open(orig_path, 'rb'))
sid = next(i for i in range(o.getStringCount()) if o.getString(i)[0] == 'KPP_STORE')
h = hbc.load(open(src, 'rb'))
cur = h.getString(sid)[0]
assert cur in ('KPP_STORE', ' ' * 9), repr(cur)
h.setString(sid, 'KPP_STORE')

hdrs = h.getObj()['functionHeaders']
fids = [f for f in range(h.getFunctionCount()) if h.getString(hdrs[f]['functionName'])[0] == 'RenderTopNavBarButtons']
assert len(fids) == 1, fids
fid = fids[0]
I = h.getDisassembledFunction(fid).instructions
offs, x = [], 0
for ins in I:
    offs.append(x); x += _size(ins)
at = {v: i for i, v in enumerate(offs)}
hits = [i for i in range(len(I) - 1)
        if I[i].instruction.startswith('GetById') and any(a.is_string and a.arg_value == sid for a in I[i].arguments)
        and I[i + 1].instruction.startswith('JStrictEqual')]
assert len(hits) == 1, hits
j = hits[0] + 1
t = at[offs[j] + I[j].arguments[0].arg_value]     # first instruction of the store branch
rewrite_function(h, fid, {t: _bare_to_typed([("LoadConstNull", [("Reg8", False, 0)]), ("Ret", [("Reg8", False, 0)])])})
print(f"string {sid} restored to 'KPP_STORE'; RenderTopNavBarButtons (fid {fid}): store branch (inst {t}) -> return null")
hbc.dump(h, open(dst, 'wb'))
print("wrote", dst)
