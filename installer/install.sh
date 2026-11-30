#!/bin/sh
# kt4-patches installer. Runs ON the Kindle, as root, from a terminal (kterm or SSH).
# Made for a jailbroken Kindle 10th generation (2019, "KT4") on firmware 5.18.1.1.1 only.
#
#   sh install.sh              asks about every feature (press Enter for the answer in capitals)
#   sh install.sh --status     shows what is installed, changes nothing
#   sh install.sh --defaults   no questions: the recommended answers
#   sh install.sh --remove-all puts every file this changed back to stock
#
# Every Amazon file it changes is first checked against the checksum of the stock 5.18.1.1.1 file and saved to
# /var/local/kt4-patches/backup. Patched files are rebuilt on the Kindle from that file (no firmware code ships).
# Log: /mnt/us/kt4-patches.log
set -u
VERSION=1.0.0
P=$(cd "$(dirname "$0")" && pwd)
S=/var/local/kt4-patches
B=$S/backup
LOG=/mnt/us/kt4-patches.log
MODE=ask
RESTART=0
CHANGED=0

case "${1:-}" in
    --status) MODE=status ;;
    --defaults) MODE=defaults ;;
    --remove-all) MODE=remove ;;
    "") ;;
    *) sed -n '2,12p' "$0"; exit 1 ;;
esac

say() { echo "$*"; [ $MODE = status ] || echo "$*" >> $LOG; }
RW=0
rootrw() { [ $RW = 1 ] && return 0; mntroot rw >/dev/null 2>&1 || mount -o remount,rw / || die "cannot make / writable"; RW=1; }
rootro() { [ $RW = 1 ] || return 0; sync; mntroot ro >/dev/null 2>&1 || mount -o remount,ro / 2>/dev/null; RW=0; }
die() { say "ERROR: $*"; rootro; exit 1; }
md5() { md5sum < "$1" 2>/dev/null | cut -d' ' -f1; }
trap rootro EXIT

# ask DEFAULT STOCK QUESTION - 0 = yes. DEFAULT is used for Enter and --defaults, STOCK for --remove-all.
ask() {
    def=$1; stock=$2; shift 2
    case $MODE in
        defaults) say "$* -> $def"; [ "$def" = y ]; return ;;
        remove) [ "$stock" = y ]; return ;;
    esac
    while :; do
        if [ "$def" = y ]; then printf '%s [Y/n] ' "$*"; else printf '%s [y/N] ' "$*"; fi
        a=""; read -r a || { echo; a=""; }
        case "$a" in
            "") echo "$* -> $def" >> $LOG; [ "$def" = y ]; return ;;
            y|Y|yes|Yes) echo "$* -> y" >> $LOG; return 0 ;;
            n|N|no|No) echo "$* -> n" >> $LOG; return 1 ;;
        esac
    done
}

# put SRC DST - replace a root filesystem file via temp file + rename, keeping owner and mode. Programs that have
# the old file open keep using it until they restart.
put() {
    rootrw
    if [ -e "$2" ]; then own=$(stat -c %u:%g "$2"); mode=$(stat -c %a "$2"); else own=0:0; mode=644; fi
    cp "$1" "$2.kt4new" || { rm -f "$2.kt4new"; die "cannot write $2"; }
    chown "$own" "$2.kt4new"; chmod "$mode" "$2.kt4new"
    mv -f "$2.kt4new" "$2" || die "cannot replace $2"
}

# save_stock FILE NAME STOCKMD5 - keep a copy of the stock file in $B (first time only); prints the stock copy
save_stock() {
    if [ "$(md5 "$1")" = "$3" ]; then
        [ "$(md5 "$B/$2")" = "$3" ] || cp "$1" "$B/$2" || die "cannot back up $1"
    fi
    [ "$(md5 "$B/$2")" = "$3" ] && echo "$B/$2"
}

