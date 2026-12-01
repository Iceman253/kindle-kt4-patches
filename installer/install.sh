#!/bin/sh
# kt4-patches installer. Runs ON the Kindle, as root, from a terminal (kterm or SSH).
# Made for a jailbroken Kindle 10th generation (2019, "KT4") on firmware 5.18.1.1.1 only.
#
#   sh install.sh              asks about every feature (press Enter for the answer in capitals)
#   sh install.sh --status     shows what is installed, changes nothing
#   sh install.sh --defaults   no questions: the recommended answers
#   sh install.sh --remove-all puts every file this changed back to stock
#   sh install.sh --state      current settings as key=value lines (for the KT4 Patches app)
#   sh install.sh --apply KEY=y|n ...   no questions: the given answers (used by the KT4 Patches app). Keys: home bar
#                              library store metrics framework trim goodreads audible dark koplugin konight koboot
#                              kofix nobackup (darkfix: old name, still accepted), and the ⋮ menu items to hide
#                              (y = hidden): menu_lists menu_goodreads menu_kids menu_browser menu_household
#                              menu_settings menu_legal menu_collection. A key left out takes the answer that
#                              keeps the current setting, except kofix (KOReader fixes), which is y unless given as n.
#
# Every Amazon file it changes is first checked against the checksum of the stock 5.18.1.1.1 file and saved to
# /var/local/kt4-patches/backup. Patched files are rebuilt on the Kindle from that file (no firmware code ships).
# Log: /mnt/us/kt4-patches.log
#
# The home-screen patches build on KPP_Patch by Sighery and notmarek: https://github.com/KindleModding/KPP_Patch
set -u
VERSION=1.1.5
P=$(cd "$(dirname "$0")" && pwd)
S=/var/local/kt4-patches
B=$S/backup
LOG=/mnt/us/kt4-patches.log
MODE=ask
RESTART=0
CHANGED=0

case "${1:-}" in
    --status) MODE=status ;;
    --state) MODE=state ;;
    --defaults) MODE=defaults ;;
    --remove-all) MODE=remove ;;
    --apply)
        MODE=apply; shift
        for kv in "$@"; do
            k=${kv%%=*}; v=${kv#*=}
            case "$k" in home|bar|library|store|menu_lists|menu_goodreads|menu_kids|menu_browser|menu_household|menu_settings|menu_legal|menu_collection|\
                 metrics|framework|trim|goodreads|audible|darkfix|dark|koplugin|konight|koboot|kofix|nobackup) ;;
                *) echo "unknown key: $k"; exit 1 ;; esac
            case "$v" in y|n) ;; *) echo "$k: answer y or n"; exit 1 ;; esac
            eval "ANS_$k=$v"
        done
        # "darkfix" was a separate question before; dark mode and its fix are one now. darkfix=n alone = dark off.
        [ -z "${ANS_dark:-}" ] && [ "${ANS_darkfix:-}" = n ] && ANS_dark=n ;;
    "") ;;
    *) sed -n '2,16p' "$0"; exit 1 ;;
esac

say() { echo "$*"; case $MODE in status|state) ;; *) echo "$*" >> $LOG ;; esac; }
RW=0
rootrw() { [ $RW = 1 ] && return 0; mntroot rw >/dev/null 2>&1 || mount -o remount,rw / || die "cannot make / writable"; RW=1; }
rootro() { [ $RW = 1 ] || return 0; sync; mntroot ro >/dev/null 2>&1 || mount -o remount,ro / 2>/dev/null; RW=0; }
HOME_STOPPED=0   # 1 while this has the home screen app stopped: an error starts it again
die() { say "ERROR: $*"; rootro; [ $HOME_STOPPED = 1 ] && start kppmainapp >/dev/null 2>&1; exit 1; }
md5() { [ -f "$1" ] && md5sum < "$1" | cut -d' ' -f1; }
trap rootro EXIT

