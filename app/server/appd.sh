#!/bin/sh
# appd.sh (kt4-patches, written by Claude) - does the work for the KT4 Patches app, as root (run by http.sh):
#   appd.sh state TOKEN                 prints kt4State({...}): the current settings
#   appd.sh build TOKEN KEY=y|n ...     downloads the latest installer (or uses the one that came with the app), then
#                                       backs up + applies the answers (install.sh --apply); progress goes to
#                                       $A/progress.js; restarts the Kindle at the end if a change needs it
A=/var/local/kt4-patches/app
URL=https://github.com/Iceman253/kindle-kt4-patches/releases/latest/download/kt4-patches.sh
LOCK=/tmp/kt4p-app.lock
act=$1; tok=$2
[ $# -ge 2 ] && shift 2
case "$tok" in ""|*[!0-9]*) exit 1 ;; esac

# JSON string from a line of text (control characters dropped)
jstr() { printf '"%s"' "$(printf '%s' "$1" | tr -d '\000-\037' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"; }
ver_of() { sed -n '2s/^# kt4-patches \([0-9][0-9.]*\) .*/\1/p' "$1" 2>/dev/null; }
# vge A B: version A >= version B
vge() { awk -v a="$1" -v b="$2" 'BEGIN { n = split(a, x, "."); m = split(b, y, "."); k = n > m ? n : m
    for (i = 1; i <= k; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 } exit 0 }'; }
valid() { [ -s "$1" ] && head -1 "$1" | grep -q '^#!/bin/sh' && grep -q '^__PAYLOAD__$' "$1" && [ -n "$(ver_of "$1")" ]; }
# the newest installer we have: downloaded earlier, or the one that came with the app
pick() {
    if valid $A/latest.sh && { ! valid $A/installer || vge "$(ver_of $A/latest.sh)" "$(ver_of $A/installer)"; }; then
        echo $A/latest.sh
    else
        echo $A/installer
    fi
}

# fingerprint INSTALLER - changes whenever anything the settings are read from changes: the installer itself, the
# files it patches, /etc/hosts, the upstart jobs (directory: renamed or added jobs), the framework patch, KOReader's
# plugins and patches, the direct-boot flag, dark mode, and bind mounts over the home app or kaf.jar
FP_FILES="/app/KPPMainApp/js/KPPMainApp.js.hbc /usr/lib/libmetrics.so.1.0 /usr/lib/liblab126IGL.so.1.0 /etc/hosts
 /etc/upstart /etc/upstart/framework /opt/amazon/ebook/lib/kaf.jar /var/local/kt4-patches/framework
 /var/local/kt4-patches/framework/exclude-services /var/local/kt4-patches/framework/kaf.jar /mnt/us/koreader
 /mnt/us/koreader/plugins /mnt/us/koreader/patches /mnt/us/DONT_START_FRAMEWORK"
fingerprint() {   # the installer by content: the launcher copies it afresh on every start
    { echo "$1"; md5sum < "$1"; stat -c '%n %s %Y' $FP_FILES 2>/dev/null; get-dynconf-value winmgr.colorinverse.pref 2>/dev/null
      grep -E 'KPPMainApp|kaf\.jar' /proc/mounts; } | md5sum | cut -d' ' -f1
}

# cache_check INSTALLER: drop the cached settings unless they still match the Kindle
cache_check() { [ -f $A/state.cache ] && [ "$(head -1 $A/state.cache)" != "$(fingerprint $1)" ] && rm -f $A/state.cache; }
# cache_set INSTALLER key=value: one setting changed, as the installer read it back after applying it. Only an
# existing, still-valid cache is updated (a partial one would show wrong settings for the rest).
cache_set() {
    [ -f $A/state.cache ] || return 0
    k=${2%%=*}
    { fingerprint $1; sed 1d $A/state.cache | grep -v "^$k=" ; echo "$2"; } > $A/state.cache.tmp && mv -f $A/state.cache.tmp $A/state.cache
}

