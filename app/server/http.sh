#!/bin/sh
# http.sh (kt4-patches, written by Claude) - one request to the KT4 Patches app's local server. Run by busybox tcpsvd
# (started by "KT4 Patches.sh", listening on 127.0.0.1 only) with the connection on stdin/stdout, as root.
#
#   GET /state?s=SECRET&t=TOKEN              -> kt4State({...})        current settings
#   GET /build?s=SECRET&t=TOKEN&a=KEY.y,...  -> kt4Started("TOKEN")    starts a build (appd.sh) in the background
#   GET /progress?s=SECRET&t=TOKEN           -> kt4Progress({...})     the running/last build
#   GET /quit?s=SECRET&t=TOKEN               -> stops the server
# Every request needs the secret the launcher wrote for the app (other web pages can't know it). Answers are
# JavaScript for a <script> tag, so no cross-origin access is allowed or needed. Nothing from the request reaches a
# shell command unchecked: every value must match a fixed pattern first.
set -f   # no filename expansion of anything from the request
A=/var/local/kt4-patches/app

reply() {   # reply STATUS BODY
    printf 'HTTP/1.0 %s\r\nContent-Type: application/javascript; charset=utf-8\r\nContent-Length: %d\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n%s' \
        "$1" "$(printf '%s' "$2" | wc -c)" "$2"
    exit 0
}

read -r line || exit 0
# read the rest of the request (closing with unread data would reset the connection)
n=0
while read -r h; do
    h=$(printf '%s' "$h" | tr -d '\r'); [ -z "$h" ] && break
    n=$((n + 1)); [ $n -gt 60 ] && exit 0
done
set -- $line
[ "$1" = GET ] || reply "405 Method Not Allowed" ""
path=${2%%\?*}; query=""
case "$2" in *\?*) query=${2#*\?} ;; esac
case "$query" in *[!A-Za-z0-9=\&.,_]*) reply "400 Bad Request" "" ;; esac

s=""; t=""; a=""
IFS='&'
for kv in $query; do
    case "$kv" in
        s=*) s=${kv#s=} ;;
        t=*) t=${kv#t=} ;;
        a=*) a=${kv#a=} ;;
    esac
done
unset IFS
secret=$(cat $A/secret 2>/dev/null)
case "$secret" in ????????????????????????????????) ;; *) reply "403 Forbidden" "" ;; esac
# a page left over from an earlier session has an old secret: tell it, so it reloads and gets the new one
[ "$s" = "$secret" ] || reply "403 Forbidden" "kt4Denied();"
case "$t" in ""|*[!0-9]*) reply "400 Bad Request" "" ;; esac

case "$path" in
/state)
    reply "200 OK" "$(sh $A/appd.sh state "$t")" ;;
/build)
    args=""
    IFS=','
    for kv in $a; do
        case "$kv" in
            home.[yn]|bar.[yn]|library.[yn]|store.[yn]|metrics.[yn]|framework.[yn]|trim.[yn]|goodreads.[yn]|audible.[yn]|\
            darkfix.[yn]|dark.[yn]|koplugin.[yn]|konight.[yn]|koboot.[yn]|kofix.[yn]|\
            menu_lists.[yn]|menu_goodreads.[yn]|menu_kids.[yn]|menu_browser.[yn]|menu_household.[yn]|\
            menu_settings.[yn]|menu_legal.[yn]|menu_collection.[yn]) args="$args ${kv%.*}=${kv#*.}" ;;
            *) unset IFS; reply "400 Bad Request" "" ;;
        esac
    done
    unset IFS
    [ -d /tmp/kt4p-app.lock ] && reply "200 OK" "kt4Started(\"busy\");"
    setsid sh $A/appd.sh build "$t" $args </dev/null >/dev/null 2>&1 &
    reply "200 OK" "kt4Started(\"$t\");" ;;
/progress)
    if [ -s $A/progress.js ]; then reply "200 OK" "$(cat $A/progress.js)"; else reply "200 OK" "kt4Progress(null);"; fi ;;
/quit)
    printf 'HTTP/1.0 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n'
    [ -f $A/server.pid ] && kill "$(cat $A/server.pid)" 2>/dev/null
    exit 0 ;;
*)
    reply "404 Not Found" "" ;;
esac