# patch_file FILE NAME STOCKMD5 DELTA NEWMD5 - rebuild FILE from its stock copy + delta
patch_file() {
    src=$(save_stock "$1" "$2" "$3")
    [ -n "$src" ] || die "no stock copy of $1"
    lua "$P/kdelta.lua" "$src" "$4" "$S/$2.new" || die "could not build the patched $1"
    [ "$(md5 "$S/$2.new")" = "$5" ] || { rm -f "$S/$2.new"; die "patched $1 has the wrong checksum"; }
    put "$S/$2.new" "$1"; rm -f "$S/$2.new"
}

# unpatch_file FILE NAME STOCKMD5
unpatch_file() {
    [ "$(md5 "$1")" = "$3" ] && return 0
    [ "$(md5 "$B/$2")" = "$3" ] || die "no stock backup of $1 in $B"
    put "$B/$2" "$1"
}

# hosts sections:  # kt4-patches: NAME ... # kt4-patches: NAME end
hosts_has() { grep -q "^# kt4-patches: $1\$" /etc/hosts; }
hosts_add() {
    hosts_has "$1" && return 0
    n=$1; shift
    cp /etc/hosts $S/hosts.new
    { echo "# kt4-patches: $n"; for h in "$@"; do echo "0.0.0.0 $h"; done; echo "# kt4-patches: $n end"; } >> $S/hosts.new
    put $S/hosts.new /etc/hosts; rm -f $S/hosts.new
}
hosts_del() {
    hosts_has "$1" || return 0
    sed "/^# kt4-patches: $1\$/,/^# kt4-patches: $1 end\$/d" /etc/hosts > $S/hosts.new
    put $S/hosts.new /etc/hosts; rm -f $S/hosts.new
}

# ---------------------------------------------------------------------------------------------------------------
# Home screen (KPPMainApp)
HOME_F=/app/KPPMainApp/js/KPPMainApp.js.hbc
HOME_STOCK=510ede193df8fbd43654daa3ebf86a9c
home_state() {
    grep -q " $HOME_F " /proc/mounts && { echo overlay; return; }
    m=$(md5 $HOME_F)
    [ "$m" = $HOME_STOCK ] && { echo stock; return; }
    v=$(grep "^$m " "$P/home/variants.md5" | cut -d' ' -f2)
    echo "${v:-unknown}"
}
home_describe() {
    case $1 in
        stock) echo "stock" ;; unknown) echo "changed by something else (left alone)" ;;
        overlay) echo "a test overlay is mounted (left alone)" ;;
        *) d=""
           [ "$(echo $1 | cut -c1)" = 1 ] && d="$d, opens Library"
           [ "$(echo $1 | cut -c2)" = 1 ] && d="$d, no bottom bar"
           [ "$(echo $1 | cut -c3)" = 1 ] && d="$d, no store button"
           [ "$(echo $1 | cut -c4)" = 1 ] && d="$d, no web browser"
           echo "patched (no ads/nags$d)" ;;
    esac
}
home_menu() {
    st=$(home_state)
    say ""; say "== Home screen: $(home_describe $st)"
    case $st in unknown|overlay) return ;; esac
    bit() { [ "$st" != stock ] && [ "$(echo $st | cut -c$1)" = 0 ] && echo n || echo y; }
    if ask y n "Patch the home screen (no ads, no 'register your Kindle' and 'collection not synced' pop-ups)?"; then
        l=0; f=0; s=0; b=0
        ask $(bit 1) n "  Open the Library instead of the Home page (at start and with the Home button)?" && l=1
        ask $(bit 2) n "  Hide the bottom Home/Library bar?" && f=1
        ask $(bit 3) n "  Remove the store button (the 'Search Kindle' bar takes its space)?" && s=1
        ask $(bit 4) n "  Remove 'Web Browser' from the menu?" && b=1
        want=$l$f$s$b
    else
        want=stock
    fi
    [ "$want" = "$st" ] && { say "   unchanged"; return; }
    running=0; initctl status kppmainapp 2>/dev/null | grep -q running && running=1
    cp $HOME_F $S/home-previous.hbc || die "cannot save the current home app file"
    stop kppmainapp >/dev/null 2>&1
    if [ $want = stock ]; then
        unpatch_file $HOME_F KPPMainApp.js.hbc $HOME_STOCK
    else
        patch_file $HOME_F KPPMainApp.js.hbc $HOME_STOCK "$P/home/home-$want.ktd" \
            "$(grep " $want\$" "$P/home/variants.md5" | cut -d' ' -f1)"
    fi
    rootro
    if [ $running = 1 ]; then
        rm -f /tmp/kppmainapp_crash_counter.txt
        start kppmainapp >/dev/null 2>&1
        say "   checking that the home screen starts (30 s)..."
        sleep 30
        if ! initctl status kppmainapp | grep -q running || pidof KPPMainAppCrashRecovery >/dev/null; then
            say "   the home screen did not start: putting the previous file back"
            killall KPPMainAppCrashRecovery 2>/dev/null; stop kppmainapp >/dev/null 2>&1
            put $S/home-previous.hbc $HOME_F; rootro
            rm -f /tmp/kppmainapp_crash_counter.txt; start kppmainapp >/dev/null 2>&1
            die "home screen patch failed (previous state restored)"
        fi
    fi
    rm -f $S/home-previous.hbc
    say "   now: $(home_describe $(home_state))"; CHANGED=1
}

