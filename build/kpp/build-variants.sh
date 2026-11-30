#!/bin/sh
# build-variants.sh STOCK.hbc OUTDIR - build all 16 home-screen variants and their deltas.
# Variant name = 4 digits, 1 = feature on: Library start, bottom bar hidden, store removed, browser removed.
# Needs a Python venv with kpp_patch + hbctool (see README); PY=path/to/python.
set -eu
STOCK=$1; OUT=$2; PY=${PY:-python3}
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
for l in 0 1; do for f in 0 1; do for s in 0 1; do for b in 0 1; do
    v=$l$f$s$b; opts=""
    [ $l = 0 ] && opts="$opts --keep-home"; [ $f = 0 ] && opts="$opts --keep-footer"; [ $s = 0 ] && opts="$opts --keep-store"
    $PY -I "$HERE/patch_library2.py" "$STOCK" "$T/a.hbc" $opts >"$T/log" 2>&1 || { cat "$T/log"; exit 1; }
    cur=$T/a.hbc
    if [ $b = 1 ]; then $PY -I "$HERE/patch_nobrowser.py" "$cur" "$T/b.hbc" >>"$T/log" 2>&1; cur=$T/b.hbc; fi
    if [ $s = 1 ]; then $PY -I "$HERE/patch_nostore_gap.py" "$STOCK" "$cur" "$T/c.hbc" >>"$T/log" 2>&1; cur=$T/c.hbc; fi
    cp "$cur" "$OUT/home-$v.hbc"
    $PY -I "$HERE/../mkdelta.py" "$STOCK" "$OUT/home-$v.hbc" "$OUT/home-$v.ktd"
done; done; done; done
