#!/bin/sh
# kt4-patches: boot straight into KOReader. Run by /etc/upstart/kt4p-koboot.conf at every boot.
#
# Direct boot is on while /mnt/us/DONT_START_FRAMEWORK exists: the firmware's own framework job then skips the Java
# framework, so only KOReader starts. Exiting KOReader starts the stock Kindle interface (the same way the firmware
# recovers its UI), and the flag is put back so the next boot goes to KOReader again.
# If KOReader is missing, or crashes 3 times in a row within 5 minutes, the stock interface starts instead.
# Turn direct boot off: run the kt4-patches installer again (or rm /mnt/us/DONT_START_FRAMEWORK and this job).
FLAG=/mnt/us/DONT_START_FRAMEWORK
KO=/mnt/us/koreader/koreader.sh
D=/var/local/kt4-patches/koboot
log() { logger -t kt4p-koboot "$*" 2>/dev/null; }

winmgr_ready() {  # the window manager answers lipc
    i=0; until lipc-get-prop com.lab126.winmgr epdcMode >/dev/null 2>&1; do
        i=$((i+1)); [ $i -gt 30 ] && return 1; sleep 1; done
}
start_kaf_stub() {
    # powerd ignores the power button and never sleeps unless com.lab126.kaf (the Java framework) answers
    # frameworkStarted=1. Without the framework, this small stand-in answers it.
    [ -x $D/kaf-stub ] || { log "kaf-stub missing: the power button will not sleep"; return; }
    pidof kaf-stub >/dev/null 2>&1 || (cd / && setsid $D/kaf-stub </dev/null >/dev/null 2>&1 &)
}
# Amazon services not needed while KOReader runs (Bluetooth, audio, Wi-Fi and power stay). Started again for the
# stock interface.
AMAZON_JOBS="phd todo ace_messaging_service ace_eventmgr demd dynconfig perfd stackdumpd contentpackd"
stop_amazon_jobs() {
    for j in $AMAZON_JOBS; do
        status "$j" 2>/dev/null | grep -q "start/" && stop "$j" >/dev/null 2>&1
    done
}
start_amazon_jobs() {
    for j in $AMAZON_JOBS; do start "$j" >/dev/null 2>&1; done
}
start_stock_ui() {
    # Same path as the firmware's own recovery: restart lab126_gui (progress bar, framework, home app). This job
    # stops with lab126_gui, so a detached helper does it; the marker stops this job from starting KOReader again.
    log "starting the stock Kindle interface"
    touch /tmp/kt4p-koboot-stock
    rm -f "$FLAG"
    killall -TERM kaf-stub 2>/dev/null   # the real framework takes the com.lab126.kaf name back
    start_amazon_jobs
    # Amazon's sleep screen was unloaded for KOReader (it shows its own); without it the stock interface goes to sleep
    # with nothing drawn and looks frozen
    lipc-get-prop com.lab126.blanket load 2>/dev/null | grep -qw screensaver || lipc-set-prop com.lab126.blanket load screensaver
    # appmgrd remembers apps requested while KOReader ran (no framework then) as loaded and would refuse them later
    restart appmgrd >/dev/null 2>&1
    setsid sh -c 'restart lab126_gui || start lab126_gui
        i=0; until pidof KPPMainAppV2 KPPMainApp >/dev/null 2>&1 || [ $i -gt 300 ]; do sleep 2; i=$((i+2)); done
        j=0; until lipc-probe com.lab126.booklet.home >/dev/null 2>&1 || [ $j -gt 120 ]; do sleep 2; j=$((j+2)); done
        [ -f /etc/upstart/kt4p-koboot.conf ] && touch /mnt/us/DONT_START_FRAMEWORK
        rm -f /tmp/kt4p-koboot-stock
        logger -t kt4p-koboot "stock interface up after ${i}s; direct boot re-armed"' </dev/null >/dev/null 2>&1 &
}

if [ -f "$FLAG" ] && ! pidof cvm >/dev/null 2>&1; then
    log "direct boot: framework skipped"
    # Put the screen in KOReader's own Night mode setting right away, so the boot progress bar doesn't change mode when
    # KOReader comes up (KOReader's patch 2-kt4p-nightmode.lua keeps it that way and restores the Kindle's on exit)
    if grep -q '\["night_mode"\] = true' /mnt/us/koreader/settings.reader.lua 2>/dev/null; then
        $D/fbmode dark; else $D/fbmode light; fi
    start kmc >/dev/null 2>&1 &   # jailbreak helper (if present) normally starts with the framework
    if [ ! -x "$KO" ]; then log "KOReader missing"; start_stock_ui; exit 0; fi
    winmgr_ready || log "window manager not answering"
    # The boot progress bar keeps running while KOReader loads; the KOReader patch 2-kt4p-bootsplash.lua stops it
    # once KOReader's first screen is up (only when KT4P_KOBOOT=1).
    export KT4P_KOBOOT=1
    start_kaf_stub
    stop_amazon_jobs
    crashes=0
    while :; do
        if lipc-get-prop com.lab126.blanket load 2>/dev/null | grep -qw screensaver; then
            lipc-set-prop com.lab126.blanket unload screensaver   # KOReader shows its own sleep screen
        fi
        t0=$(date +%s)
        "$KO"     # no --kual: that is only for starting KOReader on top of the stock interface
        rc=$?
        log "KOReader exited ($rc)"
        # Restart/power off from KOReader's power menu (or any shutdown): don't start the stock interface
        if [ -e /tmp/kt4p-koboot-shutdown ] || [ -e /tmp/shutdown_in_progress ]; then
            log "shutdown in progress"; exit 0
        fi
        if [ "$rc" -ne 0 ]; then   # a crash: start KOReader again, up to 3 times
            [ $(( $(date +%s) - t0 )) -gt 300 ] && crashes=0
            crashes=$((crashes + 1))
            if [ $crashes -le 3 ]; then log "KOReader crashed, starting it again ($crashes/3)"; continue; fi
        fi
        break
    done
    start_stock_ui
fi
exit 0
