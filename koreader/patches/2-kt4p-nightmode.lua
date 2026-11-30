-- KOReader user patch (kt4-patches, written by Claude): KOReader follows its own Night mode setting.
--
-- On this Kindle, KOReader's Night mode and the Kindle's own dark mode use the same hardware switch (the
-- framebuffer's "inverted grayscale" flag). KOReader only sets the flag when its Night mode is on and never clears
-- it, so with the Kindle in dark mode KOReader came up dark even when its Night mode was off; and on exit the
-- Kindle interface could come back in KOReader's mode instead of its own.
--   start: the flag is set to KOReader's Night mode setting (in direct boot, once the boot progress bar is gone);
--   exit:  the flag is set back to the Kindle's own dark/light setting (winmgr.colorinverse.pref).
local Device = require("device")
if not Device:isKindle() or not Device:canHWInvert() then return end
local logger = require("logger")
local Screen = Device.screen

local function kindle_dark()
    local p = io.popen("get-dynconf-value winmgr.colorinverse.pref 2>/dev/null")
    if not p then return false end
    local v = p:read("*l")
    p:close()
    return v == "Y8INV"
end

local function set_hw(dark, why)
    local ok, err = pcall(Screen.setHWNightmode, Screen, dark)
    if ok then
        logger.info("kt4p-nightmode:", why, dark and "dark" or "light")
    else
        logger.warn("kt4p-nightmode: could not set the screen mode:", err)
    end
end

local want = G_reader_settings:isTrue("night_mode")
if os.getenv("KT4P_KOBOOT") == "1" then
    -- Direct boot: the firmware's boot progress bar is still on screen. Switching now would flip the bar, so wait
    -- until 2-kt4p-bootsplash.lua has stopped it (after 1 s); its full refresh (after 2.5 s) then shows KOReader in
    -- the right mode in one go.
    local UIManager = require("ui/uimanager")
    UIManager:scheduleIn(1.5, function() set_hw(want, "KOReader's Night mode setting (after the boot bar):") end)
else
    set_hw(want, "KOReader's Night mode setting:")
end

local orig_exit = Device.exit
Device.exit = function(self, ...)
    set_hw(kindle_dark(), "back to the Kindle's setting:")
    return orig_exit(self, ...)
end
