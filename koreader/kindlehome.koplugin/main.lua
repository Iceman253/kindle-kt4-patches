--[[--
Kindle-style home screen plugin (written by Claude, an AI). See kindlehome_view.lua.
Turn it off with the ⋮ menu ("Classic view") or the file browser menu ("Kindle-style home screen").
--]]
local FileChooser = require("ui/widget/filechooser")
local FileManager = require("apps/filemanager/filemanager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")
local HomeView = require("kindlehome_view")

local KindleHome = WidgetContainer:extend{
    name = "kindlehome",
    is_doc_only = false,
}

local function enabled()
    return G_reader_settings:nilOrTrue("kindlehome_enabled")
end

-- Cached metadata for the title/authors/series/keywords sorts (fastprops.lua): going back from a book to the
-- library no longer opens every uncached book just to read its series.
pcall(function()
    require("fastprops").install(function() return G_reader_settings:nilOrTrue("kindlehome_fast_sort") end)
end)

local function detachOld(fm)
    local old = rawget(fm, "kindlehome_view")
    if old then
        old:detach()
        fm.kindlehome_view = nil
    end
end

local function attach(fm, plugin)
    local fc = fm.file_chooser
    local view = HomeView:new{ fm = fm, fc = fc, plugin = plugin }
    fm.kindlehome_view = view
    fm[1] = view
    -- the FileChooser stays the source of truth for the folder contents; it just never draws
    fc.updateItems = function()
        view:onItemsChanged()
    end
    view:onItemsChanged()
end

local function setupLayoutWithHome(fm, plugin)
    detachOld(fm)
    if not enabled() then
        return FileManager.setupLayout(fm)
    end
    -- Build the stock layout, but stop the hidden file list from rendering (Project: Title would
    -- otherwise decode a page of covers that nobody sees).
    local orig_update = FileChooser.updateItems
    local set_perpage = rawget(FileChooser, "perpage") == nil
    FileChooser.updateItems = function() end
    if set_perpage then FileChooser.perpage = 1 end
    local ok, err = pcall(FileManager.setupLayout, fm)
    FileChooser.updateItems = orig_update
    if set_perpage then FileChooser.perpage = nil end
    if not ok then
        logger.warn("kindlehome: stock layout failed with drawing skipped, building it normally:", err)
        FileManager.setupLayout(fm)
    end
    local ok2, err2 = pcall(attach, fm, plugin)
    if not ok2 then
        logger.err("kindlehome: could not attach the home view, using the stock one:", err2)
        detachOld(fm)
        if fm.file_chooser then
            fm.file_chooser.updateItems = nil
        end
        FileManager.setupLayout(fm)
    end
end

function KindleHome:init()
    -- file browser only (the reader has a document)
    if not self.ui or self.ui.document or not self.ui.onShowPlusMenu then return end
    self.main_menu = self.ui.menu
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
    local plugin = self
    -- Plugins are created before the file browser builds its layout; hook that step on this instance
    -- (FileManager:reinit() calls it again, so the home view survives rotation and display changes).
    self.ui.setupLayout = function(fm)
        setupLayoutWithHome(fm, plugin)
    end
end

function KindleHome:setEnabled(on)
    G_reader_settings:saveSetting("kindlehome_enabled", on and true or false)
    UIManager:nextTick(function()
        local fm = FileManager.instance
        if fm then fm:reinit() end
    end)
end

function KindleHome:addToMainMenu(menu_items)
    menu_items.kindlehome = {
        text = _("Kindle-style home screen"),
        sorting_hint = "filebrowser_settings",
        checked_func = enabled,
        callback = function(touchmenu_instance)
            if touchmenu_instance then touchmenu_instance:closeMenu() end
            self:setEnabled(not enabled())
        end,
    }
end

return KindleHome