# ask KEY DEFAULT STOCK QUESTION - 0 = yes. DEFAULT is used for Enter and --defaults (and for keys --apply
# doesn't give), STOCK for --remove-all.
ask() {
    key=$1; def=$2; stock=$3; shift 3
    case $MODE in
        defaults) say "$* -> $def"; [ "$def" = y ]; return ;;
        remove) [ "$stock" = y ]; return ;;
        apply) eval "a=\${ANS_$key:-$def}"; say "$* -> $a"; [ "$a" = y ]; return ;;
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
MENU_MAP=$P/home/menu.map
MENU_KEYS="menu_lists menu_goodreads menu_kids menu_browser menu_household menu_settings menu_legal menu_collection"
menu_name() {
    case $1 in menu_lists) echo "Your Lists" ;; menu_goodreads) echo "Goodreads" ;; menu_kids) echo "Amazon Kids" ;;
        menu_browser) echo "Web Browser" ;; menu_household) echo "Household Sharing" ;; menu_settings) echo "Settings" ;;
        menu_legal) echo "Legal" ;; menu_collection) echo "Create a Collection" ;; esac
}
# peek FILE OFFSET BYTES / poke FILE OFFSET BYTES VALUE - little-endian number at OFFSET
peek() { dd if="$1" bs=1 skip=$2 count=$3 2>/dev/null | od -An -tu1 | awk '{ v = 0; for (i = NF; i >= 1; i--) v = v * 256 + $i; print v }'; }
poke() {
    v=$4; o=""; i=0
    while [ $i -lt $3 ]; do o="$o$(printf '\\%03o' $((v % 256)))"; v=$((v / 256)); i=$((i + 1)); done
    printf "$o" | dd of="$1" bs=1 seek=$2 conv=notrunc 2>/dev/null
    [ "$(peek "$1" $2 $3)" = "$4" ] || die "could not write $1 at $2"
}
# words ... - the words sorted, one line (to compare sets of ⋮ menu keys: the map lists them in a different order)
words() { for w in "$@"; do echo "$w"; done | sort | tr '\n' ' '; }
# menu_hidden FILE VARIANT - the hidden ⋮ menu items, as "key key ..."
menu_hidden() {
    grep "^$2 " "$MENU_MAP" | while read -r _ _ k off n on _; do [ "$(peek "$1" $off $n)" = "$on" ] && printf '%s ' $k; done
}
# home_variant FILE - the variant FILE is (every ⋮ menu slot back to "shown" first), or nothing
home_variant() {
    m=$(md5 "$1")
    v=$(grep "^$m " "$P/home/variants.md5" | cut -d' ' -f2)
    [ -n "$v" ] && { echo $v; return; }
    sz=$(wc -c < "$1")
    for v in $(awk -v s=$sz '$2 == s { print $1 }' "$MENU_MAP" | sort -u); do
        cp "$1" $S/home-norm.hbc || return
        grep "^$v " "$MENU_MAP" | while read -r _ _ _ off n _ offv; do poke $S/home-norm.hbc $off $n $offv; done
        m=$(md5 $S/home-norm.hbc); rm -f $S/home-norm.hbc
        grep -q "^$m $v\$" "$P/home/variants.md5" && { echo $v; return; }
    done
}
home_state() {
    grep -q " $HOME_F " /proc/mounts && { echo overlay; return; }
    m=$(md5 $HOME_F)
    [ "$m" = $HOME_STOCK ] && { echo stock; return; }
    v=$(home_variant $HOME_F)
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
           h=""; for k in $(menu_hidden $HOME_F $1); do h="$h, $(menu_name $k)"; done
           [ -n "$h" ] && d="$d, hidden in the ⋮ menu: ${h#, }"
           echo "patched (no ads/nags$d)" ;;
    esac
}
home_menu() {
    st=$(home_state)
    say ""; say "== Home screen: $(home_describe $st)"
    case $st in unknown|overlay) return ;; esac
    bit() { [ "$st" != stock ] && [ "$(echo $st | cut -c$1)" = 0 ] && echo n || echo y; }
    say "   (home-screen patches build on KPP_Patch by Sighery and notmarek: github.com/KindleModding/KPP_Patch)"
    if ask home y n "Patch the home screen (no ads, no 'register your Kindle' and 'collection not synced' pop-ups)?"; then
        l=0; f=0; s=0
        if ask bar $(bit 2) n "  Hide the bottom Home/Library bar? (The Kindle then always opens the Library.)"; then
            l=1; f=1
        else
            ask library $(bit 1) n "  Open the Library instead of the Home page (at start and with the Home button)?" && l=1
        fi
        ask store $(bit 3) n "  Remove the store button (the 'Search Kindle' bar takes its space)?" && s=1
        want=$l$f$s
        say "   The ⋮ menu at the top right: hide any of its items? (Only the menu entry goes; nothing else changes.)"
        cur_hidden=""; case $st in stock) ;; *) cur_hidden=" $(menu_hidden $HOME_F $st)" ;; esac
        hide=""
        for k in $MENU_KEYS; do
            case "$cur_hidden " in *" $k "*) d=y ;; *) d=n ;; esac
            ask $k $d n "    Hide '$(menu_name $k)'?" && hide="$hide $k"
        done
    else
        want=stock; hide=""; cur_hidden=""
    fi
    [ "$want" = "$st" ] && [ "$(words $hide)" = "$(words $cur_hidden)" ] && { say "   unchanged"; return; }
    running=0; initctl status kppmainapp 2>/dev/null | grep -q running && running=1
    cp $HOME_F $S/home-previous.hbc || die "cannot save the current home app file"
    # the new file is built and checked first, while the home screen keeps running; it is only stopped to swap files
    if [ $want != stock ]; then
        src=$(save_stock $HOME_F KPPMainApp.js.hbc $HOME_STOCK)
        [ -n "$src" ] || die "no stock copy of $HOME_F"
        lua "$P/kdelta.lua" "$src" "$P/home/home-$want.ktd" $S/KPPMainApp.js.hbc.new || die "could not build the patched home app"
        [ "$(md5 $S/KPPMainApp.js.hbc.new)" = "$(grep " $want\$" "$P/home/variants.md5" | cut -d' ' -f1)" ] \
            || { rm -f $S/KPPMainApp.js.hbc.new; die "patched home app has the wrong checksum"; }
        for k in $hide; do
            grep "^$want [0-9]* $k " "$MENU_MAP" | { read -r _ _ _ off n on _ && poke $S/KPPMainApp.js.hbc.new $off $n $on; }
        done
        [ "$(words $(menu_hidden $S/KPPMainApp.js.hbc.new $want))" = "$(words $hide)" ] \
            || { rm -f $S/KPPMainApp.js.hbc.new; die "could not set the ⋮ menu items"; }
    fi
    stop kppmainapp >/dev/null 2>&1; HOME_STOPPED=$running
    if [ $want = stock ]; then
        unpatch_file $HOME_F KPPMainApp.js.hbc $HOME_STOCK
    else
        put $S/KPPMainApp.js.hbc.new $HOME_F; rm -f $S/KPPMainApp.js.hbc.new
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
    HOME_STOPPED=0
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
    if ask metrics y n "Turn off usage metrics (stop the metrics/diagnostics daemons, block their servers, make the metrics library do nothing)?"; then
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
# Goodreads and Audible: allow or block. Both reach Amazon with the user's account.
#   Goodreads: kca.amazon.com (its own server).
#   Audible: its own servers + CDN (hosts), and its offer pages on Amazon's shared servers (framework block list
#   only; a hosts block there would also stop book downloads).
GR_HOSTS="kca.amazon.com"
GR_URLS="kca.amazon.com/"
AU_HOSTS="www.audible.com www.audible.co.uk www.audible.de d1yprpojhqvser.cloudfront.net"
AU_URLS="audible.com/ audible.co.uk/ audible.de/ d1yprpojhqvser.cloudfront.net /kindle-dbs/audibleOobe"
blk_has() { [ -f $FWK/kafnet.block ] && grep -q "^# kt4-patches: $1\$" $FWK/kafnet.block; }
blk_add() {   # blk_add NAME URL... (framework block list; only when the framework patch is installed)
    [ -d $FWK ] || return 0
    blk_has "$1" && return 0
    n=$1; shift
    { echo "# kt4-patches: $n"; for u in "$@"; do echo "$u"; done; echo "# kt4-patches: $n end"; } >> $FWK/kafnet.block
}
blk_del() {
    blk_has "$1" || return 0
    sed "/^# kt4-patches: $1\$/,/^# kt4-patches: $1 end\$/d" $FWK/kafnet.block > $FWK/kafnet.block.new && mv $FWK/kafnet.block.new $FWK/kafnet.block
}
service_menu() {   # service_menu NAME "Label" "what it is" HOSTS URLS
    name=$1; label=$2; what=$3; hosts=$4; urls=$5
    say ""; say "== $label: $(hosts_has $name && echo blocked || echo allowed)"
    if ask $name $(hosts_has $name && echo n || echo y) y "Allow $label ($what)? No = block it."; then
        if hosts_has $name || blk_has $name; then
            hosts_del $name; blk_del $name; rootro; say "   $label allowed"; CHANGED=1
        else
            say "   unchanged"
        fi
    else
        if hosts_has $name; then
            [ -d $FWK ] && ! blk_has $name && { blk_add $name $urls; say "   $label also blocked in the framework"; CHANGED=1; }
            say "   unchanged"
        else
            hosts_add $name $hosts; blk_add $name $urls; rootro
            say "   $label blocked$( [ -d $FWK ] && echo " (servers and framework block list)")"; CHANGED=1
        fi
    fi
}
services_menu() {
    say ""
    say "== Goodreads and Audible"
    say "   Both sign in to Amazon with your account and send what their features need (Goodreads: your shelves"
    say "   and ratings; Audible: which of your books have audiobooks). Usage reporting is stripped from them:"
    if [ "$(metrics_state)" = on ]; then
        say "   - usage metrics are off: no usage reports are built or sent, by them or anything else"
    else
        say "   - (usage metrics are still ON: answer Yes to the metrics question to strip them)"
    fi
    if [ "$(framework_state)" = on ]; then
        say "   - framework patch: the framework's own metrics do nothing, the time-zone header (X-ADP-LTO) is sent"
        say "     as 0, and Audible's listening statistics (/stats/events) are refused"
        if [ -f $FWK/kafnet.block ] && ! grep -qx "/stats/events" $FWK/kafnet.block; then
            printf '%s\n' "# Audible's listening statistics (sent when an audiobook plays); Audible itself keeps working" "/stats/events" >> $FWK/kafnet.block
        fi
    else
        say "   - (no framework patch: Audible's own listening statistics ARE sent when you play an audiobook;"
        say "     install the framework patch, or block Audible, to stop them)"
    fi
    say "   Allowing them doesn't let any other Amazon traffic through."
    service_menu goodreads "Goodreads" "Want to Read shelf, ratings, Goodreads in book details" "$GR_HOSTS" "$GR_URLS"
    service_menu audible "Audible" "audiobooks over Bluetooth, Audible offers" "$AU_HOSTS" "$AU_URLS"
}

