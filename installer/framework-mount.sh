#!/bin/sh
# framework-mount.sh (kt4-patches) - run by /etc/upstart/framework just before it starts the Java VM (cvm).
# Bind-mounts the patched kaf.jar over /opt/amazon/ebook/lib/kaf.jar; the root filesystem copy is never changed.
#
# Fail-safe:
#  - only if the device's kaf.jar is still the one the patched jar was made from (kaf.jar.base-md5): after a
#    firmware update the stock framework is used;
#  - every start counts a try; once the framework reports frameworkStarted=1 the count goes back to 0. After 2
#    starts in a row that never got there, the stock jar is used (no trim either).
#  - turn off by hand: touch /var/local/kt4-patches/framework/disabled, then restart the Kindle.
#
# Prints -Dkafnet.dir=... and (if exclude-services lists any) -DEXCLUDE_SERVICES=a:b:c for the VM options;
# both only when the patched jar was mounted.
K=/var/local/kt4-patches/framework
JAR=/opt/amazon/ebook/lib/kaf.jar
log() { logger -t kt4-patches "$*" 2>/dev/null; }

grep -q " $JAR " /proc/mounts && umount "$JAR" >/dev/null 2>&1   # framework restart: start from the stock jar

[ -f $K/kaf.jar ] || exit 0
[ -e $K/disabled ] && { log "framework patch disabled"; exit 0; }
tries=$(cat $K/tries 2>/dev/null || echo 0)
if [ "$tries" -ge 2 ]; then
    log "framework did not start the last $tries times with the patch: using the stock kaf.jar"
    exit 0
fi
if [ "$(md5sum < $JAR | cut -d' ' -f1)" != "$(cat $K/kaf.jar.base-md5 2>/dev/null)" ]; then
    log "kaf.jar changed (firmware update?): framework patch not loaded; run the installer again"
    exit 0
fi
echo $((tries + 1)) > $K/tries
chmod 644 $K/kaf.jar
if mount --bind $K/kaf.jar $JAR >/dev/null 2>&1; then
    log "patched kaf.jar mounted (try $((tries + 1)))"
    # reset the try count once the framework is up (stdout closed so $(...) in the caller doesn't wait)
    (
        i=0
        while [ $i -lt 90 ]; do
            sleep 10; i=$((i + 1))
            if [ "$(lipc-get-prop com.lab126.kaf frameworkStarted 2>/dev/null)" = "1" ]; then
                echo 0 > $K/tries; log "framework started with the patch"; exit 0
            fi
        done
    ) </dev/null >/dev/null 2>&1 &
    echo "-Dkafnet.dir=$K/"
    if [ -s $K/exclude-services ]; then
        ex=$(sed -e 's/#.*//' -e 's/[[:space:]]//g' $K/exclude-services | grep . | tr '\n' ':' | sed 's/:$//')
        [ -n "$ex" ] && { log "excluding services: $ex"; echo "-DEXCLUDE_SERVICES=$ex"; }
    fi
else
    log "bind mount failed"
fi
exit 0