case $act in
state)
    # one settings read at a time: the installer unpacks itself into the same folder on every run, so two reads at
    # once (the app asks again when an answer is slow) could delete each other's files
    SL=/tmp/kt4p-state.lock; n=0
    until mkdir $SL 2>/dev/null; do
        n=$((n + 1)); [ $n -ge 90 ] && { rmdir $SL 2>/dev/null; n=0; }   # a stale lock from a killed read
        sleep 1
    done
    trap 'rmdir $SL 2>/dev/null' EXIT
    inst=$(pick)
    src=bundled; [ $inst = $A/latest.sh ] && src=downloaded
    # don't unpack the installer while a build is using it
    # the settings are read once and kept in $A/state.cache, until the fingerprint changes (a build, the installer
    # run from a terminal, a firmware or KOReader change); free space is always measured fresh
    if [ -d $LOCK ]; then out="busy=1"
    else
        fp=$(fingerprint $inst)
        if [ -f $A/state.cache ] && [ "$(head -1 $A/state.cache)" = "$fp" ]; then
            out=$(sed 1d $A/state.cache)
        else
            out=$(sh $inst --state 2>/dev/null)
            if echo "$out" | grep -q '^version='; then
                { echo "$fp"; echo "$out"; } > $A/state.cache.tmp && mv -f $A/state.cache.tmp $A/state.cache
            fi
        fi
        out="$(echo "$out" | grep -v '^free_mb=')
free_mb=$(( $(df -k /mnt/us 2>/dev/null | awk 'NR == 2 { print $4 }') / 1024 ))"
    fi
    printf 'kt4State({"token":"%s","source":"%s","busy":"%s"' "$tok" $src "$( [ -d $LOCK ] && echo 1 || echo 0)"
    echo "$out" | grep -E '^[a-z_]+=[A-Za-z0-9._-]*$' | grep -v '^busy=' | while IFS='=' read -r k v; do printf ',"%s":"%s"' "$k" "$v"; done
    echo '});'
    ;;
build)
    mkdir $LOCK 2>/dev/null || exit 0
    trap 'rmdir $LOCK 2>/dev/null' EXIT
    LOGF=$A/build.log
    : > $LOGF
    cache_check $(pick)   # the cached settings must be right before the build changes them one by one
    # prog STAGE DONE RESULT
    prog() {
        {
            printf 'kt4Progress({"token":"%s","stage":"%s","done":%s,"result":"%s","log":[' "$tok" "$1" "$2" "$3"
            grep -v '^KT4P_RESULT' $LOGF | tail -n 60 | { f=1; while IFS= read -r l; do [ $f = 1 ] || printf ','; f=0; jstr "$l"; done; }
            echo ']});'
        } > $A/progress.js.tmp && mv -f $A/progress.js.tmp $A/progress.js
    }
    log() { echo "$*" >> $LOGF; }
    prog download 0 ""
    log "Getting the latest version from GitHub..."
    rm -f $A/dl.sh
    if curl -fsSL --connect-timeout 20 --max-time 180 -o $A/dl.sh "$URL" 2>/dev/null && valid $A/dl.sh; then
        if cmp -s $A/dl.sh $A/latest.sh; then rm -f $A/dl.sh; else mv -f $A/dl.sh $A/latest.sh; fi
        log "Downloaded version $(ver_of $A/latest.sh)."
    else
        rm -f $A/dl.sh
        log "Couldn't download it (no Wi-Fi, or no release yet). Using the version that came with the app."
    fi
    inst=$(pick)
    # a different installer may read the settings differently: then they are read afresh after the build
    [ -f $A/state.cache ] && [ "$(head -1 $A/state.cache)" != "$(fingerprint $inst)" ] && rm -f $A/state.cache
    log "Installer version $(ver_of $inst)."
    log ""
    prog install 0 ""
    # The installer reports each section's settings (KT4P_APPLIED key=value) only after that step has finished;
    # each one goes into the cache right then. Everything else goes to the log.
    rm -f $A/build.rc
    ( { KT4P_MARKERS=1 sh $inst --apply "$@" 2>&1; echo "KT4P_RC $?"; } | while IFS= read -r l; do
        case "$l" in
            "KT4P_APPLIED "*) cache_set $inst "${l#KT4P_APPLIED }" ;;
            "KT4P_RC "*) echo "${l#KT4P_RC }" > $A/build.rc ;;
            *) printf '%s\n' "$l" >> $LOGF ;;
        esac
    done ) &
    pid=$!
    while kill -0 $pid 2>/dev/null; do prog install 0 ""; sleep 2; done
    wait $pid; rc=$(cat $A/build.rc 2>/dev/null); rc=${rc:-1}
    res=$(sed -n 's/^KT4P_RESULT //p' $LOGF | tail -1)
    case "$rc:$res" in
        *nospace*) prog done 1 nospace ;;
        0:*restart=1*)
            prog restart 1 restart
            sleep 12; sync; reboot ;;
        0:*changed=0*) prog done 1 nochange ;;
        0:*) prog done 1 ok ;;
        *) rm -f $A/state.cache; prog done 1 error ;;   # read everything afresh after a failed build
    esac
    ;;
esac
exit 0