# ---------------------------------------------------------------------------------------------------------------
# Dark mode fix: liblab126IGL night-mode waveform mapping -> identity, and re-apply dark mode at boot
DM_F=/usr/lib/liblab126IGL.so.1.0
DM_STOCK=382159c3cf79c7e575949ed609a80229
DM_NEW=6d794467cdba945fb8b1c5c3de85a6cc
DM_CONF=/etc/upstart/kt4p-darkmode.conf
dark_on() { [ "$(get-dynconf-value winmgr.colorinverse.pref 2>/dev/null)" = Y8INV ]; }
darkmode_menu() {
    m=$(md5 $DM_F)
    if [ "$m" = $DM_NEW ] || [ -f $DM_CONF ]; then st=on; elif [ "$m" = $DM_STOCK ]; then st=off; else st=unknown; fi
    say ""; say "== Dark mode: $(dark_on && echo on || echo off); dark mode fix $(case $st in on) echo installed;; off) echo "not installed";; *) echo "unknown: liblab126IGL changed by something else (left alone)";; esac)"
    [ $st = unknown ] && return
    # One question: dark mode needs the fix on this model (it has no night-mode screen waveforms), and the fix is
    # only for dark mode. Yes = fix + dark mode on; No = light mode, fix back to stock.
    def=n; [ $st = on ] && dark_on && def=y
    if ask dark $def n "Dark mode? (white text on black; installs the fix this model needs for it, and keeps it on after a restart)"; then
        fresh=0
        if [ $st = on ] && [ "$m" = $DM_NEW ] && cmp -s "$P/darkmode/kt4p-darkmode.conf" $DM_CONF; then :; else
            [ "$m" = $DM_NEW ] || { patch_file $DM_F liblab126IGL.so.1.0 $DM_STOCK "$P/darkmode/liblab126IGL.ktd" $DM_NEW; fresh=1; }
            put "$P/darkmode/kt4p-darkmode.conf" $DM_CONF
            rootro; RESTART=1; CHANGED=1
            say "   dark mode fix installed"
        fi
        if dark_on; then
            say "   dark mode stays on"
        else
            set-dynconf-value winmgr.colorinverse.pref Y8INV
            if [ $fresh = 1 ]; then say "   dark mode comes on after the restart"
            else lipc-set-prop com.lab126.winmgr epdcMode Y8INV 2>/dev/null; say "   dark mode on"; fi
            CHANGED=1
        fi
    else
        if dark_on; then
            set-dynconf-value winmgr.colorinverse.pref Y8
            lipc-set-prop com.lab126.winmgr epdcMode Y8 2>/dev/null; say "   dark mode off"; CHANGED=1
        fi
        if [ $st = on ]; then
            rootrw; rm -f $DM_CONF
            unpatch_file $DM_F liblab126IGL.so.1.0 $DM_STOCK
            rootro; RESTART=1; CHANGED=1
            say "   dark mode fix removed (stock screen library after a restart)"
        fi
        [ $CHANGED = 1 ] || say "   unchanged"
    fi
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
    if ask framework $( [ $st = on ] && echo y || echo n ) n "Patch the Java framework (advanced: its metrics off, device details scrubbed from Amazon requests, optional request log and block list)? It falls back to stock by itself if the framework fails to start twice."; then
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
        if ask trim $( [ -s $FWK/exclude-services ] && echo y || echo n ) n "  Also turn off 6 framework services (Prime Reading / Read Now offers, upsell, cloud messaging, version reporting, UI test bridge)? Skip this if you use Kindle Unlimited or Prime Reading."; then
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
# KOReader: Kindle-style home screen plugin, Night mode follow-up, direct boot
KO_DIR=/mnt/us/koreader/plugins/kindlehome.koplugin
KO_PATCHES=/mnt/us/koreader/patches
KO_NIGHT=$KO_PATCHES/2-kt4p-nightmode.lua
KOB_CONF=/etc/upstart/kt4p-koboot.conf
KOB_FLAG=/mnt/us/DONT_START_FRAMEWORK
KOB_DIR=$S/koboot
KO_FIXES="1-kt4p-koreader-sh.lua 2-kt4p-privacy.lua"
kofix_on() { for f in $KO_FIXES; do [ -f $KO_PATCHES/$f ] || return 1; done; return 0; }
# run the koreader.sh fix now (KOReader also runs it at every start); KT4P_UNPATCH=1 puts the original text back
kosh_fix() {
    [ -x /mnt/us/koreader/luajit ] && [ -f /mnt/us/koreader/koreader.sh ] || return 0
    ( cd /mnt/us/koreader && ./luajit -e "package.preload.logger = function() return { info = function() end, warn = print } end
        ${1:+KT4P_UNPATCH = true}" "$2" ) 2>&1 | sed 's/^/   /'
}
koreader_menu() {
    [ -d /mnt/us/koreader/plugins ] || return 0
    # KOReader fixes: not a question, part of every build (removed by --remove-all, or kofix=n from the app's Undo)
    st=$(kofix_on && echo on || echo off)
    case $MODE in remove) want=n ;; apply) want=${ANS_kofix:-y} ;; *) want=y ;; esac
    say ""; say "== KOReader fixes (no \"Application Error\" when started from KUAL; KOReader's SSH key-only): $( [ $st = on ] && echo installed || echo "not installed")"
    if [ $want = y ]; then
        mkdir -p $KO_PATCHES
        for f in $KO_FIXES; do cmp -s "$P/koreader/patches/$f" $KO_PATCHES/$f || { cp "$P/koreader/patches/$f" $KO_PATCHES/$f || die "cannot copy $f"; CHANGED=1; }; done
        grep -q KPP_STOPPED /mnt/us/koreader/koreader.sh 2>/dev/null || { kosh_fix "" $KO_PATCHES/1-kt4p-koreader-sh.lua; CHANGED=1; }
        [ $st = on ] && say "   up to date" || say "   installed (restart KOReader)"
    elif [ $st = on ] || [ -f $KO_PATCHES/1-kt4p-koreader-sh.lua ] || [ -f $KO_PATCHES/2-kt4p-privacy.lua ]; then
        [ -f $KO_PATCHES/1-kt4p-koreader-sh.lua ] && kosh_fix 1 $KO_PATCHES/1-kt4p-koreader-sh.lua
        for f in $KO_FIXES; do rm -f $KO_PATCHES/$f; done
        say "   removed (restart KOReader)"; CHANGED=1
    else
        say "   unchanged"
    fi
    st=$( [ -d $KO_DIR ] && echo on || echo off )
    say ""; say "== KOReader Kindle-style home plugin: $( [ $st = on ] && echo installed || echo "not installed")"
    if ask koplugin $( [ $st = on ] && echo y || echo n ) n "Install the Kindle-style home screen for KOReader's file browser (cover grid, search bar; can be switched off in KOReader)?"; then
        rm -rf $KO_DIR.kt4new; cp -r "$P/koreader/kindlehome.koplugin" $KO_DIR.kt4new || die "cannot copy the plugin"
        rm -rf $KO_DIR; mv $KO_DIR.kt4new $KO_DIR
        say "   plugin $( [ $st = on ] && echo updated || echo installed) (restart KOReader)"; CHANGED=1
    else
        if [ $st = on ]; then rm -rf $KO_DIR; say "   plugin removed (restart KOReader)"; CHANGED=1; else say "   unchanged"; fi
    fi

    st=$( [ -f $KO_NIGHT ] && echo on || echo off )
    say ""; say "== KOReader Night mode: $( [ $st = on ] && echo "follows KOReader's own setting" || echo stock)"
    if ask konight y n "Make KOReader always follow its own Night mode setting (instead of the Kindle's dark mode), and give the Kindle back its own dark/light mode when KOReader closes?"; then
        mkdir -p $KO_PATCHES; cp "$P/koreader/patches/2-kt4p-nightmode.lua" $KO_NIGHT || die "cannot copy the KOReader patch"
        [ $st = on ] && say "   unchanged" || { say "   installed (restart KOReader)"; CHANGED=1; }
    else
        if [ $st = on ]; then rm -f $KO_NIGHT; say "   removed (restart KOReader)"; CHANGED=1; else say "   unchanged"; fi
    fi

    st=$( [ -f $KOB_CONF ] && echo on || echo off )
    say ""; say "== Start-up: $( [ $st = on ] && echo "straight into KOReader" || echo "stock Kindle interface")"
    if [ $st = off ] && [ -f /etc/upstart/kor.conf ]; then
        say "   another KOReader autostart is installed (/etc/upstart/kor.conf, e.g. the KOReader-on-boot extension):"
        say "   turn that off first to use this one. Left alone."
        return
    fi
    if ask koboot $( [ $st = on ] && echo y || echo n ) n "When the Kindle starts, go straight into KOReader? No = the stock Kindle interface. (Exiting KOReader always opens the stock interface; the next restart goes to KOReader again.)"; then
        if [ $st = on ] && [ -x $KOB_DIR/fbmode ] && cmp -s "$P/koreader/koboot.sh" $KOB_DIR/koboot.sh; then say "   unchanged"; return; fi
        [ -x /mnt/us/koreader/koreader.sh ] || { say "   KOReader's koreader.sh is missing: skipped"; return; }
        mkdir -p $KOB_DIR
        cp "$P/koreader/koboot.sh" "$P/koreader/kaf-stub" "$P/koreader/fbmode" $KOB_DIR/ && chmod 755 $KOB_DIR/koboot.sh $KOB_DIR/kaf-stub $KOB_DIR/fbmode || die "cannot install direct boot"
        cp "$P/koreader/patches/2-kt4p-bootsplash.lua" "$P/koreader/patches/2-kt4p-powermenu.lua" $KO_PATCHES/ || die "cannot copy the KOReader patches"
        put "$P/koreader/kt4p-koboot.conf" $KOB_CONF; rootro
        touch $KOB_FLAG
        say "   the Kindle will start in KOReader from the next restart"
        say "   (hold the power button in KOReader for Restart / Screen off; to go back: run this again and answer No)"
    else
        [ $st = off ] && { say "   unchanged"; return; }
        rm -f $KOB_FLAG
        rootrw; rm -f $KOB_CONF; rootro
        rm -rf $KOB_DIR; rm -f $KO_PATCHES/2-kt4p-bootsplash.lua $KO_PATCHES/2-kt4p-powermenu.lua
        say "   the Kindle will start in the stock interface again"
    fi
    RESTART=1; CHANGED=1
}

