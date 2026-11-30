-- KOReader user patch (kt4-patches, written by Claude): direct-boot hand-off from Amazon's boot progress bar.
-- When the Kindle boots straight into KOReader (kt4-patches koboot.sh sets KT4P_KOBOOT=1), Amazon's
-- KPP progress bar keeps running while KOReader loads. Once KOReader's first screen is up, stop the progress
-- bar, tell powerd the boot splash is gone (otherwise it ignores the power button and suspend), and repaint.
if os.getenv("KT4P_KOBOOT") ~= "1" then return end
local UIManager = require("ui/uimanager")
local logger = require("logger")

UIManager:scheduleIn(1, function()
    logger.info("kt4p-bootsplash: KOReader is up, stopping the boot progress bar")
    os.execute("lipc-set-prop com.lab126.bootactions stop 1 >/dev/null 2>&1; rm -f /var/local/decanter/KPP_SPLASH_STARTED")
    UIManager:scheduleIn(1.5, function()
        os.execute("lipc-send-event com.lab126.hal bootSplashCleanup >/dev/null 2>&1")
        UIManager:setDirty("all", "full")
        logger.info("kt4p-bootsplash: splash cleanup sent to powerd, full refresh")
    end)
end)
