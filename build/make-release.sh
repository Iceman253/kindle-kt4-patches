#!/bin/sh
# make-release.sh ROOTFS STOCK_HBC OUTDIR - build the self-extracting installer kt4-patches-VERSION.sh.
#   ROOTFS     copy of the Kindle's root filesystem (firmware 5.18.1.1.1): /usr/java/lib, /opt/amazon/ebook/lib,
#              /lib, /usr/lib, /usr/lib/libmetrics.so.1.0 (stock) are used
#   STOCK_HBC  stock /app/KPPMainApp/js/KPPMainApp.js.hbc (md5 510ede193df8fbd43654daa3ebf86a9c)
#   STOCK_IGL  env: stock /usr/lib/liblab126IGL.so.1.0 (md5 382159c3...), default ROOTFS's copy
# Needs: python3 with kpp_patch + hbctool (PY=...), a JDK, clang + lld.
set -eu
FW=$(cd "$1" && pwd); HBC=$2; OUT=$(mkdir -p "$3" && cd "$3" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd); TOP=$(dirname "$HERE")
PY=${PY:-python3}
IGL=${STOCK_IGL:-$FW/usr/lib/liblab126IGL.so.1.0}
VERSION=$(sed -n 's/^VERSION=//p' "$TOP/installer/install.sh")
check() { [ "$(md5sum < "$1" | cut -d' ' -f1)" = "$2" ] || { echo "$1: not the stock file"; exit 1; }; }
check "$HBC" 510ede193df8fbd43654daa3ebf86a9c
check "$FW/usr/lib/libmetrics.so.1.0" fab701541ed4266d235f0e59295ed880
check "$IGL" 382159c3cf79c7e575949ed609a80229
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
P=$W/payload; mkdir -p $P/home $P/metrics $P/darkmode $P/framework $P/koreader
cp "$TOP/installer/install.sh" "$TOP/installer/kdelta.lua" "$TOP/installer/jarmerge.lua" "$TOP/installer/nsfix.lua" $P/

# home screen: 16 variants
PY=$PY "$HERE/kpp/build-variants.sh" "$HBC" $W/home
cp $W/home/*.ktd $W/home/menu.map $P/home/
for f in $W/home/home-*.hbc; do v=$(basename $f .hbc); echo "$(md5sum < $f | cut -d' ' -f1) ${v#home-}"; done > $P/home/variants.md5

# metrics: libmetrics no-op patch + minerva-sink
$PY -I "$HERE/metrics-off/patch.py" "$FW/usr/lib/libmetrics.so.1.0" $W/libmetrics.so.1.0
python3 -I "$HERE/mkdelta.py" "$FW/usr/lib/libmetrics.so.1.0" $W/libmetrics.so.1.0 $P/metrics/libmetrics.ktd
md5sum < $W/libmetrics.so.1.0 | cut -d' ' -f1 > $P/metrics/libmetrics.md5
"$HERE/minerva-sink/build.sh" "$FW" $P/metrics/minerva-sink
cp "$TOP/installer/kt4p-minerva-sink.conf" $P/metrics/

# dark mode fix
python3 -I "$HERE/darkmode/patch.py" "$IGL" $W/liblab126IGL.so.1.0
python3 -I "$HERE/mkdelta.py" "$IGL" $W/liblab126IGL.so.1.0 $P/darkmode/liblab126IGL.ktd
cp "$TOP/installer/kt4p-darkmode.conf" $P/darkmode/

# framework
"$HERE/framework/build.sh" "$FW" $P/framework/classes.zip
for c in $(unzip -Z1 $P/framework/classes.zip); do
    if unzip -l "$FW/opt/amazon/ebook/lib/kaf.jar" "$c" >/dev/null 2>&1; then
        echo "$(unzip -p "$FW/opt/amazon/ebook/lib/kaf.jar" "$c" | md5sum | cut -d' ' -f1) $c"
    fi
done > $P/framework/replaced.md5
cp "$TOP/installer/framework-mount.sh" $P/framework/mount.sh
cp "$TOP/build/framework/exclude-services" "$TOP/installer/kafnet.block" $P/framework/

cp -r "$TOP/koreader/kindlehome.koplugin" $P/koreader/
cp -r "$TOP/koreader/patches" "$TOP/koreader/direct-boot/koboot.sh" "$TOP/installer/kt4p-koboot.conf" $P/koreader/
"$HERE/kaf-stub/build.sh" "$FW" $P/koreader/kaf-stub
"$HERE/fbmode/build.sh" "$FW" $P/koreader/fbmode
(cd $P && find . -type f ! -name payload.md5 | sort | xargs md5sum > payload.md5)

S=$OUT/kt4-patches-$VERSION.sh
cat > $S <<HDR
#!/bin/sh
# kt4-patches $VERSION - self-extracting installer for a jailbroken Kindle 10th gen (2019) on firmware 5.18.1.1.1.
# Run it ON the Kindle as root, from kterm or SSH:   sh kt4-patches-$VERSION.sh   (--status, --defaults, --remove-all)
# It unpacks itself to /var/local/kt4-patches/release and runs install.sh from there.
D=/var/local/kt4-patches/release
rm -rf \$D && mkdir -p \$D || exit 1
sed '1,/^__PAYLOAD__\$/d' "\$0" | base64 -d | tar xzf - -C \$D || { echo "The installer file is damaged."; exit 1; }
(cd \$D && md5sum -c payload.md5 >/dev/null 2>&1) || { echo "The installer file is damaged (checksum)."; exit 1; }
exec sh \$D/install.sh "\$@"
__PAYLOAD__
HDR
(cd $P && tar czf - --owner=0 --group=0 .) | base64 >> $S
chmod 755 $S
echo "built $S ($(wc -c < $S) bytes)"