# ---------------------------------------------------------------------------------------------------------------
# Full snapshot before anything changes: every file this script may touch, as one archive on the USB storage
SNAPDIR=/mnt/us/kt4-patches-backups
snapshot() {
    list=$S/snapshot.list
    : > $list
    for f in /app/KPPMainApp/js/KPPMainApp.js.hbc /usr/lib/libmetrics.so.1.0 /usr/lib/liblab126IGL.so.1.0 \
             /etc/hosts /etc/upstart/framework $SINK_CONF $DM_CONF; do
        [ -e "$f" ] && echo "$f" >> $list
    done
    for j in $MET_JOBS; do
        for f in /etc/upstart/$j.conf /etc/upstart/$j.conf.kt4-disabled; do [ -e $f ] && echo $f >> $list; done
    done
    [ -d $FWK ] && echo $FWK >> $list
    [ -d $KO_DIR ] && echo $KO_DIR >> $list
    for f in $KOB_CONF $KOB_DIR $KO_NIGHT $KO_PATCHES/2-kt4p-bootsplash.lua $KO_PATCHES/2-kt4p-powermenu.lua \
             $KO_PATCHES/1-kt4p-koreader-sh.lua $KO_PATCHES/2-kt4p-privacy.lua /mnt/us/koreader/koreader.sh; do
        [ -e $f ] && echo $f >> $list
    done
    need=$(( $(cat $list | xargs du -sk 2>/dev/null | awk '{ s += $1 } END { print s + 0 }') + 1024 ))
    mkdir -p $SNAPDIR 2>/dev/null
    free=$(df -k $SNAPDIR 2>/dev/null | awk 'NR == 2 { print $4 }')
    if [ -z "$free" ] || [ "$free" -lt $((need * 2)) ]; then
        say "WARNING: not enough free space on the USB storage for a full backup first (needs about $((need * 2 / 1024)) MB, free: $(( ${free:-0} / 1024 )) MB)."
        say "         Each stock file is still saved to $B before it is changed."
        [ $MODE = defaults ] && { say "         Stopping (free some space, or run without --defaults to decide)."; exit 1; }
        [ $MODE = apply ] && [ "${ANS_nobackup:-n}" != y ] && { say "         Stopped; nothing changed."; echo "KT4P_RESULT nospace"; exit 3; }
        ask nobackup n y "Continue without the full backup?" || { say "Stopped; nothing changed."; exit 1; }
        return 0
    fi
    snap=$SNAPDIR/before-$(date +%Y%m%d-%H%M%S).tar.gz
    if tar czf $snap -T $list 2>/dev/null; then
        say "Full backup of every file this may change: $snap"
        say "   (to undo everything by hand: mntroot rw; tar xzf $snap -C /; mntroot ro; then restart)"
        ls -t $SNAPDIR/before-*.tar.gz 2>/dev/null | tail -n +6 | xargs rm -f 2>/dev/null   # keep the last 5
    else
        rm -f $snap
        say "WARNING: the full backup could not be written to $SNAPDIR."
        [ $MODE = defaults ] && { say "         Stopping."; exit 1; }
        [ $MODE = apply ] && [ "${ANS_nobackup:-n}" != y ] && { say "         Stopped; nothing changed."; echo "KT4P_RESULT nospace"; exit 3; }
        ask nobackup n y "Continue without the full backup?" || { say "Stopped; nothing changed."; exit 1; }
    fi
    rm -f $list
}