# ---------------------------------------------------------------------------------------------------------------
# Usage metrics: daemons off (+ stand-in for minervad), servers blocked, libmetrics does nothing
MET_F=/usr/lib/libmetrics.so.1.0
MET_STOCK=fab701541ed4266d235f0e59295ed880
MET_NEW=$(cat "$P/metrics/libmetrics.md5" 2>/dev/null)
MET_JOBS="fastmetrics logmgr acedropboxd minervad minervaproxy minerva_service"
MET_HOSTS="det-ta-g7g.amazon.com unagi-na.amazon.com s.prod.service.minerva.devices.a2z.com device-metrics-us.amazon.com device-metrics-us-2.amazon.com"
SINK_CONF=/etc/upstart/kt4p-minerva-sink.conf
metrics_state() {
    m=$(md5 $MET_F)
    if [ -f $SINK_CONF ] || [ "$m" = "$MET_NEW" ] || hosts_has metrics; then echo on
    elif [ "$m" = $MET_STOCK ]; then echo off
    else echo unknown; fi
}
metrics_menu() {
    st=$(metrics_state)
    say ""; say "== Usage metrics: $(case $st in on) echo "turned off";; off) echo "stock (on)";; *) echo "libmetrics changed by something else (left alone)";; esac)"
    [ $st = unknown ] && return
    if ask y n "Turn off usage metrics (stop the metrics/diagnostics daemons, block their servers, make the metrics library do nothing)?"; then
        [ $st = on ] && [ -f $SINK_CONF ] && [ "$(md5 $MET_F)" = "$MET_NEW" ] && hosts_has metrics && { say "   unchanged"; return; }
        mkdir -p $S/minerva
        cp "$P/metrics/minerva-sink" $S/minerva/minerva-sink && chmod 755 $S/minerva/minerva-sink || die "cannot install minerva-sink"
        put "$P/metrics/kt4p-minerva-sink.conf" $SINK_CONF
        for j in $MET_JOBS; do
            [ -f /etc/upstart/$j.conf ] || continue
            stop $j >/dev/null 2>&1
            rootrw; mv /etc/upstart/$j.conf /etc/upstart/$j.conf.kt4-disabled || die "cannot disable $j"
            say "   $j turned off"
        done
        start kt4p-minerva-sink >/dev/null 2>&1 && say "   minerva-sink started (answers for the metrics daemon, drops everything)"
        [ "$(md5 $MET_F)" = "$MET_NEW" ] || { patch_file $MET_F libmetrics.so.1.0 $MET_STOCK "$P/metrics/libmetrics.ktd" "$MET_NEW"; RESTART=1; say "   libmetrics patched (programs pick it up when they restart)"; }
        hosts_add metrics $MET_HOSTS
        say "   metrics servers blocked in /etc/hosts"
    else
        [ $st = off ] && { say "   unchanged"; return; }
        stop kt4p-minerva-sink >/dev/null 2>&1
        rootrw; rm -f $SINK_CONF; rm -rf $S/minerva
        for j in $MET_JOBS; do
            [ -f /etc/upstart/$j.conf.kt4-disabled ] || continue
            rootrw; mv /etc/upstart/$j.conf.kt4-disabled /etc/upstart/$j.conf
            start $j >/dev/null 2>&1; say "   $j turned back on"
        done
        unpatch_file $MET_F libmetrics.so.1.0 $MET_STOCK; RESTART=1
        hosts_del metrics
        say "   stock metrics restored"
    fi
    rootro; CHANGED=1
}

