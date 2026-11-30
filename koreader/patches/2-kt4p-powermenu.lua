-- KOReader user patch (kt4-patches, written by Claude): hold the power button for the stock Kindle power dialog.
--   Hold ~2 s   ->  "Power" dialog: CANCEL / RESTART / SCREEN OFF (copied from the firmware's own alert)
--   Short press ->  sleep / wake, handled by powerd as before
-- The dialog is a pixel copy of pillow's shutdownAlert (/usr/share/webkit-1.0/pillow simple_alert_config.js,
-- strings/simple_alert_strings.js) as the firmware actually draws it here: see "the dialog" below.
-- powerd sleeps on the button's *release*, so while the dialog is up we set powerd's preventScreenSaver
-- ("Prevent screen saver set. Ignoring power button") and clear it once the dialog is gone and the button is up.
-- The power key arrives on /dev/input/event1 (bd71827-power) as EV_KEY 116.
-- Lives in koreader/patches/, which KOReader updates never touch.
local Device = require("device")
if not Device:isKindle() then return end

local Blitbuffer = require("ffi/blitbuffer")
local Event = require("ui/event")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local Input = require("device/input")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local Screen = Device.screen

local KEY_POWER = 116
local HOLD_SECONDS = 2
local SAFETY_SECONDS = 60 -- never leave powerd's power button disabled longer than this

-- pillow's English strings (normal size table)
local STR = {
    title = "Power",
    text = "Please select from the following options:",
    cancel = "CANCEL",
    restart = "RESTART",
    screen_off = "SCREEN OFF",
}

local held = false              -- button currently down
local close_on_release = false  -- a press that started while the dialog was open
local dialog = nil
local prevent_on = false

local function setPrevent(on)
    if prevent_on == on then return end
    prevent_on = on
    local v = on and 1 or 0
    local lh = Device.powerd and Device.powerd.lipc_handle
    local ok = lh and pcall(lh.set_int_property, lh, "com.lab126.powerd", "preventScreenSaver", v)
    if not ok then
        os.execute("lipc-set-prop com.lab126.powerd preventScreenSaver " .. v .. " >/dev/null 2>&1")
    end
    logger.info("kt4p-powermenu: preventScreenSaver", v)
end

-- clear the flag once the dialog is closed *and* the button is up (+1 s so powerd has seen the release)
local function releaseLater()
    if dialog or held then return end
    setPrevent(false)
end
local function scheduleRelease()
    UIManager:unschedule(releaseLater)
    UIManager:scheduleIn(1, releaseLater)
end

local function saveEverything()
    pcall(function() UIManager:broadcastEvent(Event:new("FlushSettings")) end) -- open book: position, settings
    pcall(function() G_reader_settings:flush() end)
end

local function restart()
    UIManager:show(InfoMessage:new{ text = "Restarting…", dismissable = false })
    UIManager:forceRePaint()
    saveEverything()
    os.execute("touch /tmp/kt4p-koboot-shutdown") -- koboot.sh: don't start the stock UI on the way down
    UIManager:scheduleIn(1, function()
        logger.info("kt4p-powermenu: reboot")
        os.execute("sync; (reboot) >/dev/null 2>&1 &")
    end)
end

local function screenOff()
    -- same as a short press: powerd puts the Kindle to sleep and KOReader shows its screensaver
    UIManager:unschedule(releaseLater)
    setPrevent(false)
    UIManager:scheduleIn(0.3, function()
        local lh = Device.powerd and Device.powerd.lipc_handle
        local ok = lh and pcall(lh.set_int_property, lh, "com.lab126.powerd", "powerButton", 1)
        if not ok then os.execute("lipc-set-prop com.lab126.powerd powerButton 1 >/dev/null 2>&1") end
    end)
end