# ---------------------------------------------------------------------------------------------------------------
# Web-app repair (automatic, no question). Some tools that blank Amazon host names also rename the web-app
# namespace names "http://kindle.amazon.com/apis" and ".../ns/..." to "kindle.xx.invalid" inside the web-app
# engine (mesquite) and its apps' manifests. The engine then gives every app that uses the normal names (KindleForge,
# KT4 Patches, ...) no kindle.* functions. These names are identifiers: nothing ever connects to them. This puts them
# back in the engine and switches the renamed manifests to match. A stock Kindle is never changed by it.
WA_FILES="/usr/bin/mesquite /usr/lib/libmesquiteconfig.so.1.0 /usr/lib/libmesquitecontextState.so.1.0 /usr/lib/libmesquitejscore.so.1.0"
WA_PAT='kindle\.xx\.invalid/\(apis\|ns/\)'
webapp_renamed() { for f in $WA_FILES; do [ -f $f ] && grep -q "$WA_PAT" $f && return 0; done; return 1; }
webapp_manifests() { find /var/local/mesquite -name "config*.xml" 2>/dev/null | while read -r m; do grep -q "$WA_PAT" "$m" && echo "$m"; done; }
webapp_repair() {
    [ $MODE = remove ] && return 0   # not a kt4-patches change; leaving it repaired is closer to stock
    mans=$(webapp_manifests)
    webapp_renamed || [ -n "$mans" ] || return 0
    say ""
    say "== Web apps: the engine's namespace names were renamed (by a host-blanking tool); putting them back"
    mkdir -p $B/webapp
    for f in $WA_FILES; do
        [ -f $f ] && grep -q "$WA_PAT" $f || continue
        n=$(basename $f)
        [ -f $B/webapp/$n ] || cp -p $f $B/webapp/$n || die "cannot back up $f"
        c=$(lua "$P/nsfix.lua" $f $S/$n.new) || die "could not fix $f"
        [ "$(stat -c %s $S/$n.new)" = "$(stat -c %s $f)" ] || { rm -f $S/$n.new; die "fixed $f has the wrong size"; }
        put $S/$n.new $f; rm -f $S/$n.new
        say "   $f: $c names put back (original: $B/webapp/$n)"
    done
    webapp_renamed && die "the engine still has renamed names"
    mans=$(webapp_manifests)
    if [ -n "$mans" ]; then
        [ -f $B/webapp/manifests.tar ] || echo "$mans" | tar cf $B/webapp/manifests.tar -T - 2>/dev/null
        echo "$mans" | while read -r m; do sed -i 's#kindle\.xx\.invalid/\(apis\|ns/\)#kindle.amazon.com/\1#g' "$m"; done
        say "   $(echo "$mans" | wc -l) app manifests switched to match (originals: $B/webapp/manifests.tar)"
    fi
    say "   Web apps opened from now on get their kindle.* functions again."
    CHANGED=1
}

