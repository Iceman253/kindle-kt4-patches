# dis.py HBC FID... : print disassembly with resolved strings
import sys, logging
logging.disable(logging.INFO)
from hbctool import hbc
h = hbc.load(open(sys.argv[1], 'rb'))
hdrs = h.getObj()['functionHeaders']
for fid in map(int, sys.argv[2:]):
    f = h.getDisassembledFunction(fid)
    print(f'=== fid {fid} {h.getString(hdrs[fid]["functionName"])[0]!r} params={hdrs[fid].get("paramCount")}')
    for i, inst in enumerate(f.instructions):
        args = []
        for a in inst.arguments:
            v = a.arg_value
            if a.is_string:
                v = f'{v}:"{h.getString(v)[0][:50]}"'
            args.append(f'{a.arg_type}:{v}')
        print(f'{i:4} {inst.instruction:24} ' + ', '.join(args))
