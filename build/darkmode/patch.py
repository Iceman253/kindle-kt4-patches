#!/usr/bin/env python3
"""patch.py ORIG OUT - liblab126IGL.so.1.0 (firmware 5.18.1.1.1) with get_nightmode_mapping_waveform reduced to
`bx lr`: it returns the waveform it was given, so dark mode (epdcMode Y8INV) uses the normal GC16/GL16 waveforms
instead of the night ones (GCK16/GLKW16), which the Kindle 10th gen panel doesn't have."""
import hashlib, sys
b = bytearray(open(sys.argv[1], 'rb').read())
assert hashlib.md5(b).hexdigest() == '382159c3cf79c7e575949ed609a80229', 'not the stock 5.18.1.1.1 liblab126IGL.so.1.0'
OFF = 0x8ad4                                  # get_nightmode_mapping_waveform (file offset = vaddr)
b[OFF:OFF + 4] = bytes.fromhex('1eff2fe1')    # bx lr
assert hashlib.md5(b).hexdigest() == '6d794467cdba945fb8b1c5c3de85a6cc'
open(sys.argv[2], 'wb').write(b)
