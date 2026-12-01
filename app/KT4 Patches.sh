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

# The Kindle keeps a closed app's page in the background and would show that old page again, with the previous
# session's secret (so it couldn't talk to the new server). Close it first, so every start is a fresh page.
app_pid() { for p in $(pidof mesquite); do grep -q "$APP_ID" /proc/$p/cmdline 2>/dev/null && echo $p; done; }
if [ -n "$(app_pid)" ]; then
    lipc-set-prop com.lab126.appmgrd stop app://$APP_ID >/dev/null 2>&1
    n=0; while [ -n "$(app_pid)" ] && [ $n -lt 20 ]; do sleep 0.5; n=$((n + 1)); done
    p=$(app_pid); [ -n "$p" ] && { kill $p; sleep 1; }
fi
# (shipped without ".sh": the Library lists every .sh file under documents/ as an item)
for f in appd http installer; do
    d=$f; [ $f = installer ] || d=$f.sh
    cp "$SRC/$f" "$A/$d.new" && chmod 755 "$A/$d.new" && mv -f "$A/$d.new" "$A/$d" || exit 1
done
rm -f "$SRC/appd.sh" "$SRC/http.sh"   # from version 1.0.0 before this fix

# stop a server from an earlier start
if [ -f $A/server.pid ]; then kill "$(cat $A/server.pid)" 2>/dev/null; rm -f $A/server.pid; fi
[ -f $A/watchdog.pid ] && { kill "$(cat $A/watchdog.pid)" 2>/dev/null; rm -f $A/watchdog.pid; }

# a new secret for this session (32 hex characters)
SECRET=$(head -c 32 /dev/urandom | md5sum | cut -c1-32)
( umask 077; echo "$SECRET" > $A/secret )

# start the server on the first free port
PORT=""
for p in 47811 47812 47813 47814 47815; do
    setsid tcpsvd -c 4 -l 0 127.0.0.1 $p sh $A/http.sh </dev/null >/dev/null 2>&1 &
    pid=$!
    sleep 1
    if kill -0 $pid 2>/dev/null; then PORT=$p; echo $pid > $A/server.pid; break; fi
done
[ -n "$PORT" ] || exit 1
# stop it after 2 hours (a running build is a separate process and keeps going)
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

nohup lipc-set-prop com.lab126.appmgrd start app://$APP_ID >/dev/null 2>&1 &
exit 0