# state_keys SECTION: that section's settings as key=value lines, read back from the Kindle itself (not from the
# answers given). --state prints every section; --apply with KT4P_MARKERS=1 (the app) prints each section as
# "KT4P_APPLIED key=value" lines once its step has finished, so the app's copy of the settings follows what is
# actually installed, one step at a time.
SECTIONS="home metrics framework services dark koreader"
yn() { if "$@"; then echo y; else echo n; fi; }
state_keys() {
    case $1 in
    home)
        st=$(home_state)
        case $st in unknown|overlay) echo "home_ok=0"; echo "home=n" ;;
            stock) echo "home_ok=1"; echo "home=n"; echo "bar=y"; echo "library=y"; echo "store=y" ;;
            *) echo "home_ok=1"; echo "home=y"
               echo "library=$(home_bit $st 1)"; echo "bar=$(home_bit $st 2)"; echo "store=$(home_bit $st 3)" ;;
        esac
        hidden=""; case $st in unknown|overlay|stock) ;; *) hidden=" $(menu_hidden $HOME_F $st)" ;; esac
        for k in $MENU_KEYS; do case "$hidden " in *" $k "*) echo "$k=y" ;; *) echo "$k=n" ;; esac; done ;;
    metrics)
        st=$(metrics_state); echo "metrics_ok=$( [ $st = unknown ] && echo 0 || echo 1)"; echo "metrics=$( [ $st = on ] && echo y || echo n)" ;;
    framework)
        if [ "$(framework_state)" = on ]; then echo "framework_ok=1"; echo "framework=y"
        else echo "framework_ok=$(framework_compatible && echo 1 || echo 0)"; echo "framework=n"; fi
        echo "trim=$(yn [ -s $FWK/exclude-services ])" ;;
    services)
        echo "goodreads=$(hosts_has goodreads && echo n || echo y)"
        echo "audible=$(hosts_has audible && echo n || echo y)" ;;
    dark)
        m=$(md5 $DM_F)
        if [ "$m" = $DM_NEW ] || [ -f $DM_CONF ]; then echo "darkfix_ok=1"; echo "darkfix=y"
        elif [ "$m" = $DM_STOCK ]; then echo "darkfix_ok=1"; echo "darkfix=n"
        else echo "darkfix_ok=0"; echo "darkfix=n"; fi
        echo "dark=$(yn dark_on)" ;;
    koreader)
        echo "koreader=$(yn [ -d /mnt/us/koreader/plugins ])"
        echo "kofix=$(yn kofix_on)"
        echo "koplugin=$(yn [ -d $KO_DIR ])"
        echo "konight=$(yn [ -f $KO_NIGHT ])"
        echo "koboot=$(yn [ -f $KOB_CONF ])"
        echo "koboot_conflict=$( [ ! -f $KOB_CONF ] && [ -f /etc/upstart/kor.conf ] && echo 1 || echo 0)" ;;
    esac
}
home_bit() { [ "$(echo $1 | cut -c$2)" = 1 ] && echo y || echo n; }
applied() { [ $MODE = apply ] && [ "$KT4P_MARKERS" = 1 ] || return 0; state_keys $1 | sed 's/^/KT4P_APPLIED /'; }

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
    echo "Goodreads:          $(hosts_has goodreads && echo blocked || echo allowed)"
    echo "Audible:            $(hosts_has audible && echo blocked || echo allowed)"
    m=$(md5 $DM_F); echo "Dark mode:          $(dark_on && echo on || echo off) (fix $( [ "$m" = $DM_NEW ] && echo installed || { [ "$m" = $DM_STOCK ] && echo "not installed" || echo "unknown: library changed by something else"; }))"
    echo "Framework patch:    $( [ $(framework_state) = on ] && echo "installed$( [ -s $FWK/exclude-services ] && echo ", services trimmed")$( grep -q " $FW_JAR " /proc/mounts && echo ", loaded")" || echo "not installed")"
    if [ -d /mnt/us/koreader/plugins ]; then
        echo "KOReader fixes:     $(kofix_on && echo installed || echo "not installed")"
        echo "KOReader plugin:    $( [ -d $KO_DIR ] && echo installed || echo "not installed")"
        echo "KOReader Night mode: $( [ -f $KO_NIGHT ] && echo "follows KOReader's own setting" || echo stock)"
        echo "Start-up:           $( [ -f $KOB_CONF ] && echo "straight into KOReader$( [ -f $KOB_FLAG ] || echo " (flag missing: stock this time)")" || echo "stock Kindle interface")"
    fi
    echo "Web-app functions:  $( webapp_renamed && echo "names renamed by a host-blanking tool (run the installer to repair)" || echo ok)"
    exit 0
