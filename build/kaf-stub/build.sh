#!/bin/sh
# build.sh ROOTFS OUT - build kaf-stub (stand-in for com.lab126.kaf during direct boot) for the Kindle (armhf, glibc 2.20) with clang + lld (Rust's rust-lld
# works). Links against the firmware's own libc.so.6 and liblipc.so.1 from ROOTFS (a copy of the device's /lib and
# /usr/lib); nothing from them ends up in the binary except the names of the functions it calls.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
FW=$1; OUT=$2
LLD=${LLD_DIR:-$(dirname "$(find ~/.rustup -name rust-lld 2>/dev/null | head -1)")/gcc-ld}
clang --target=armv7a-linux-gnueabihf -mfloat-abi=hard -O2 -fno-pie -no-pie -ffreestanding -fno-stack-protector \
  -nostdlib -nostdinc -fuse-ld=lld -B"$LLD" -Wno-incompatible-library-redeclaration \
  -Wl,--dynamic-linker=/lib/ld-linux-armhf.so.3 -Wl,--allow-shlib-undefined -o "$OUT" "$HERE/kaf-stub.c" \
  "$FW/lib/libc.so.6" "$FW/usr/lib/liblipc.so.1"
