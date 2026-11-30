-- kt4-patches KOReader patch (written by Claude, an AI): fixes KOReader freezing the Kindle when started from KUAL.
-- Started with --kual over the stock interface, koreader.sh freezes the window manager (awesome); on this firmware
-- the home app (KPPMainApp) needs it, hangs, and the Kindle shows "Application Error". This edits koreader.sh to
-- freeze KPPMainApp instead (and hide Amazon's screensaver while KOReader runs), and does it again after every
-- KOReader update, which replaces koreader.sh. If upstream changed the script it changes nothing and logs a warning.
local logger = require("logger")
local path = "./koreader.sh"
local f = io.open(path, "rb")
if not f then return end
local s = f:read("*a")
f:close()
-- KT4P_UNPATCH set (by the kt4-patches installer, when it removes this): put the original koreader.sh text back
local undo = rawget(_G, "KT4P_UNPATCH") and true or false
local patched = s:find("KPP_STOPPED", 1, true) and true or false
if patched ~= undo then return end -- already patched (or, undoing: nothing to undo)

local pairs_ = {
    { [==[
                if [ "${FROM_KUAL}" = "yes" ]; then
                    logmsg "Stopping awesome . . ."
                    killall -STOP awesome
                    AWESOME_STOPPED="yes"
                fi]==], [==[
                if [ "${FROM_KUAL}" = "yes" ]; then
                    # kt4-patches: on KPP firmware (5.16+), the home app (KPPMainApp) needs the WM; freezing awesome makes it
                    # hang and abort ("Application Error", crash counter). Freeze KPPMainApp instead, so it can't draw over us.
                    # With no Amazon framework at all (direct boot), freeze nothing: KOReader itself queries the WM.
                    if pidof KPPMainApp >/dev/null 2>&1; then
                        logmsg "Freezing KPPMainApp . . ."
                        killall -STOP KPPMainApp
                        KPP_STOPPED="yes"
                    elif pidof cvm >/dev/null 2>&1; then
                        logmsg "Stopping awesome . . ."
                        killall -STOP awesome
                        AWESOME_STOPPED="yes"
                    fi
                    # ...and unload Amazon's screensaver (blanket module) so only KOReader's is shown
                    if lipc-get-prop com.lab126.blanket load 2>/dev/null | grep -qw screensaver; then
                        lipc-set-prop com.lab126.blanket unload screensaver
                        AMZ_SS_UNLOADED="yes"
                    fi
                fi]==] },
    { [==[
export AWESOME_STOPPED="no"
]==], [==[
export AWESOME_STOPPED="no"
export KPP_STOPPED="no"
export AMZ_SS_UNLOADED="no"
]==] },
    { [==[
        if [ "${NO_SLEEP}" = "no" ] && [ "${AWESOME_STOPPED}" = "no" ]; then]==], [==[
        if [ "${NO_SLEEP}" = "no" ] && [ "${AWESOME_STOPPED}" = "no" ] && [ "${KPP_STOPPED}" = "no" ]; then]==] },
    { [==[
    if [ "${AWESOME_STOPPED}" = "yes" ]; then
        logmsg "Resuming awesome . . ."]==], [==[
    if [ "${KPP_STOPPED}" = "yes" ]; then
        logmsg "Resuming KPPMainApp . . ."
        killall -CONT KPPMainApp
    fi
    if [ "${AMZ_SS_UNLOADED}" = "yes" ]; then
        logmsg "Reloading the Amazon screensaver . . ."
        lipc-set-prop com.lab126.blanket load screensaver
    fi
    if [ "${AWESOME_STOPPED}" = "yes" ]; then
        logmsg "Resuming awesome . . ."]==] },
}

local function count(hay, needle)
    local n, i = 0, 1
    while true do
        local j = hay:find(needle, i, true)
        if not j then return n end
        n, i = n + 1, j + #needle
    end
end

for _, p in ipairs(pairs_) do
    if undo then p = { p[2], p[1] } end
    -- long strings drop the newline right after [==[, so a/b are exact
    if count(s, p[1]) ~= 1 then
        logger.warn("kt4p-koreader-sh: koreader.sh changed upstream, not re-patching (anchor missing)")
        return
    end
    local i = s:find(p[1], 1, true)
    s = s:sub(1, i - 1) .. p[2] .. s:sub(i + #p[1])
end

local tmp = path .. ".kt4p-new"
local out = io.open(tmp, "wb")
if not out then return end
out:write(s)
out:close()
os.execute("chmod 755 " .. tmp)
-- rename, never rewrite in place: the running shell still reads the old file by offset
local ok, err = os.rename(tmp, path)
if ok then
    logger.info(undo and "kt4p-koreader-sh: koreader.sh is back to the original" or "kt4p-koreader-sh: koreader.sh patched")
else
    logger.warn("kt4p-koreader-sh: rename failed:", err)
    os.remove(tmp)
end