# ---------------------------------------------------------------------------------------------------------------
# Goodreads (the framework reaches it through kca.amazon.com)
goodreads_menu() {
    say ""; say "== Goodreads: $(hosts_has goodreads && echo blocked || echo "stock (works)")"
    if ask $(hosts_has goodreads && echo n || echo y) y "Keep Goodreads (Want to Read shelf, ratings, Goodreads in book details)? No = block kca.amazon.com, the server it uses."; then
        hosts_has goodreads || { say "   unchanged"; return; }
        hosts_del goodreads; say "   Goodreads unblocked"
    else
        hosts_has goodreads && { say "   unchanged"; return; }
        hosts_add goodreads kca.amazon.com; say "   Goodreads blocked"
    fi
    rootro; CHANGED=1
}

# ---------------------------------------------------------------------------------------------------------------
# Dark mode fix: liblab126IGL night-mode waveform mapping -> identity, and re-apply dark mode at boot
DM_F=/usr/lib/liblab126IGL.so.1.0
DM_STOCK=382159c3cf79c7e575949ed609a80229
DM_NEW=6d794467cdba945fb8b1c5c3de85a6cc
DM_CONF=/etc/upstart/kt4p-darkmode.conf
darkmode_menu() {
    m=$(md5 $DM_F)
    if [ "$m" = $DM_NEW ] || [ -f $DM_CONF ]; then st=on; elif [ "$m" = $DM_STOCK ]; then st=off; else st=unknown; fi
    say ""; say "== Dark mode fix: $(case $st in on) echo installed;; off) echo stock;; *) echo "liblab126IGL changed by something else (left alone)";; esac)"
    [ $st = unknown ] && return
    if ask y n "Fix dark mode (use the normal screen waveforms; this model has no night ones) and keep it on after a restart?"; then
        [ $st = on ] && [ "$m" = $DM_NEW ] && [ -f $DM_CONF ] && { say "   unchanged"; return; }
        [ "$m" = $DM_NEW ] || patch_file $DM_F liblab126IGL.so.1.0 $DM_STOCK "$P/darkmode/liblab126IGL.ktd" $DM_NEW
        put "$P/darkmode/kt4p-darkmode.conf" $DM_CONF
        say "   dark mode fix installed (takes effect after a restart)"
    else
        [ $st = off ] && { say "   unchanged"; return; }
        rootrw; rm -f $DM_CONF
        unpatch_file $DM_F liblab126IGL.so.1.0 $DM_STOCK
        say "   stock dark mode restored (after a restart)"
    fi
    rootro; RESTART=1; CHANGED=1
}

