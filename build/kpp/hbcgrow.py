# hbcgrow.py - insert instructions into a Hermes (v84) function with hbctool, fixing relative jumps,
# and relocating the grown function body to the end of the bytecode blob.
# Only for functions WITHOUT exception handlers or switch jump tables (asserted).
from hbctool.hbc.hbc84 import assemble  # type: ignore  (re-exported by the module)

JUMP_ARG_TYPES = ('Addr8', 'Addr32')


def _size(ins):
    return len(assemble([ins]))


def _offsets(insts):
    offs, o = [], 0
    for ins in insts:
        offs.append(o)
        o += _size(ins)
    return offs, o


def grow_function(h, fid, insert_at, new_insts, extra_regs=0):
    """Insert new_insts before instruction index insert_at. Jumps inside new_insts may use
    ('Addr8', target) where target is ('rel_new', k) = index k within new_insts, or ('after', 0) = the
    instruction that originally sat at insert_at. Returns new byte size."""
    hdr = h.getObj()['functionHeaders'][fid]
    assert not (hdr['flags'] & 0x08), 'function has exception handlers'
    f = h.getDisassembledFunction(fid)
    old = list(f.instructions)
    assert not any('Switch' in i.instruction for i in old), 'switch tables not supported'
    offs, total = _offsets(old)
    idx_of = {o: i for i, o in enumerate(offs)}
    idx_of[total] = len(old)
    # resolve old jump targets to instruction indexes
    targets = {}
    for i, ins in enumerate(old):
        for j, a in enumerate(ins.arguments):
            if a.arg_type in JUMP_ARG_TYPES:
                tgt = offs[i] + a.arg_value
                assert tgt in idx_of, (i, ins)
                targets[(i, j)] = idx_of[tgt]
    # build new list: entries are (origin, index) to relink
    seq = [('old', i) for i in range(insert_at)] + [('new', k) for k in range(len(new_insts))] + \
          [('old', i) for i in range(insert_at, len(old))]
    pos_of_old = {}
    pos_of_new = {}
    for p, (kind, i) in enumerate(seq):
        (pos_of_old if kind == 'old' else pos_of_new)[i] = p
    insts = [old[i] if kind == 'old' else new_insts[i] for kind, i in seq]

    def target_pos(kind, i, j, a):
        if kind == 'old':
            t = targets[(i, j)]
            return pos_of_old[t] if t < len(old) else len(insts)
        ref = a.arg_value
        if ref[0] == 'rel_new':
            return pos_of_new[ref[1]]
        if ref[0] == 'after':
            return pos_of_old[insert_at]
        raise ValueError(ref)

    # iterate offsets to a fixed point (sizes don't change since arg types are fixed)
    offs2, total2 = _offsets([_placeholder(x) for x in insts])
    out = []
    for p, ((kind, i), ins) in enumerate(zip(seq, insts)):
        args = []
        for j, a in enumerate(ins.arguments):
            if a.arg_type in JUMP_ARG_TYPES and (kind == 'old' or isinstance(a.arg_value, tuple)):
                tp = target_pos(kind, i, j, a)
                tgt_off = offs2[tp] if tp < len(insts) else total2
                rel = tgt_off - offs2[p]
                if a.arg_type == 'Addr8':
                    assert -128 <= rel <= 127, f'Addr8 jump out of range at {p}: {rel}'
                a = a._replace(arg_value=rel)
            args.append(a)
        out.append(ins._replace(arguments=args))
    bc = assemble(out)
    assert len(bc) == total2
    # relocate to the end of the inst blob (4-byte aligned)
    blob = h.getObj()['inst']
    while len(blob) % 4:
        blob.append(0)
    start = len(blob)
    blob.extend(bc)
    hdr['offset'] = h.getObj()['instOffset'] + start
    hdr['bytecodeSizeInBytes'] = len(bc)
    hdr['frameSize'] += extra_regs
    h.getObj()['header']['fileLength'] = h.getObj()['instOffset'] + len(blob)
    return out


def _placeholder(ins):
    """Same-size copy with tuple jump refs replaced by 0 (for offset computation)."""
    args = [a._replace(arg_value=0) if isinstance(a.arg_value, tuple) else a for a in ins.arguments]
    return ins._replace(arguments=args)


def rewrite_function(h, fid, replacements):
    """Replace instructions: replacements = {old_index: [new instructions]} (non-empty lists). Jumps (old ones,
    with resolved targets) are re-linked; a jump to a replaced instruction lands on the first replacement.
    New instructions must not contain jumps. Body is relocated like grow_function."""
    hdr = h.getObj()['functionHeaders'][fid]
    assert not (hdr['flags'] & 0x08), 'function has exception handlers'
    old = list(h.getDisassembledFunction(fid).instructions)
    assert not any('Switch' in i.instruction for i in old), 'switch tables not supported'
    offs, total = _offsets(old)
    idx_of = {o: i for i, o in enumerate(offs)}
    idx_of[total] = len(old)
    targets = {}
    for i, ins in enumerate(old):
        for j, a in enumerate(ins.arguments):
            if a.arg_type in JUMP_ARG_TYPES:
                targets[(i, j)] = idx_of[offs[i] + a.arg_value]
    seq, first_pos = [], {}
    for i, ins in enumerate(old):
        first_pos[i] = len(seq)
        for n in replacements.get(i, [ins]):
            seq.append((i if n is ins else None, n))
    offs2, total2 = _offsets([n for _, n in seq])
    out = []
    for p, (i, ins) in enumerate(seq):
        if i is not None:
            args = []
            for j, a in enumerate(ins.arguments):
                if a.arg_type in JUMP_ARG_TYPES:
                    t = targets[(i, j)]
                    tgt = offs2[first_pos[t]] if t < len(old) else total2
                    rel = tgt - offs2[p]
                    if a.arg_type == 'Addr8':
                        assert -128 <= rel <= 127, f'Addr8 jump out of range at {p}: {rel}'
                    a = a._replace(arg_value=rel)
                args.append(a)
            ins = ins._replace(arguments=args)
        out.append(ins)
    bc = assemble(out)
    blob = h.getObj()['inst']
    while len(blob) % 4:
        blob.append(0)
    start = len(blob)
    blob.extend(bc)
    hdr['offset'] = h.getObj()['instOffset'] + start
    hdr['bytecodeSizeInBytes'] = len(bc)
    h.getObj()['header']['fileLength'] = h.getObj()['instOffset'] + len(blob)
    return out