---------------------------------------------------------------- the dialog
-- Pixel copy of the firmware dialog as pillow draws it on this Kindle (captured from the framebuffer,
-- kpp/shots/real-power-dialog.png): 507x228 box centred on the 600x800 screen, 3 px black border with ~8 px
-- rounded corners; "Power" Amazon Ember Medium 26 px, baseline 62 px below the box top, text starting 30 px in;
-- the prompt in Ember Regular 21 px, baseline +109; one row of right-aligned buttons, Ember Regular 20 px,
-- baseline +185, each 61 px tall with 20 px side padding and 7 px between buttons, the last one ending 29 px
-- inside the border (CSS 216pt dialog, 12pt/8.64pt paddings at the panel's 167 dpi). Tapped buttons invert (XOR).
local BOX_W, BOX_H, BORDER, RADIUS = 507, 228, 3, 8
local PAD_X = 27                       -- text inset inside the border (measured)
local BTN_RIGHT = 29                   -- button row inset from the right border (measured)
local TITLE_BASE, TEXT_BASE, BTN_BASE = 62, 109, 185
local BTN_TOP, BTN_H, BTN_PAD, BTN_GAP = 146, 61, 20, 7

-- The firmware's fonts live in /usr/java/lib/fonts and KOReader blacklists Ember Medium there, so load them by
-- path: Font:getFace() prefixes "./fonts/", hence the walk up to /. Fall back to KOReader's UI font.
local function face(file, px)
    -- Font:getFace() scales the size by DPI; find the size argument that gives exactly `px` pixels
    local arg = px
    for _ = 1, 8 do
        local got = Screen:scaleBySize(arg)
        if got == px then break end
        arg = arg * px / math.max(got, 1)
    end
    return Font:getFace("../../../../usr/java/lib/fonts/" .. file, arg)
        or Font:getFace(file, arg)
        or Font:getFace("cfont", arg)
end

local PowerAlert = InputContainer:extend{ modal = true }

function PowerAlert:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.box = Geom:new{ x = math.floor((sw - BOX_W) / 2), y = math.floor((sh - BOX_H) / 2), w = BOX_W, h = BOX_H }
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.title = TextWidget:new{ text = STR.title, face = face("Amazon-Ember-Medium.ttf", 26) }
    self.text = TextWidget:new{ text = STR.text, face = face("Amazon-Ember-Regular.ttf", 21) }
    local bf = face("Amazon-Ember-Regular.ttf", 20)
    self.buttons = {
        { text = STR.cancel, action = function() end },
        { text = STR.restart, action = restart },
        { text = STR.screen_off, action = screenOff },
    }
    -- right-aligned row: lay out from the right edge
    local right = self.box.x + BOX_W - BORDER - BTN_RIGHT
    for i = #self.buttons, 1, -1 do
        local b = self.buttons[i]
        b.label = TextWidget:new{ text = b.text, face = bf }
        b.label_xor = TextWidget:new{ text = b.text, face = bf, fgcolor = Blitbuffer.COLOR_WHITE }
        local w = b.label:getSize().w + 2 * BTN_PAD
        b.rect = Geom:new{ x = right - w, y = self.box.y + BTN_TOP, w = w, h = BTN_H }
        right = right - w - BTN_GAP
    end
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = sw, h = sh } } },
    }
end

function PowerAlert:getSize() return self.dimen end

local function atBaseline(widget, bb, x, base_y)
    widget:paintTo(bb, x, base_y - widget:getBaseline())
end

function PowerAlert:paintTo(bb, x, y)
    local ok, err = pcall(function()
        local b = self.box
        bb:paintRoundedRect(b.x, b.y, b.w, b.h, Blitbuffer.COLOR_WHITE, RADIUS)
        bb:paintBorder(b.x, b.y, b.w, b.h, BORDER, Blitbuffer.COLOR_BLACK, RADIUS)
        local tx = b.x + BORDER + PAD_X
        atBaseline(self.title, bb, tx, b.y + TITLE_BASE)
        atBaseline(self.text, bb, tx, b.y + TEXT_BASE)
        for i, btn in ipairs(self.buttons) do
            local lbl = btn.label
            if self.pressed == i then
                bb:paintRoundedRect(btn.rect.x, btn.rect.y, btn.rect.w, btn.rect.h, Blitbuffer.COLOR_BLACK, 2)
                lbl = btn.label_xor
            end
            atBaseline(lbl, bb, btn.rect.x + BTN_PAD, b.y + BTN_BASE)
        end
    end)
    if not ok and not self.paint_failed then
        self.paint_failed = true
        logger.warn("kt4p-powermenu: paint failed:", err)
        UIManager:nextTick(function() UIManager:close(self) end)
    end
