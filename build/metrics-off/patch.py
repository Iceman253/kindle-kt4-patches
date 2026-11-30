#!/usr/bin/env python3
"""patch.py ORIG OUT - libmetrics.so with every record/emit/payload function reduced to `return 0` (= success for
all of them, so callers never take an error path). Firmware 5.18.1.1.1 only."""
import sys, hashlib
FUNCS = {  # name: file offset (= vaddr, first LOAD maps offset 0 at 0)
    'emit_minerva_metric': 0x37d4, 'emit_fast_metric': 0x1860, 'emit_app_usage_clickstream_event': 0x2358,
    'record_clickstream_metric': 0x2334, 'record_clickstream_metric_user_opt': 0x22d4,
    'prv_record_clickstream_metric_utility': 0x1e68, 'record_device_metric': 0x1d38,
    'record_device_metric_with_extras': 0x1dd0,
    'add_int_to_payload': 0x2dac, 'add_double_to_payload': 0x2f38, 'add_long_to_payload': 0x30c0,
    'add_bool_to_payload': 0x324c, 'add_string_to_payload': 0x3444, 'add_predefinedKey_to_payload': 0x35c0,
}
RET0 = bytes.fromhex('0000a0e3' '1eff2fe1')   # mov r0, #0 ; bx lr
b = bytearray(open(sys.argv[1], 'rb').read())
assert hashlib.md5(b).hexdigest() == 'fab701541ed4266d235f0e59295ed880', 'not the stock 5.18.1.1.1 libmetrics.so.1.0'
for n, o in sorted(FUNCS.items(), key=lambda x: x[1]):
    b[o:o+8] = RET0
    print(o, RET0.hex(), n)
open(sys.argv[2], 'wb').write(b)
