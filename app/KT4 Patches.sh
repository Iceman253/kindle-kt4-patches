#!/bin/sh
# Name: KT4 Patches
# Author: Iceman253 (written by Claude)
# DontUseFBInk
#
# Opens the KT4 Patches app (github.com/Iceman253/kindle-kt4-patches). Tap it in the Library; the jailbreak runs
# it as root. It copies the app from documents/kt4patches, registers it with the Kindle, starts the app's local
# server and opens the app.
# The server (busybox tcpsvd + http.sh) listens on 127.0.0.1 only, answers only requests carrying a random secret
# made here for this session (only the app's own folder has it), takes nothing but "read settings", "build these
# Yes/No answers" and "progress", and stops after 2 hours.
SRC=/mnt/us/documents/kt4patches
APP_ID=com.iceman253.kt4patches
WEB=/var/local/mesquite/kt4patches
A=/var/local/kt4-patches/app
DB=/var/local/appreg.db

[ -d $SRC/web ] || exit 1
mkdir -p $A || exit 1

# The Kindle keeps a closed app's page in the background and shows that page again. It must not be closed here:
# closing it makes the Kindle go back to the Library at the same moment as this opens the app, and the Library wins
# (the app then hangs on "Opening"). The page itself starts over on page 1 whenever it is shown, and fetches the new
# session.js when the server refuses its old secret.
# (shipped without ".sh": the Library lists every .sh file under documents/ as an item)
for f in appd http installer; do
    d=$f; [ $f = installer ] || d=$f.sh
    cp "$SRC/$f" "$A/$d.new" && chmod 755 "$A/$d.new" && mv -f "$A/$d.new" "$A/$d" || exit 1
done
rm -f "$SRC/appd.sh" "$SRC/http.sh"   # from version 1.0.0 before this fix

# One session (port + secret) for as long as the app's page lives. The Kindle keeps a closed app's page and shows
# that same page when the app is opened again, so a page must never be left with an old secret or port: a new secret
# only when no page of the app is running, and a stopped server is started again on the same port.
page_alive() { for p in $(pidof mesquite); do grep -q "$APP_ID" /proc/$p/cmdline 2>/dev/null && return 0; done; return 1; }
SECRET=$(cat $A/secret 2>/dev/null)
OLDPORT=$(sed -n 's/^var KT4_PORT = \([0-9]*\),.*/\1/p' $WEB/session.js 2>/dev/null)
case "$SECRET" in ????????????????????????????????) page_alive || SECRET="" ;; *) SECRET="" ;; esac
if [ -z "$SECRET" ]; then
    SECRET=$(head -c 32 /dev/urandom | md5sum | cut -c1-32)   # 32 hex characters
    ( umask 077; echo "$SECRET" > $A/secret )
fi

# the server from an earlier start keeps running if it still is; otherwise start it (on the same port if possible)
PORT=""
sp=$(cat $A/server.pid 2>/dev/null)
if [ -n "$OLDPORT" ] && [ -n "$sp" ] && grep -q tcpsvd /proc/$sp/cmdline 2>/dev/null; then
    PORT=$OLDPORT
else
    [ -n "$sp" ] && kill "$sp" 2>/dev/null; rm -f $A/server.pid
    for p in $OLDPORT 47811 47812 47813 47814 47815; do
        setsid tcpsvd -c 4 -l 0 127.0.0.1 $p sh $A/http.sh </dev/null >/dev/null 2>&1 &
        pid=$!
        sleep 1
        if kill -0 $pid 2>/dev/null; then PORT=$p; echo $pid > $A/server.pid; break; fi
    done
fi
[ -n "$PORT" ] || exit 1
# stop it 2 hours after the last start (a running build is a separate process and keeps going)
[ -f $A/watchdog.pid ] && kill "$(cat $A/watchdog.pid)" 2>/dev/null
( sleep 7200; kill "$(cat $A/server.pid 2>/dev/null)" 2>/dev/null; rm -f $A/server.pid $A/watchdog.pid ) </dev/null >/dev/null 2>&1 &
echo $! > $A/watchdog.pid

# the app, with the port and secret for this session
rm -rf $WEB.new && cp -r $SRC/web $WEB.new || exit 1
printf 'var KT4_PORT = %s, KT4_SECRET = "%s";\n' $PORT "$SECRET" > $WEB.new/session.js
rm -rf $WEB && mv $WEB.new $WEB

sqlite3 "$DB" <<EOF
INSERT OR IGNORE INTO interfaces(interface) VALUES('application');
INSERT OR IGNORE INTO handlerIds(handlerId) VALUES('$APP_ID');
INSERT OR REPLACE INTO properties(handlerId,name,value) VALUES('$APP_ID','lipcId','$APP_ID');
INSERT OR REPLACE INTO properties(handlerId,name,value) VALUES('$APP_ID','command','/usr/bin/mesquite -l $APP_ID -c file://$WEB/');
INSERT OR REPLACE INTO properties(handlerId,name,value) VALUES('$APP_ID','supportedOrientation','U');
EOF

# Open the app. The Library's script launcher makes the Kindle send a "back" up to about 2 seconds after it starts,
# which closes an app opened before then (the tile then stays on "Opening"): so wait 3 seconds, and keep watching.
(
    sleep 3
    lipc-set-prop com.lab126.appmgrd start app://$APP_ID
    # If it doesn't stay in front (a late "back" from the launcher), bring it to the front again: until it has been
    # the active app for 3 seconds in a row, at most 4 more times, within about 20 seconds. After that it is left
    # alone, so closing the app later works as usual.
    ok=0; tries=0; n=0
    while [ $ok -lt 3 ] && [ $n -lt 40 ]; do
        sleep 0.5; n=$((n + 1))
        if [ "$(lipc-get-prop com.lab126.appmgrd activeApp 2>/dev/null)" = "$APP_ID" ]; then
            [ $((n % 2)) = 0 ] && ok=$((ok + 1))
        else
            ok=0
            if [ $((n % 4)) = 0 ] && [ $tries -lt 4 ]; then
                tries=$((tries + 1)); lipc-set-prop com.lab126.appmgrd start app://$APP_ID
            fi
        fi
    done
) </dev/null >/dev/null 2>&1 &
exit 0