# ---------------------------------------------------------------------------------------------------------------
# Java framework patch (kaf.jar + one line in /etc/upstart/framework)
FWK=$S/framework
FW_UP=/etc/upstart/framework
FW_JAR=/opt/amazon/ebook/lib/kaf.jar
FW_LINE='[ -f /var/local/kt4-patches/framework/mount.sh ] && OPTS="$OPTS $(sh /var/local/kt4-patches/framework/mount.sh)"   # kt4-patches'
FW_ANCHOR='f_log I framework "##### Starting Java SE8 VM "'
framework_state() { grep -q "# kt4-patches\$" $FW_UP && [ -f $FWK/kaf.jar ] && echo on || echo off; }
framework_compatible() {   # the classes this replaces must be the stock 5.18.1.1.1 ones
    grep -q " $FW_JAR " /proc/mounts && return 1
    while read -r sum name; do
        [ "$(unzip -p $FW_JAR "$name" 2>/dev/null | md5sum | cut -d' ' -f1)" = "$sum" ] || return 1
    done < "$P/framework/replaced.md5"
    [ "$(grep -c -F "$FW_ANCHOR" $FW_UP)" = 1 ]
}
framework_menu() {
    st=$(framework_state)
    say ""; say "== Java framework patch: $( [ $st = on ] && echo "installed$( [ -e $FWK/disabled ] && echo ", disabled by hand")$( [ "$(cat $FWK/tries 2>/dev/null || echo 0)" -ge 2 ] && echo ", NOT LOADED: the framework failed to start twice with it")" || echo "not installed")"
    if ask $( [ $st = on ] && echo y || echo n ) n "Patch the Java framework (advanced: its metrics off, device details scrubbed from Amazon requests, optional request log and block list)? It falls back to stock by itself if the framework fails to start twice."; then
        if [ $st = off ]; then
            framework_compatible || { say "   kaf.jar or the framework job is not the stock 5.18.1.1.1 one: skipped"; return; }
            mkdir -p $FWK
            lua "$P/jarmerge.lua" $FW_JAR "$P/framework/classes.zip" $FWK/kaf.jar.new >/dev/null || die "could not build kaf.jar"
            unzip -tq $FWK/kaf.jar.new >/dev/null 2>&1 || { rm -f $FWK/kaf.jar.new; die "built kaf.jar is damaged"; }
            mv $FWK/kaf.jar.new $FWK/kaf.jar
            md5 $FW_JAR > $FWK/kaf.jar.base-md5
            cp "$P/framework/mount.sh" $FWK/mount.sh
            [ -f $FWK/kafnet.block ] || cp "$P/framework/kafnet.block" $FWK/kafnet.block
            echo 0 > $FWK/tries
            [ -f $B/framework.upstart ] || cp $FW_UP $B/framework.upstart
            awk -v a="$FW_ANCHOR" -v l="$FW_LINE" '{ print } index($0, a) == 1 { print l }' $FW_UP > $S/framework.new
            grep -q "# kt4-patches\$" $S/framework.new || die "could not add the framework line"
            put $S/framework.new $FW_UP; rm -f $S/framework.new
            say "   framework patch installed (takes effect after a restart)"
            RESTART=1; CHANGED=1
        fi
        if ask $( [ -s $FWK/exclude-services ] && echo y || echo n ) n "  Also turn off 6 framework services (Prime Reading / Read Now offers, upsell, cloud messaging, version reporting, UI test bridge)? Skip this if you use Kindle Unlimited or Prime Reading."; then
            [ -s $FWK/exclude-services ] || { cp "$P/framework/exclude-services" $FWK/exclude-services; say "   services will be turned off (after a restart)"; RESTART=1; CHANGED=1; }
        else
            [ -s $FWK/exclude-services ] && { rm -f $FWK/exclude-services; say "   services back on (after a restart)"; RESTART=1; CHANGED=1; }
        fi
        echo 0 > $FWK/tries
    else
        [ $st = off ] && { say "   unchanged"; return; }
        sed '/# kt4-patches$/d' $FW_UP > $S/framework.new
        put $S/framework.new $FW_UP; rm -f $S/framework.new
        rm -rf $FWK
        say "   framework patch removed (stock framework after a restart)"
        RESTART=1; CHANGED=1
    fi
    rootro
}