end

function PowerAlert:onTap(_, ges)
    if self.busy then return true end
    for i, b in ipairs(self.buttons) do
        if ges.pos:intersectWith(b.rect) then
            self.busy = true
            self.pressed = i -- XOR highlight, like pillow's buttons
            UIManager:setDirty(self, function() return "fast", b.rect end)
            UIManager:scheduleIn(0.2, function()
                UIManager:close(self)
                b.action()
            end)
            return true
        end
    end
    return true -- modal: taps outside the dialog do nothing, as on the stock firmware
end

function PowerAlert:onShow()
    UIManager:setDirty(self, function() return "ui", self.box end)
end

function PowerAlert:onCloseWidget()
    for _, b in ipairs(self.buttons) do
        b.label:free(); b.label_xor:free()
    end
    self.title:free(); self.text:free()
    local d = self.box
    UIManager:setDirty(nil, function() return "ui", d end)
end

package.loaded["kt4p_powermenu"] = { PowerAlert = PowerAlert } -- for off-screen render tests

---------------------------------------------------------------- power key
local function safety()
    if dialog then UIManager:close(dialog) end
    held = false
    setPrevent(false)
end

local function showDialog()
    if dialog then return end
    local ok, w = pcall(PowerAlert.new, PowerAlert, {})
    if not ok then
        logger.warn("kt4p-powermenu: could not build the dialog:", w)
        return -- prevent stays off, so the release just sleeps as usual
    end
    setPrevent(true)
    UIManager:unschedule(safety)
    UIManager:scheduleIn(SAFETY_SECONDS, safety)
    dialog = w
    local orig_close = dialog.onCloseWidget
    dialog.onCloseWidget = function(w, ...)
        dialog = nil
        UIManager:unschedule(safety)
        if prevent_on then scheduleRelease() end
        return orig_close(w, ...)
    end
    UIManager:show(dialog)
end

local function onHoldTimer()
    if held and not Device.screen_saver_mode then showDialog() end
end

local function onPowerKey(value)
    if value == 1 then
        held = true
        if dialog then
            close_on_release = true
        else
            UIManager:unschedule(onHoldTimer)
            UIManager:scheduleIn(HOLD_SECONDS, onHoldTimer)
        end
    elseif value == 0 then
        held = false
        UIManager:unschedule(onHoldTimer)
        if close_on_release and dialog then UIManager:close(dialog) end -- short press while open = cancel
        close_on_release = false
        if prevent_on then scheduleRelease() end
    end
end

-- see the power key too (KOReader doesn't open it on Kindles; powerd still gets it, evdev isn't exclusive)
local opened = pcall(function() Device.input:open("/dev/input/event1", "power") end)
if not opened then
    logger.warn("kt4p-powermenu: could not open /dev/input/event1")
    return
end

-- a previous KOReader that died with the dialog open may have left powerd ignoring the power button
prevent_on = true
setPrevent(false)

local orig = Input.handleKeyBoardEv
Input.handleKeyBoardEv = function(self, ev)
    if ev.code == KEY_POWER then
        local ok, err = pcall(onPowerKey, ev.value)
        if not ok then logger.warn("kt4p-powermenu:", err) end
        return -- never let it reach KOReader's own key handling
    end
    return orig(self, ev)
end
logger.info("kt4p-powermenu: hold the power button for the power dialog")