fi

if [ $MODE = state ]; then
    echo "version=$VERSION"
    for sec in $SECTIONS; do state_keys $sec; done
    echo "free_mb=$(( $(df -k /mnt/us 2>/dev/null | awk 'NR == 2 { print $4 }') / 1024 ))"
    exit 0
fi

say ""
say "=== kt4-patches $VERSION, $(date '+%F %T') ($MODE) ==="
[ $MODE = remove ] && say "Putting everything back to stock."
[ $MODE = ask ] && say "Press Enter to take the answer in capitals."
snapshot
home_menu;      applied home
metrics_menu;   applied metrics
framework_menu; applied framework
services_menu;  applied services
darkmode_menu;  applied dark
koreader_menu;  applied koreader
webapp_repair
rootro
say ""
[ $MODE = apply ] && echo "KT4P_RESULT changed=$CHANGED restart=$RESTART"
if [ $CHANGED = 0 ]; then
    say "Nothing changed."
else
    say "Done. Backups of the stock files: $B. Log: $LOG"
    if [ $RESTART = 1 ]; then
        say "Some changes take effect after a restart."
        grep " / " /proc/mounts | grep -q " rw," && say "(The system partition stays writable until then, because running programs still use the old files. That is normal.)"
        if [ $MODE = ask ] && ask restart n n "Restart the Kindle now?"; then say "Restarting..."; sync; reboot; fi
    fi
fi
exit 0