# ---------------------------------------------------------------------------------------------------------------
# KOReader: Kindle-style home screen plugin
KO_DIR=/mnt/us/koreader/plugins/kindlehome.koplugin
koreader_menu() {
    [ -d /mnt/us/koreader/plugins ] || return 0
    st=$( [ -d $KO_DIR ] && echo on || echo off )
    say ""; say "== KOReader Kindle-style home plugin: $( [ $st = on ] && echo installed || echo "not installed")"
    if ask $st_def n "Install the Kindle-style home screen for KOReader's file browser (cover grid, search bar; can be switched off in KOReader)?"; then
        rm -rf $KO_DIR.kt4new; cp -r "$P/koreader/kindlehome.koplugin" $KO_DIR.kt4new || die "cannot copy the plugin"
        rm -rf $KO_DIR; mv $KO_DIR.kt4new $KO_DIR
        say "   plugin $( [ $st = on ] && echo updated || echo installed) (restart KOReader)"
    else
        [ $st = off ] && { say "   unchanged"; return; }
        rm -rf $KO_DIR; say "   plugin removed (restart KOReader)"
    fi
    CHANGED=1
}

# ---------------------------------------------------------------------------------------------------------------
[ "$(id -u)" = 0 ] || { echo "Run this as root."; exit 1; }
grep -q "^Kindle 5\.18\.1\.1\.1 " /etc/prettyversion.txt 2>/dev/null || {
    echo "This is made for firmware 5.18.1.1.1 only; this Kindle has: $(cut -d'(' -f1 /etc/prettyversion.txt 2>/dev/null)"
    exit 1; }
command -v lua >/dev/null || { echo "lua not found"; exit 1; }
mkdir -p $S $B || exit 1

if [ $MODE = status ]; then
    echo "kt4-patches $VERSION - status"
    echo "Home screen:        $(home_describe $(home_state))"
    echo "Usage metrics:      $(case $(metrics_state) in on) echo "turned off";; off) echo stock;; *) echo unknown;; esac)"
    echo "Goodreads:          $(hosts_has goodreads && echo blocked || echo stock)"
    m=$(md5 $DM_F); echo "Dark mode fix:      $( [ "$m" = $DM_NEW ] && echo installed || { [ "$m" = $DM_STOCK ] && echo stock || echo unknown; })"
    echo "Framework patch:    $( [ $(framework_state) = on ] && echo "installed$( [ -s $FWK/exclude-services ] && echo ", services trimmed")$( grep -q " $FW_JAR " /proc/mounts && echo ", loaded")" || echo "not installed")"
    [ -d /mnt/us/koreader/plugins ] && echo "KOReader plugin:    $( [ -d $KO_DIR ] && echo installed || echo "not installed")"
    exit 0
fi

say ""
say "=== kt4-patches $VERSION, $(date '+%F %T') ($MODE) ==="
[ $MODE = remove ] && say "Putting everything back to stock."
[ $MODE = ask ] && say "Press Enter to take the answer in capitals."
st_def=n; [ -d $KO_DIR ] && st_def=y
home_menu
metrics_menu
goodreads_menu
darkmode_menu
framework_menu
koreader_menu
rootro
say ""
if [ $CHANGED = 0 ]; then
    say "Nothing changed."
else
    say "Done. Backups of the stock files: $B. Log: $LOG"
    if [ $RESTART = 1 ]; then
        say "Some changes take effect after a restart."
        if [ $MODE = ask ] && ask n n "Restart the Kindle now?"; then say "Restarting..."; sync; reboot; fi
    fi
fi
exit 0
