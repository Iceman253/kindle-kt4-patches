#!/bin/sh
# build.sh ROOTFS OUT.zip - compile the framework classes against the firmware's own jars and pack them into a
# zip that installer/jarmerge.lua adds to the device's kaf.jar. ROOTFS = a copy of the Kindle's root filesystem
# (at least /usr/java/lib and /opt/amazon/ebook/lib), firmware 5.18.1.1.1. Needs a JDK (javac, Java 8 target).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
FW=$(cd "$1" && pwd); OUT=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
R=$FW/usr/java/lib; L=$FW/opt/amazon/ebook/lib
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cd "$HERE"
python3 -I gen_wrappers.py api.txt
javac -Xlint:-options -nowarn -source 8 -target 8 -bootclasspath "$R/rt.jar:$R/jsse.jar:$R/jce.jar" \
      -cp "$L/kaf.jar:$L/utilities.jar" -d "$T" $(find src -name "*.java")
python3 -I - "$T" "$OUT" <<'PY'
import os, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
names = sorted(os.path.relpath(os.path.join(d, f), src) for d, _, fs in os.walk(src) for f in fs)
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    for n in names:
        zi = zipfile.ZipInfo(n, (2026, 1, 1, 0, 0, 0)); zi.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(zi, open(os.path.join(src, n), 'rb').read())
print(out, len(names), 'classes')
PY
