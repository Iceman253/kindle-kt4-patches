#!/bin/sh
# make-app.sh OUTDIR - package the KT4 Patches app as kt4-patches-app-VERSION.zip (unzip it onto the Kindle's
# USB storage: it holds documents/KT4 Patches.sh and documents/kt4patches/). Needs OUTDIR/kt4-patches-VERSION.sh from
# make-release.sh (bundled, so the app works without Wi-Fi) and also writes OUTDIR/kt4-patches.sh, the same file
# under the fixed name the app downloads from the latest GitHub release.
set -eu
OUT=$(cd "$1" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd); TOP=$(dirname "$HERE")
VERSION=$(sed -n 's/^VERSION=//p' "$TOP/installer/install.sh")
REL=$OUT/kt4-patches-$VERSION.sh
[ -f "$REL" ] || { echo "build $REL first (make-release.sh)"; exit 1; }
cp "$REL" "$OUT/kt4-patches.sh"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
D=$W/documents/kt4patches; mkdir -p $D/web
cp "$TOP"/app/web/* $D/web/
cp "$TOP/app/server/appd.sh" $D/appd; cp "$TOP/app/server/http.sh" $D/http   # no .sh: see "KT4 Patches.sh"
cp "$REL" $D/installer
cp "$TOP/app/KT4 Patches.sh" "$W/documents/"
chmod 755 $D/appd $D/http $D/installer "$W/documents/KT4 Patches.sh"
rm -f "$OUT/kt4-patches-app-$VERSION.zip"
(cd $W && zip -qr -X "$OUT/kt4-patches-app-$VERSION.zip" documents)
echo "built $OUT/kt4-patches-app-$VERSION.zip ($(wc -c < "$OUT/kt4-patches-app-$VERSION.zip") bytes)"
