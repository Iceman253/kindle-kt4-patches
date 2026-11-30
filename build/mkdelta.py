#!/usr/bin/env python3
"""mkdelta.py OLD NEW OUT.ktd - make a delta that rebuilds NEW from the user's own copy of OLD.

The delta holds instructions ("copy N bytes from offset X of your file") and only the bytes that are new.
Anything that also occurs in OLD, even if it moved (relocated Hermes functions), is copied from the
user's file, so no firmware content is shipped. Applied on the Kindle by installer/kdelta.lua.

Format (little-endian): b"KTD1" u32 old_size u32 new_size, then ops:
  b"C" u32 offset u32 length   copy from OLD
  b"L" u32 length bytes        literal (new) bytes
  b"E"                         end
Prints the number of literal bytes, which should stay small.
"""
import struct
import sys

B, STRIDE, MINSHORT = 32, 16, 8


def make(old, new):
    index = {}
    for p in range(0, len(old) - B + 1, STRIDE):
        index.setdefault(old[p:p + B], p)
    ops = []                      # ('C', off, len) / ('L', bytes)
    lit = bytearray()

    def flush():
        if lit:
            ops.append(['L', bytes(lit)])
            lit.clear()

    def emit_copy(o, length):
        if ops and ops[-1][0] == 'C' and ops[-1][1] + ops[-1][2] == o and not lit:
            ops[-1][2] += length
        else:
            flush()
            ops.append(['C', o, length])

    i, n, pred = 0, len(new), None
    while i < n:
        p = None
        if pred is not None and pred + B <= len(old) and old[pred:pred + B] == new[i:i + B]:
            p = pred
        elif i + B <= n:
            p = index.get(new[i:i + B])
            if p is not None:          # extend backwards into the pending literal
                back = 0
                while back < len(lit) and p - back > 0 and old[p - back - 1] == lit[-1 - back]:
                    back += 1
                if back:
                    del lit[len(lit) - back:]
                    p -= back
                    i -= back
        if p is None:
            lit.append(new[i])
            i += 1
            pred = None
            continue
        length = 0
        while i + length < n and p + length < len(old):
            step = min(4096, n - i - length, len(old) - p - length)
            if old[p + length:p + length + step] == new[i + length:i + length + step]:
                length += step
                continue
            while old[p + length] == new[i + length]:
                length += 1
            break
        emit_copy(p, length)
        i += length
        pred = p + length
    flush()

    # second pass: short matches (>= MINSHORT bytes) inside literal runs, found anywhere in OLD
    out = []
    for op in ops:
        if op[0] != 'L' or len(op[1]) < MINSHORT:
            out.append(op)
            continue
        data, j, pend = op[1], 0, bytearray()
        while j < len(data):
            o = old.find(data[j:j + MINSHORT]) if j + MINSHORT <= len(data) else -1
            if o < 0:
                pend.append(data[j]); j += 1
                continue
            length = MINSHORT
            while j + length < len(data) and o + length < len(old) and old[o + length] == data[j + length]:
                length += 1
            if pend:
                out.append(['L', bytes(pend)]); pend = bytearray()
            out.append(['C', o, length])
            j += length
        if pend:
            out.append(['L', bytes(pend)])
    return out


def encode(ops, old_size, new_size):
    b = bytearray(b"KTD1" + struct.pack('<II', old_size, new_size))
    for op in ops:
        if op[0] == 'C':
            b += b'C' + struct.pack('<II', op[1], op[2])
        else:
            b += b'L' + struct.pack('<I', len(op[1])) + op[1]
    return bytes(b + b'E')


def apply(old, delta):
    assert delta[:4] == b'KTD1'
    pos, out = 12, bytearray()
    while delta[pos:pos + 1] != b'E':
        t = delta[pos:pos + 1]
        if t == b'C':
            o, l = struct.unpack_from('<II', delta, pos + 1); out += old[o:o + l]; pos += 9
        else:
            (l,) = struct.unpack_from('<I', delta, pos + 1); out += delta[pos + 5:pos + 5 + l]; pos += 5 + l
    return bytes(out)


if __name__ == '__main__':
    old = open(sys.argv[1], 'rb').read()
    new = open(sys.argv[2], 'rb').read()
    ops = make(old, new)
    d = encode(ops, len(old), len(new))
    assert apply(old, d) == new
    open(sys.argv[3], 'wb').write(d)
    nlit = sum(len(o[1]) for o in ops if o[0] == 'L')
    print(f"{sys.argv[3]}: {len(d)} bytes, {sum(o[0] == 'C' for o in ops)} copies, "
          f"{nlit} literal bytes in {sum(o[0] == 'L' for o in ops)} runs")
