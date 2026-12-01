#!/bin/sh
# build-variants.sh STOCK.hbc OUTDIR - build the 6 home-screen variants and their deltas.
# Variant name = 3 digits, 1 = feature on: Library start, bottom bar hidden, store removed.
# Every variant also gets the ⋮ menu filter (patch_menu.py) with all items shown; OUTDIR/menu.map lists, per variant,
# where the installer writes to hide an item: "VARIANT SIZE KEY OFFSET BYTES ON OFF".
# A hidden bottom bar always comes with the Library start (without the bar there is no way back to the Library).
# Needs a Python venv with kpp_patch + hbctool (see README); PY=path/to/python.
set -eu
STOCK=$1; OUT=$2; PY=${PY:-python3}
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"; rm -f "$OUT/menu.map"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
for l in 0 1; do for f in 0 1; do for s in 0 1; do
    [ $l$f = 01 ] && continue
    v=$l$f$s; opts=""
    [ $l = 0 ] && opts="$opts --keep-home"; [ $f = 0 ] && opts="$opts --keep-footer"; [ $s = 0 ] && opts="$opts --keep-store"
    $PY -I "$HERE/patch_library2.py" "$STOCK" "$T/a.hbc" $opts >"$T/log" 2>&1 || { cat "$T/log"; exit 1; }
    cur=$T/a.hbc
    if [ $s = 1 ]; then $PY -I "$HERE/patch_nostore_gap.py" "$STOCK" "$cur" "$T/c.hbc" >>"$T/log" 2>&1; cur=$T/c.hbc; fi
    $PY -I "$HERE/patch_menu.py" "$cur" "$T/m.hbc" "$T/m.map" >>"$T/log" 2>&1 || { cat "$T/log"; exit 1; }
    cp "$T/m.hbc" "$OUT/home-$v.hbc"
    sz=$(wc -c < "$OUT/home-$v.hbc")
    sed "s/^/$v $sz /" "$T/m.map" >> "$OUT/menu.map"
    $PY -I "$HERE/../mkdelta.py" "$STOCK" "$OUT/home-$v.hbc" "$OUT/home-$v.ktd"
done; done; done
