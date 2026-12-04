--[[--
Kindle-style home screen for KOReader's file browser (written by Claude, an AI).

Replaces the file browser's content area with a layout modelled on the Kindle Library:
status bar, "Search Kindle" bar with a more (⋮) menu, filter and sort buttons, a 3-column
cover grid (progress flags, "New" ribbons, finished checks, per-item ⋮) and a vertical
scrollbar on the right. Scrolling is vertical, by rows:
  * swipe up/down on the grid: one screen of rows
  * tap ▲/▼: one screen of rows; long-press ▲/▼: jump to the top/bottom
  * tap or drag the scrollbar track: jump straight to that position
The items come from the (hidden) FileChooser, so KOReader's own sorting, file filters,
selection mode and file dialogs all keep working. Covers come from Project: Title's
cover cache (its "bookinfomanager"), which also extracts missing covers in the background.
--]]

local Archiver = require("ffi/archiver")
local Blitbuffer = require("ffi/blitbuffer")
local BookList = require("ui/widget/booklist")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local FileManager = require("apps/filemanager/filemanager")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputText = require("ui/widget/inputtext")
local LuaSettings = require("luasettings")
local RenderImage = require("ui/renderimage")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local datetime = require("datetime")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = ffiUtil.template
local Screen = Device.screen

local ICON_DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/icons"
local FONT_REG = "Amazon-Ember-Regular.ttf"
local FONT_BOLD = "Amazon-Ember-Bold.ttf"
local CARD_GRAY = Blitbuffer.Color8(0xCC)
local LINE_GRAY = Blitbuffer.Color8(0x99)
local FLASH_EVERY = 6          -- flashing refresh every N scrolls, to clear e-ink ghosting
local COVER_CACHE_MAX = 90     -- scaled covers kept in memory (about 40 KB each)

-- State that survives the file browser being closed and reopened (e.g. around reading a book).
local scroll_mem = {}          -- folder path -> first visible row
local cover_cache = {}         -- key -> { bb = scaled cover, t = last use }
local cover_cache_n = 0
local cover_tick = 0
local extract_attempts = {}    -- file path -> number of background extraction requests

-- Search index: per book, a lowercased "haystack" of filename, title, authors, series, subjects
-- and publisher. Stored in settings/kindlehome_search.lua, keyed by path, invalidated by mtime/size.
local search_index
local function getIndex()
    if not search_index then
        search_index = LuaSettings:open(DataStorage:getSettingsDir() .. "/kindlehome_search.lua")
    end
    return search_index
end

local function xmlText(v)
    v = v:gsub("<!%[CDATA%[(.-)%]%]>", "%1"):gsub("<[^>]+>", " ")
    v = v:gsub("&#x(%x+);", function(h) return util.unicodeCodepointToUtf8(tonumber(h, 16)) end)
    v = v:gsub("&#(%d+);", function(d) return util.unicodeCodepointToUtf8(tonumber(d)) end)
    v = v:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&amp;", "&")
    return v
end

-- Metadata straight from an EPUB's package file (one streaming pass over the zip, ~15 ms per book).
local function readEpubMeta(path)
    local r = Archiver.Reader:new()
    if not r:open(path) then return end
    local opf
    for e in r:iterate() do
        if e.path:match("%.opf$") then
            opf = r:extractToMemory(e.path)
            break
        end
    end
    r:close()
    if not opf then return end
    local parts = {}
    for _, tag in ipairs({ "title", "creator", "subject", "publisher" }) do
        for v in opf:gmatch("<[%w]*:?" .. tag .. "[^>]*>(.-)</[%w]*:?" .. tag .. ">") do
            parts[#parts + 1] = xmlText(v)
        end
    end
    for meta in opf:gmatch("<meta[^>]+>") do
        if meta:find("calibre:series\"", 1, true) and not meta:find("series_index", 1, true) then
            local v = meta:match('content="([^"]*)"')
            if v then parts[#parts + 1] = xmlText(v) end
        end
    end
    for v in opf:gmatch('<meta[^>]-property="belongs%-to%-collection"[^>]*>(.-)</meta>') do
        parts[#parts + 1] = xmlText(v)
    end
    return table.concat(parts, "\n")
end

local function buildHaystack(path)
    local _, filename = util.splitFilePathName(path)
    local parts = { filename }
    local found = false
    local bim = package.loaded["bookinfomanager"]
    local ok, row = pcall(function() return bim and bim:getBookInfo(path, false) end)
    if ok and row and (row.title or row.authors) then
        for _, k in ipairs({ "title", "authors", "series", "keywords" }) do
            if row[k] then parts[#parts + 1] = tostring(row[k]) end
        end
        found = true
    end
    if not found and path:lower():match("%.k?epub$") then
        local ok2, meta = pcall(readEpubMeta, path)
        if ok2 and meta and meta ~= "" then
            parts[#parts + 1] = meta
            found = true
        end
    end
    if not found and DocSettings:hasSidecarFile(path) then
        local ok3, props = pcall(function() return DocSettings:open(path):readSetting("doc_props") end)
        if ok3 and type(props) == "table" then
            for _, k in ipairs({ "title", "authors", "series", "keywords" }) do
                if props[k] then parts[#parts + 1] = tostring(props[k]) end
            end
        end
    end
    return util.stringLower(table.concat(parts, "\n")) or ""
end

local function getBIM()
    -- Project: Title's (or Cover Browser's) cover/metadata cache, if that plugin is loaded
    return package.loaded["bookinfomanager"]
end

local face_cache = {}
local function face(bold, px)
    local key = (bold and "b" or "r") .. px
    local f = face_cache[key]
    if f == nil then
        local unit = Screen:scaleBySize(1000) / 1000 -- Font:getFace() scales sizes by this
        local size = px / unit
        f = Font:getFace(bold and FONT_BOLD or FONT_REG, size)
            or Font:getFace(bold and "smallinfofontbold" or "smallinfofont", size)
        face_cache[key] = f
    end
    return f
end

local function inRect(g, p)
    return g and p.x >= g.x and p.x < g.x + g.w and p.y >= g.y and p.y < g.y + g.h
end

local function cacheCover(key, bb)
    if cover_cache_n >= COVER_CACHE_MAX then
        local oldest_key, oldest_t
        for k, v in pairs(cover_cache) do
            if not oldest_t or v.t < oldest_t then oldest_key, oldest_t = k, v.t end
        end
        if oldest_key then
            cover_cache[oldest_key].bb:free()
            cover_cache[oldest_key] = nil
            cover_cache_n = cover_cache_n - 1
        end
    end
    cover_tick = cover_tick + 1
    cover_cache[key] = { bb = bb, t = cover_tick }
    cover_cache_n = cover_cache_n + 1
end

local HomeView = InputContainer:extend{
    name = "kindlehome_view",
    fm = nil,        -- FileManager instance
    fc = nil,        -- its (hidden) FileChooser
    plugin = nil,    -- the KindleHome plugin instance
}

function HomeView:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.items = {}
    self.info = {}
    self.row = 0
    self.query = ""
    self.icons = {}
    self.hits = {}
    self.pending = {}
    self.flash_count = 0
    self:computeLayout()
    local full = function() return self.dimen end
    self.ges_events = {
        KHTap = { GestureRange:new{ ges = "tap", range = full } },
        KHHold = { GestureRange:new{ ges = "hold", range = full } },
        KHSwipe = { GestureRange:new{ ges = "swipe", range = full } },
        KHPan = { GestureRange:new{ ges = "pan", range = full } },
        KHPanRelease = { GestureRange:new{ ges = "pan_release", range = full } },
    }
    self:updateStatus()
    self:scheduleClock()
    self:scheduleWifi()
end

function HomeView:computeLayout()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen.w, self.dimen.h = W, H
    local k = math.min(W / 600, H / 800)
    local function s(v) return math.max(1, math.floor(v * k + 0.5)) end
    self.s = s
    local L = {}
    L.status_h = s(50)
    L.search = Geom:new{ x = s(20), y = s(60), w = W - s(20) - s(70), h = s(56) }
    L.more = Geom:new{ x = W - s(64), y = s(60), w = s(60), h = s(56) }
    L.row2 = Geom:new{ x = 0, y = s(124), w = W, h = s(48) }
    L.filter = Geom:new{ x = s(8), y = L.row2.y, w = s(58), h = L.row2.h }
    L.sort = Geom:new{ x = W - s(64), y = L.row2.y, w = s(60), h = L.row2.h }
    L.mid = Geom:new{ x = s(72), y = L.row2.y, w = W - s(144), h = L.row2.h }
    L.divider_y = s(176)
    L.grid_y = L.divider_y + s(1)
    L.sb_w = s(48)
    L.sb_x = W - L.sb_w
    L.grid_x = s(32)
    L.cols = 3
    L.gap = s(17)
    L.card_w = math.floor((L.sb_x - s(12) - L.grid_x - (L.cols - 1) * L.gap) / L.cols)
    L.card_h = math.floor(L.card_w * 1.55)
    L.top_pad = s(16)
    L.row_pitch = L.card_h + s(20)
    L.page_rows = math.max(1, math.floor((H - L.grid_y - L.top_pad) / L.row_pitch))
    L.up = Geom:new{ x = L.sb_x, y = L.grid_y + s(6), w = L.sb_w, h = s(44) }
    L.down = Geom:new{ x = L.sb_x, y = H - s(50), w = L.sb_w, h = s(50) }
    local track_y = L.up.y + L.up.h + s(4)
    L.track = Geom:new{ x = L.sb_x, y = track_y, w = L.sb_w, h = L.down.y - s(6) - track_y }
    self.L = L
end

function HomeView:onSetDimensions()
    self:computeLayout()
    self:clampRow()
end

---------------------------------------------------------------------------------------------
-- Data

function HomeView:onItemsChanged()
    local fc = self.fc
    local path = fc.path
    if path ~= self.path then
        if self.path then scroll_mem[self.path] = self.row end
        self.path = path
        self.row = scroll_mem[path] or 0
        if self.query ~= "" or self.input then
            self.query = ""
            self:closeInput()
        end
    end
    self.info = {}
    self:buildItems()
    -- FileChooser asks to focus an item (e.g. the book that was just closed): make sure it shows
    if fc.itemnumber and fc.item_table and fc.item_table[fc.itemnumber] then
        local focus_path = fc.item_table[fc.itemnumber].path
        fc.itemnumber = nil
        for i, it in ipairs(self.items) do
            if it.path == focus_path then
                local r = math.floor((i - 1) / self.L.cols)
                if r < self.row or r >= self.row + self.L.page_rows then
                    self.row = r
                end
                break
            end
        end
    end
    self:clampRow()
    scroll_mem[path] = self.row
    UIManager:setDirty(self.fm, function() return "ui", self.dimen, true end)
    -- pre-build the search index for this folder once things have settled
    if not self._index_soon then
        self._index_soon = function() self:ensureIndex() end
    end
    UIManager:unschedule(self._index_soon)
    UIManager:scheduleIn(8, self._index_soon)
end

function HomeView:statusFilter()
    return G_reader_settings:readSetting("kindlehome_filter") or "all"
end

function HomeView:buildItems()
    local items = {}
    self.up_item = nil
    local q
    if self.query ~= "" then
        q = {}
        for w in (util.stringLower(self.query) or ""):gmatch("%S+") do q[#q + 1] = w end
        if #q == 0 then q = nil end
    end
    local filter = self:statusFilter()
    for _, it in ipairs(self.fc.item_table or {}) do
        if it.is_go_up then
            self.up_item = it
        elseif it.path and not it.path:match("/%.$") then
            local keep = true
            if filter ~= "all" then
                keep = it.is_file and BookList.getBookStatus(it.path) == filter
            end
            if keep and q then
                keep = self:matches(it, q)
            end
            if keep then table.insert(items, it) end
        end
    end
    self.items = items
end

function HomeView:matches(item, words)
    local hay
    if item.is_file then
        local e = getIndex():readSetting(item.path)
        hay = e and e.h
        if not hay then -- not indexed yet: filename plus whatever the cover cache knows
            local info = self:getInfo(item)
            hay = util.stringLower(table.concat({ item.text or "", info.title or "", info.authors or "" }, "\n")) or ""
        end
    else
        hay = util.stringLower(item.text or "") or ""
    end
    for _, w in ipairs(words) do
        if not hay:find(w, 1, true) then return false end
    end
    return true
end

-- Index the books of the current folder in the background (a few per UI tick, so typing stays responsive).
function HomeView:ensureIndex()
    if self.index_task then return end
    local idx = getIndex()
    local todo, present = {}, {}
    for _, it in ipairs(self.fc.item_table or {}) do
        if it.is_file and it.path then
            present[it.path] = true
            local attr = it.attr or lfs.attributes(it.path) or {}
            local e = idx:readSetting(it.path)
            if not e or e.m ~= attr.modification or e.s ~= attr.size then
                todo[#todo + 1] = { it.path, attr }
            end
        end
    end
    -- forget books that left this folder
    local prefix = (self.path or "") .. "/"
    local stale = {}
    for key in pairs(idx.data) do
        if type(key) == "string" and key:sub(1, #prefix) == prefix and not key:find("/", #prefix + 1, true) and not present[key] then
            stale[#stale + 1] = key
        end
    end
    for _, key in ipairs(stale) do idx:delSetting(key) end
    if #todo == 0 then
        if #stale > 0 then idx:flush() end
        return
    end
    self.index_total, self.index_done = #todo, 0
    self.index_task = function()
        if self.closed then return end
        local n = 0
        while self.index_done < #todo and n < 5 do
            self.index_done = self.index_done + 1
            n = n + 1
            local path, attr = todo[self.index_done][1], todo[self.index_done][2]
            local ok, hay = pcall(buildHaystack, path)
            if not ok then logger.warn("kindlehome: indexing failed for", path, hay) end
            idx:saveSetting(path, { m = attr.modification, s = attr.size, h = ok and hay or util.stringLower(path) })
        end
        if self.index_done >= #todo then
            idx:flush()
            self.index_task = nil
            if self.query ~= "" then self:applyQuery(true) end
        else
            if self.query ~= "" and self.index_done % 40 == 0 then self:applyQuery(true) end
            UIManager:scheduleIn(0.05, self.index_task)
        end
    end
    UIManager:nextTick(self.index_task)
end

function HomeView:getInfo(item)
    local info = self.info[item.path]
    if info then return info end
    info = {}
    if not item.is_file then
        info.is_dir = true
        info.name = (item.text or ""):gsub("/$", "")
        local nb = 0
        local ok, iter, dir_obj = pcall(lfs.dir, item.path)
        if ok then
            for f in iter, dir_obj do
                if f:sub(1, 1) ~= "." then
                    local p = item.path .. "/" .. f
                    local mode = lfs.attributes(p, "mode")
                    if mode == "directory" or (mode == "file" and DocumentRegistry:hasProvider(p)) then
                        nb = nb + 1
                    end
                end
            end
        end
        info.count = nb
    else
        local bi = BookList.getBookInfo(item.path)
        info.opened = bi.been_opened
        info.status = bi.been_opened and bi.status or "new"
        info.percent = bi.percent_finished
        local bim = getBIM()
        local row = bim and bim:getBookInfo(item.path, false)
        if row then
            info.title = row.title
            info.authors = row.authors
            info.has_cover = row.has_cover and not row.ignore_cover and true or false
            info.cover_w, info.cover_h = row.cover_w, row.cover_h
            info.needs_extract = not row.cover_fetched and not row.ignore_cover
        else
            info.needs_extract = bim ~= nil
        end
        local _, filename = util.splitFilePathName(item.path)
        info.display = info.title or filename:gsub("%.[^.]+$", "")
    end
    self.info[item.path] = info
    return info
end

function HomeView:getCover(path, info, maxw, maxh)
    if not info.has_cover then return end
    local key = table.concat({ path, maxw, maxh, tostring(info.cover_w), tostring(info.cover_h) }, "|")
    local c = cover_cache[key]
    if c then
        cover_tick = cover_tick + 1
        c.t = cover_tick
        return c.bb
    end
    local bim = getBIM()
    local row = bim and bim:getBookInfo(path, true)
    if not row or not row.cover_bb then return end
    local src = row.cover_bb
    local w, h = src:getWidth(), src:getHeight()
    local sc = math.min(maxw / w, maxh / h)
    local nw, nh = math.max(1, math.floor(w * sc + 0.5)), math.max(1, math.floor(h * sc + 0.5))
    local ok, scaled = pcall(RenderImage.scaleBlitBuffer, RenderImage, src, nw, nh, true)
    if not ok or not scaled then
        logger.warn("kindlehome: cover scaling failed for", path, scaled)
        return
    end
    if scaled:getType() ~= Blitbuffer.TYPE_BB8 then -- keep the cache small: covers are shown in grayscale
        local gray = Blitbuffer.new(scaled:getWidth(), scaled:getHeight(), Blitbuffer.TYPE_BB8)
        gray:blitFrom(scaled)
        scaled:free()
        scaled = gray
    end
    cacheCover(key, scaled)
    return scaled
end

function HomeView:rowsInfo()
    local n_rows = math.ceil(#self.items / self.L.cols)
    return n_rows, math.max(0, n_rows - self.L.page_rows)
end

function HomeView:clampRow()
    local max_row = select(2, self:rowsInfo())
    self.row = math.max(0, math.min(max_row, self.row or 0))
end

---------------------------------------------------------------------------------------------
-- Painting

function HomeView:icon(name, w, h)
    local key = name .. w .. "x" .. h
    local iw = self.icons[key]
    if not iw then
        iw = ImageWidget:new{ file = ICON_DIR .. "/" .. name, width = w, height = h, alpha = true, is_icon = true }
        self.icons[key] = iw
    end
    return iw
end

function HomeView:paintText(bb, text, fnt, x, y, opts)
    opts = opts or {}
    local tw = TextWidget:new{
        text = text, face = fnt, max_width = opts.max_width,
        fgcolor = opts.color or Blitbuffer.COLOR_BLACK, bold = opts.bold,
    }
    local size = tw:getSize()
    if opts.center_w then x = x + math.floor((opts.center_w - size.w) / 2) end
    if opts.right then x = x - size.w end
    if opts.center_h then y = y + math.floor((opts.center_h - size.h) / 2) end
    tw:paintTo(bb, x, y)
    tw:free()
    return size
end

function HomeView:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
    self:paintStatus(bb)
    self:paintHeader(bb)
    self:paintGrid(bb)
    self:paintScrollbar(bb)
    if next(self.pending) then
        UIManager:nextTick(function() self:requestExtraction() end)
    end
end

function HomeView:clockText()
    return datetime.secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock"))
end

function HomeView:paintStatus(bb)
    if self:asleep() then return end -- asleep: leave the bar blank (paintTo already painted it white)
    local L, s = self.L, self.s
    local W = self.dimen.w
    local f = face(false, s(17))
    self:paintText(bb, self:clockText(), f, s(16), 0, { center_h = L.status_h })
    -- pull-down handle (KOReader's menu opens with a tap or swipe down here, as before)
    local cw, ch = s(72), s(13)
    self:icon("chevron.svg", cw, ch):paintTo(bb, math.floor((W - cw) / 2), s(12))
    -- battery
    local bw, bh = s(30), s(15)
    local bx, by = W - s(16) - bw, math.floor((L.status_h - bh) / 2)
    self:icon("battery.svg", bw, bh):paintTo(bb, bx, by)
    local pct = self.batt or 0
    local ix, iy = bx + math.floor(bw * 3.5 / 32 + 0.5), by + math.floor(bh * 3.5 / 16 + 0.5)
    local iw_max, ih = math.floor(bw * 21 / 32 + 0.5), bh - 2 * math.floor(bh * 3.5 / 16 + 0.5)
    bb:paintRect(ix, iy, math.floor(iw_max * math.max(0, math.min(100, pct)) / 100 + 0.5), ih, Blitbuffer.COLOR_BLACK)
    local ps = self:paintText(bb, pct .. "%", f, bx - s(6), 0, { right = true, center_h = L.status_h })
    -- wifi
    local ww, wh = s(22), s(18)
    local ws = self.wifi_state
    self:icon(ws == "off" and "wifi_off.svg" or ("wifi_" .. (tonumber(ws) or 0) .. ".svg"), ww, wh)
        :paintTo(bb, bx - s(6) - ps.w - s(12) - ww, math.floor((L.status_h - wh) / 2))
end

function HomeView:folderName()
    local _, name = util.splitFilePathName(self.path or "")
    return name ~= "" and name or "/"
end

function HomeView:isHome()
    local home = G_reader_settings:readSetting("home_dir")
    return home and self.path and ffiUtil.realpath(home) == self.path
end

function HomeView:searchHint()
    if self:isHome() or not self.up_item then return _("Search Kindle") end
    return T(_("Search %1"), self:folderName())
end

function HomeView:paintHeader(bb)
    local L, s = self.L, self.s
    local W = self.dimen.w
    -- search bar
    local g = L.search
    bb:paintBorder(g.x, g.y, g.w, g.h, s(2), Blitbuffer.COLOR_BLACK, math.floor(g.h / 2), true)
    local isz = s(24)
    self:icon("search.svg", isz, isz):paintTo(bb, g.x + s(22), g.y + math.floor((g.h - isz) / 2))
    local tx = g.x + s(22) + isz + s(14)
    self.clear_rect = nil
    local text_w = g.x + g.w - tx - s(18)
    if self.query ~= "" or self.input then
        local csz = s(24)
        local cx = g.x + g.w - s(16) - csz
        self:icon("clear.svg", csz, csz):paintTo(bb, cx, g.y + math.floor((g.h - csz) / 2))
        self.clear_rect = Geom:new{ x = cx - s(10), y = g.y, w = csz + s(26), h = g.h }
        text_w = cx - s(10) - tx
    end
    if self.input then
        local ih = self.input:getSize().h
        self.input:paintTo(bb, tx, g.y + math.floor((g.h - ih) / 2))
    else
        local text = self.query ~= "" and self.query or self:searchHint()
        self:paintText(bb, text, face(false, s(20)), tx, g.y, { max_width = text_w, center_h = g.h })
    end
    -- more (⋮)
    local msz = s(30)
    self:icon("more.svg", msz, msz):paintTo(bb, L.more.x + math.floor((L.more.w - msz) / 2), L.more.y + math.floor((L.more.h - msz) / 2))
    -- filter + sort
    local fw, fh = s(30), s(26)
    self:icon("filter.svg", fw, fh):paintTo(bb, L.filter.x + math.floor((L.filter.w - fw) / 2), L.filter.y + math.floor((L.filter.h - fh) / 2))
    self:icon("sort.svg", fw, fh):paintTo(bb, L.sort.x + math.floor((L.sort.w - fw) / 2), L.sort.y + math.floor((L.sort.h - fh) / 2))
    if self:statusFilter() ~= "all" then -- small dot: a filter is active
        bb:paintCircle(L.filter.x + math.floor((L.filter.w + fw) / 2) + s(2), L.filter.y + s(10), s(4), Blitbuffer.COLOR_BLACK)
    end
    -- middle of the second row: selection / search scope / current folder
    self.mid_action = nil
    local mid_text, mid_back
    local nsel = 0
    if self.fm.selected_files then
        for _ in pairs(self.fm.selected_files) do nsel = nsel + 1 end
        mid_text = T(_("%1 selected · Actions"), nsel)
        self.mid_action = function() self.fm:onShowPlusMenu() end
    elseif self.query ~= "" then
        mid_text = T(_("%1 in %2"), #self.items == 1 and _("1 result") or T(_("%1 results"), #self.items), self:folderName())
        if self.index_task and self.index_total then
            mid_text = mid_text .. " · " .. math.floor(100 * self.index_done / self.index_total) .. "%"
        end
    elseif self.up_item and not self:isHome() then
        mid_text = self:folderName()
        mid_back = true
        self.mid_action = function() self.fc:onFolderUp() end
    end
    local filter_label = ({ new = _("New"), reading = _("Reading"), complete = _("Finished"), abandoned = _("On hold") })[self:statusFilter()]
    if filter_label and not self.fm.selected_files then
        mid_text = mid_text and (mid_text .. " · " .. filter_label) or T(_("Showing: %1"), filter_label)
    end
    if mid_text then
        local m = L.mid
        local f = face(true, s(18))
        local back_w = mid_back and s(14) + s(8) or 0
        local tw = TextWidget:new{ text = mid_text, face = f, max_width = m.w - back_w }
        local size = tw:getSize()
        local x0 = m.x + math.floor((m.w - size.w - back_w) / 2)
        if mid_back then
            self:icon("back.svg", s(14), s(20)):paintTo(bb, x0, m.y + math.floor((m.h - s(20)) / 2))
        end
        tw:paintTo(bb, x0 + back_w, m.y + math.floor((m.h - size.h) / 2))
        tw:free()
    end
    bb:paintRect(0, L.divider_y, W, s(1), LINE_GRAY)
end

function HomeView:paintGrid(bb)
    self.hits = {}
    local L, s = self.L, self.s
    local H = self.dimen.h
    if #self.items == 0 then
        local msg
        if self.query ~= "" then
            msg = T(_("No matches for “%1” in this folder."), self.query)
        elseif self:statusFilter() ~= "all" then
            msg = _("Nothing here matches the filter.")
        else
            msg = _("This folder is empty.")
        end
        local tb = TextBoxWidget:new{ text = msg, face = face(false, s(19)), width = L.sb_x - s(64), alignment = "center" }
        tb:paintTo(bb, s(32), L.grid_y + s(60))
        tb:free()
        return
    end
    local first = self.row * L.cols + 1
    local y0 = L.grid_y + L.top_pad
    local r = 0
    while true do
        local ry = y0 + r * L.row_pitch
        if ry >= H then break end
        local any = false
        for c = 0, L.cols - 1 do
            local item = self.items[first + r * L.cols + c]
            if not item then break end
            any = true
            local cx = L.grid_x + c * (L.card_w + L.gap)
            local ok, err = pcall(self.paintCard, self, bb, item, cx, ry)
            if not ok then logger.warn("kindlehome: card paint failed for", item.path, err) end
        end
        if not any then break end
        r = r + 1
    end
end

function HomeView:paintCard(bb, item, cx, cy)
    local L, s = self.L, self.s
    local cw, ch = L.card_w, L.card_h
    local info = self:getInfo(item)
    local box = Geom:new{ x = cx, y = cy, w = cw, h = ch }
    local rect
    if info.is_dir then
        -- folder: two stacked cards
        local off = s(7)
        bb:paintBorder(cx + off, cy, cw - off, ch - off, s(1), Blitbuffer.COLOR_DARK_GRAY)
        rect = Geom:new{ x = cx, y = cy + off, w = cw - off, h = ch - off }
        bb:paintRect(rect.x, rect.y, rect.w, rect.h, Blitbuffer.COLOR_WHITE)
        bb:paintBorder(rect.x, rect.y, rect.w, rect.h, s(1), Blitbuffer.COLOR_BLACK)
        local fw, fh = s(52), s(43)
        self:icon("folder.svg", fw, fh):paintTo(bb, rect.x + s(12), rect.y + s(14))
        local tb = TextBoxWidget:new{
            text = info.name, face = face(true, s(17)), width = rect.w - s(24),
            height = rect.h - s(14) - fh - s(16) - s(44), height_overflow_show_ellipsis = true,
        }
        tb:paintTo(bb, rect.x + s(12), rect.y + s(14) + fh + s(12))
        tb:free()
        self:paintText(bb, info.count == 1 and _("1 item") or T(_("%1 items"), info.count), face(false, s(14)),
            rect.x + s(12), rect.y + rect.h - s(32), { color = Blitbuffer.COLOR_DARK_GRAY })
    else
        if info.needs_extract and not self.pending[item.path] and (extract_attempts[item.path] or 0) < 2 then
            self.pending[item.path] = true
        end
        local cover = self:getCover(item.path, info, cw - 2, ch - 2)
        if cover then
            local iw, ih = cover:getWidth(), cover:getHeight()
            rect = Geom:new{ x = cx + math.floor((cw - iw - 2) / 2), y = cy + ch - ih - 2, w = iw + 2, h = ih + 2 }
            local img = ImageWidget:new{ image = cover, image_disposable = false, width = iw, height = ih }
            img:paintTo(bb, rect.x + 1, rect.y + 1)
            img:free()
            bb:paintBorder(rect.x, rect.y, rect.w, rect.h, 1, Blitbuffer.COLOR_DARK_GRAY)
        else
            -- no cover (yet): gray card with the title, like the Kindle's text covers
            rect = Geom:new{ x = cx, y = cy, w = cw, h = ch }
            bb:paintRect(rect.x, rect.y, rect.w, rect.h, CARD_GRAY)
            bb:paintBorder(rect.x, rect.y, rect.w, rect.h, 1, Blitbuffer.COLOR_DARK_GRAY)
            local dw, dh = s(20), s(24)
            self:icon("doc.svg", dw, dh):paintTo(bb, rect.x + s(12), rect.y + s(14))
            local ty = rect.y + s(14) + dh + s(14)
            local tb = TextBoxWidget:new{
                text = info.display, face = face(true, s(17)), width = rect.w - s(24),
                height = math.floor((rect.h - (ty - rect.y) - s(48)) * 0.66), height_overflow_show_ellipsis = true,
                bgcolor = CARD_GRAY,
            }
            tb:paintTo(bb, rect.x + s(12), ty)
            local used = tb:getSize().h
            tb:free()
            if info.authors and info.authors ~= "" then
                local ab = TextBoxWidget:new{
                    text = info.authors:gsub("\n", ", "), face = face(false, s(14)), width = rect.w - s(24),
                    height = s(40), height_overflow_show_ellipsis = true, bgcolor = CARD_GRAY,
                }
                ab:paintTo(bb, rect.x + s(12), ty + used + s(8))
                ab:free()
            end
        end
        -- top right: reading progress flag, or the "New" ribbon for books never opened
        if info.opened then
            local fw, fh = s(36), s(34)
            local fx, fy = rect.x + rect.w - s(8) - fw, rect.y
            self:icon("flag.svg", fw, fh):paintTo(bb, fx, fy)
            local pct = math.floor((info.percent or 0) * 100)
            if info.status == "complete" then pct = 100 end
            self:paintText(bb, pct .. "%", face(true, pct >= 100 and s(11) or s(13)), fx, fy + s(5),
                { center_w = fw, color = Blitbuffer.COLOR_WHITE })
        else
            local rw = math.min(s(64), rect.w, rect.h)
            self:icon("ribbon_new.png", rw, rw):paintTo(bb, rect.x + rect.w - rw, rect.y)
        end
        -- bottom left: finished
        if info.status == "complete" then
            local csz = s(28)
            self:icon("check.svg", csz, csz):paintTo(bb, rect.x + s(8), rect.y + rect.h - s(8) - csz)
        end
    end
    -- bottom right: item menu (⋮)
    local kw, kh = s(12), s(36)
    self:icon("kebab.svg", kw, kh):paintTo(bb, rect.x + rect.w - s(10) - kw, rect.y + rect.h - s(8) - kh)
    local kebab = Geom:new{ x = rect.x + rect.w - s(46), y = rect.y + rect.h - s(60), w = s(46) + s(8), h = s(60) + s(8) }
    -- selection mode
    if item.dim then
        bb:lightenRect(rect.x, rect.y, rect.w, rect.h, 0.55)
        local csz = s(32)
        self:icon("check.svg", csz, csz):paintTo(bb, rect.x + s(8), rect.y + s(8))
    end
    table.insert(self.hits, { box = box, kebab = kebab, item = item })
end

function HomeView:paintScrollbar(bb)
    local L, s = self.L, self.s
    local n_rows, max_row = self:rowsInfo()
    local row = self.drag_row or self.row
    local tw, th = s(24), s(16)
    local cx = L.sb_x + math.floor((L.sb_w - tw) / 2)
    self:icon(row > 0 and "tri_up.svg" or "tri_up_dim.svg", tw, th):paintTo(bb, cx, L.up.y + math.floor((L.up.h - th) / 2))
    self:icon(row < max_row and "tri_down.svg" or "tri_down_dim.svg", tw, th):paintTo(bb, cx, L.down.y + math.floor((L.down.h - th) / 2))
    local t = L.track
    local lx = L.sb_x + math.floor(L.sb_w / 2)
    local dot = s(2)
    for yy = t.y, t.y + t.h - dot, dot * 2 do
        bb:paintRect(lx - dot, yy, dot * 2, dot, Blitbuffer.COLOR_DARK_GRAY)
    end
    if n_rows > 0 then
        local thumb_h = math.max(s(30), math.floor(t.h * math.min(1, L.page_rows / n_rows)))
        local thumb_y = t.y + (max_row > 0 and math.floor((t.h - thumb_h) * row / max_row) or 0)
        bb:paintRect(lx - s(4), thumb_y, s(8), thumb_h, Blitbuffer.COLOR_WHITE)
        bb:paintRoundedRect(lx - s(3), thumb_y, s(6), thumb_h, Blitbuffer.COLOR_BLACK, s(3))
        if self.drag_row then
            -- position label next to the thumb while dragging
            local first = math.min(#self.items, row * L.cols + 1)
            local label = T("%1 / %2", first, #self.items)
            local item = self.items[first]
            if item then
                local info = self:getInfo(item)
                label = (info.display or info.name or "") .. "  ·  " .. label
            end
            local f = face(true, s(16))
            local lw = TextWidget:new{ text = label, face = f, max_width = s(300) }
            local size = lw:getSize()
            local bx = L.sb_x - s(16) - size.w - s(20)
            local by = math.max(L.grid_y + s(4), math.min(self.dimen.h - size.h - s(20), thumb_y + math.floor(thumb_h / 2) - math.floor(size.h / 2) - s(8)))
            bb:paintRect(bx, by, size.w + s(20), size.h + s(16), Blitbuffer.COLOR_WHITE)
            bb:paintBorder(bx, by, size.w + s(20), size.h + s(16), s(2), Blitbuffer.COLOR_BLACK, s(6))
            lw:paintTo(bb, bx + s(10), by + s(8))
            lw:free()
            self.drag_label_rect = Geom:new{ x = bx, y = by, w = size.w + s(20), h = size.h + s(16) }
        end
    end
end

---------------------------------------------------------------------------------------------
-- Refreshing

function HomeView:refreshBelowHeader(mode)
    local L = self.L
    self.flash_count = self.flash_count + 1
    if not mode then
        mode = "ui"
        if self.flash_count >= FLASH_EVERY then
            self.flash_count = 0
            mode = "flashpartial"
        end
    end
    local region = Geom:new{ x = 0, y = L.row2.y, w = self.dimen.w, h = self.dimen.h - L.row2.y }
    UIManager:setDirty(self.fm, function() return mode, region, true end)
end

function HomeView:refreshScrollbarColumn()
    local L, s = self.L, self.s
    local x = math.max(0, L.sb_x - s(340))
    local region = Geom:new{ x = x, y = L.grid_y, w = self.dimen.w - x, h = self.dimen.h - L.grid_y }
    UIManager:setDirty(self.fm, function() return "fast", region end)
end

function HomeView:scrollTo(r, force)
    local max_row = select(2, self:rowsInfo())
    r = math.max(0, math.min(max_row, r))
    if r == self.row and not force then return end
    self.row = r
    if self.path then scroll_mem[self.path] = r end
    self:refreshBelowHeader()
end

function HomeView:scrollBy(n)
    self:scrollTo(self.row + n)
end

function HomeView:trackYToRow(y)
    local L = self.L
    local n_rows, max_row = self:rowsInfo()
    if max_row == 0 then return 0 end
    local t = L.track
    local thumb_h = math.max(self.s(30), math.floor(t.h * math.min(1, L.page_rows / n_rows)))
    local frac = (y - t.y - thumb_h / 2) / math.max(1, t.h - thumb_h)
    frac = math.max(0, math.min(1, frac))
    return math.floor(frac * max_row + 0.5)
end

---------------------------------------------------------------------------------------------
-- Gestures

function HomeView:onKHTap(_, ges)
    local p = ges.pos
    local L = self.L
    if self.input and self.input:isKeyboardVisible() then
        if self.clear_rect and inRect(self.clear_rect, p) then
            self:clearSearch()
        else
            self:hideKeyboard()
        end
        return true
    end
    if p.y < L.status_h then return false end -- status bar: KOReader's top menu
    if self.clear_rect and inRect(self.clear_rect, p) then self:clearSearch() return true end
    if inRect(L.search, p) then self:startSearch() return true end
    if inRect(L.more, p) then self.fm:onShowPlusMenu() return true end -- KOReader's '+' menu
    if inRect(L.filter, p) then self:showFilterMenu() return true end
    if inRect(L.sort, p) then
        local ok, err = pcall(self.showKOSortMenu, self)
        if not ok then
            logger.warn("kindlehome: KOReader sort menu failed:", err)
            local mm = self:mainMenu()
            if mm and mm.menu_container then mm:onCloseFileManagerMenu() end
            self:showSortMenu()
        end
        return true
    end
    if inRect(L.mid, p) and self.mid_action then self.mid_action() return true end
    if p.y < L.grid_y then return false end
    if p.x >= L.sb_x then
        if inRect(L.up, p) then
            self:scrollBy(-L.page_rows)
        elseif inRect(L.down, p) then
            self:scrollBy(L.page_rows)
        else
            self:scrollTo(self:trackYToRow(p.y))
        end
        return true
    end
    for _, h in ipairs(self.hits) do
        if inRect(h.box, p) or inRect(h.kebab, p) then
            if inRect(h.kebab, p) then
                self.fc:onMenuHold(h.item)
            else
                self.fc:onMenuSelect(h.item)
            end
            return true
        end
    end
    return true
end

function HomeView:onKHHold(_, ges)
    local p = ges.pos
    local L = self.L
    if p.y < L.grid_y then return false end
    if p.x >= L.sb_x then
        local max_row = select(2, self:rowsInfo())
        if inRect(L.up, p) then
            self:scrollTo(0)
        elseif inRect(L.down, p) then
            self:scrollTo(max_row)
        else
            self:scrollTo(self:trackYToRow(p.y))
        end
        return true
    end
    for _, h in ipairs(self.hits) do
        if inRect(h.box, p) then
            self.fc:onMenuHold(h.item)
            return true
        end
    end
    return false
end

function HomeView:onKHSwipe(_, ges)
    local p = ges.pos
    local L, s = self.L, self.s
    local dir = ges.direction
    if self.dragging then -- a fast flick that started on the scrollbar
        self.dragging = false
        self.drag_row = nil
        local end_y = p.y + (dir == "south" and ges.distance or (dir == "north" and -ges.distance or 0))
        self:scrollTo(self:trackYToRow(end_y), true)
        return true
    end
    if p.y < L.grid_y then return false end -- header: swipe down opens KOReader's top menu
    if p.x >= L.sb_x - s(6) and (dir == "north" or dir == "south") then
        local end_y = p.y + (dir == "south" and ges.distance or -ges.distance)
        self:scrollTo(self:trackYToRow(end_y))
        return true
    end
    if dir == "north" or dir == "west" then
        self:scrollBy(L.page_rows)
        return true
    elseif dir == "south" or dir == "east" then
        self:scrollBy(-L.page_rows)
        return true
    end
    return false -- diagonal swipes: KOReader's full refresh
end

function HomeView:onKHPan(_, ges)
    local L, s = self.L, self.s
    if not self.dragging then
        local sp = ges.start_pos or ges.pos
        if sp.x < L.sb_x - s(6) or sp.y < L.track.y - s(24) or sp.y > L.track.y + L.track.h + s(24) then
            return false
        end
        self.dragging = true
    end
    local r = self:trackYToRow(ges.pos.y)
    if r ~= self.drag_row then
        self.drag_row = r
        self:refreshScrollbarColumn()
    end
    return true
end

function HomeView:onKHPanRelease(_, ges)
    if not self.dragging then return false end
    self.dragging = false
    local r = self.drag_row or self:trackYToRow(ges.pos.y)
    self.drag_row = nil
    self:scrollTo(r, true)
    return true
end

---------------------------------------------------------------------------------------------
-- Search (current folder only)

function HomeView:startSearch()
    if not self.input then
        local L, s = self.L, self.s
        local g = L.search
        local isz = s(24)
        local tx = g.x + s(22) + isz + s(14)
        self.input = InputText:new{
            text = self.query,
            hint = self:searchHint(),
            face = face(false, s(20)),
            width = g.x + g.w - s(16) - s(24) - s(10) - tx,
            bordersize = 0,
            padding = 0,
            margin = 0,
            focused = true,
            scroll = false,
            parent = self.fm,
            edit_callback = function(edited)
                if edited then self:scheduleFilter() end
            end,
            enter_callback = function()
                self:hideKeyboard()
            end,
        }
        self[1] = self.input
    end
    self.input.focused = true
    self.input:onShowKeyboard()
    self:ensureIndex()
    self:listenOutsideKeyboard(true)
    UIManager:setDirty(self.fm, function() return "ui", self.L.search end)
end

function HomeView:scheduleFilter()
    if not self._filter_task then
        self._filter_task = function() self:applyQuery() end
    end
    UIManager:unschedule(self._filter_task)
    UIManager:scheduleIn(0.6, self._filter_task)
end

function HomeView:applyQuery(force)
    if self._filter_task then UIManager:unschedule(self._filter_task) end
    local q = self.input and self.input:getText() or self.query
    q = util.trim(q)
    if q == self.query and not force then return end
    self.query = q
    self.row = 0
    self:buildItems()
    UIManager:setDirty(self.fm, function()
        return "ui", Geom:new{ x = 0, y = self.L.search.y, w = self.dimen.w, h = self.dimen.h - self.L.search.y }, true
    end)
end

-- The keyboard is modal: taps outside it are not consumed by it, and then only reach the
-- file browser's "active widgets". Join that list while the keyboard is open.
function HomeView:listenOutsideKeyboard(on)
    local list = self.fm.active_widgets
    if not list then return end
    for i = #list, 1, -1 do
        if list[i] == self then table.remove(list, i) end
    end
    if on then table.insert(list, self) end
end

function HomeView:hideKeyboard()
    self:applyQuery()
    self:listenOutsideKeyboard(false)
    if self.input then
        self.input:onCloseKeyboard()
        if self.query == "" then
            -- nothing typed: go back to the plain "Search Kindle" bar
            self:closeInput()
        end
    end
    UIManager:setDirty(self.fm, function() return "ui", self.L.search end)
end

function HomeView:closeInput()
    if self._filter_task then UIManager:unschedule(self._filter_task) end
    self:listenOutsideKeyboard(false)
    if self.input then
        self.input:onCloseKeyboard()
        self.input:onCloseWidget()
        self.input = nil
        self[1] = nil
    end
end

function HomeView:clearSearch()
    self:closeInput()
    self.query = ""
    self.row = scroll_mem[self.path] or 0
    self:buildItems()
    self:clampRow()
    UIManager:setDirty(self.fm, function() return "ui", self.dimen, true end)
end

---------------------------------------------------------------------------------------------
-- Menus

function HomeView:mainMenu()
    -- the menu module KOReader's top-edge tap/swipe opens (Project: Title creates a second one)
    for _, w in ipairs(self.fm) do
        if type(w) == "table" and w._zones and w._zones.filemanager_tap and w.onShowMenu then
            return w
        end
    end
    return self.plugin and self.plugin.main_menu or self.fm.menu
end

function HomeView:showMoreMenu()
    local fm = self.fm
    local dialog
    local function run(fn)
        return function()
            UIManager:close(dialog)
            fn()
        end
    end
    local max_row = select(2, self:rowsInfo())
    local buttons = {
        {
            { text = _("Home folder"), callback = run(function() fm:onHome() end) },
            { text = _("Up one folder"), enabled = self.up_item ~= nil, callback = run(function() self.fc:onFolderUp() end) },
        },
        {
            { text = _("Go to top"), enabled = self.row > 0, callback = run(function() self:scrollTo(0) end) },
            { text = _("Go to bottom"), enabled = self.row < max_row, callback = run(function() self:scrollTo(max_row) end) },
        },
        {
            { text = _("Favorites"), callback = run(function() fm.collections:onShowColl() end) },
            { text = _("Collections"), callback = run(function() fm.collections:onShowCollList() end) },
        },
        {
            { text = _("History"), callback = run(function() fm.history:onShowHist() end) },
            { text = _("Folder shortcuts"), callback = run(function() fm.folder_shortcuts:onShowFolderShortcutsDialog() end) },
        },
        {
            { text = _("Search all folders…"), callback = run(function() fm.filesearcher:onShowFileSearch() end) },
            { text = _("Folder actions…"), callback = run(function() fm:onShowPlusMenu() end) },
        },
        {
            { text = _("Settings"), callback = run(function() self:mainMenu():onShowMenu() end) },
            { text = _("Classic view"), callback = run(function() self.plugin:setEnabled(false) end) },
        },
    }
    dialog = ButtonDialog:new{
        buttons = buttons,
        width_factor = 0.62,
        anchor = function() return self.L.more, true end,
    }
    UIManager:show(dialog)
end

function HomeView:showFilterMenu()
    local current = self:statusFilter()
    local dialog
    local function opt(key, label)
        return {
            text = (current == key and "✓ " or "") .. label,
            callback = function()
                UIManager:close(dialog)
                G_reader_settings:saveSetting("kindlehome_filter", key ~= "all" and key or nil)
                self.row = 0
                self:buildItems()
                UIManager:setDirty(self.fm, function() return "ui", self.dimen, true end)
            end,
        }
    end
    dialog = ButtonDialog:new{
        title = _("Show"),
        title_align = "center",
        buttons = {
            { opt("all", _("All")) },
            { opt("new", _("New (not opened)")) },
            { opt("reading", _("Reading")) },
            { opt("complete", _("Finished")) },
            { opt("abandoned", _("On hold")) },
        },
        width_factor = 0.6,
        anchor = function() return self.L.filter, true end,
    }
    UIManager:show(dialog)
end

-- Open KOReader's own "Sort by" menu: the main menu, already inside the Sort by submenu.
function HomeView:showKOSortMenu()
    local mm = self:mainMenu()
    if not (mm and mm.onShowMenu) then return self:showSortMenu() end
    if mm.tab_item_table == nil then mm:setUpdateItemTable() end
    local target = mm.menu_items and mm.menu_items.sort_by
    if not target then return self:showSortMenu() end
    -- path of items from a tab down to the Sort by entry
    local function find(items, path, depth)
        if depth > 4 then return end
        for _i, it in ipairs(items) do
            if type(it) == "table" then
                if it == target then return path end
                local sub = it.sub_item_table
                if type(sub) == "table" then
                    table.insert(path, it)
                    local found = find(sub, path, depth + 1)
                    if found then return found end
                    table.remove(path)
                end
            end
        end
    end
    for tab_i, tab in ipairs(mm.tab_item_table) do
        local path = find(tab, {}, 1)
        if path then
            mm:onShowMenu(tab_i)
            local tm = mm.menu_container and mm.menu_container[1]
            if tm and tm.onMenuSelect then
                for _i, it in ipairs(path) do tm:onMenuSelect(it) end
                tm:onMenuSelect(target)
            end
            return true
        end
    end
    mm:onShowMenu() -- Sort by not found: just open the menu
    return true
end

function HomeView:showSortMenu()
    local fm = self.fm
    local names, texts = FileManager.getSortByActions()
    local current = G_reader_settings:readSetting("collate") or "strcoll"
    local dialog
    local buttons = {}
    for i, name in ipairs(names) do
        table.insert(buttons, {{
            text = (current == name and "✓ " or "") .. texts[i],
            callback = function()
                UIManager:close(dialog)
                self.row = 0
                fm:onSetSortBy(name)
            end,
        }})
    end
    local reverse = G_reader_settings:isTrue("reverse_collate")
    local mixed = G_reader_settings:isTrue("collate_mixed")
    table.insert(buttons, {
        {
            text = (reverse and "✓ " or "") .. _("Reverse order"),
            callback = function()
                UIManager:close(dialog)
                self.row = 0
                fm:onSetReverseSorting(not reverse)
            end,
        },
        {
            text = (mixed and "✓ " or "") .. _("Mix folders"),
            callback = function()
                UIManager:close(dialog)
                self.row = 0
                fm:onSetMixedSorting(not mixed)
            end,
        },
    })
    dialog = ButtonDialog:new{
        title = _("Sort by"),
        title_align = "center",
        buttons = buttons,
        width_factor = 0.7,
        anchor = function() return self.L.sort, true end,
    }
    UIManager:show(dialog)
end

---------------------------------------------------------------------------------------------
-- Background cover extraction (Project: Title's cache)

function HomeView:requestExtraction()
    local bim = getBIM()
    if not bim or self.closed then return end
    self.requested = self.requested or {}
    local new = false
    for path in pairs(self.pending) do
        if not self.requested[path] then
            local n = extract_attempts[path] or 0
            if n >= 2 then
                self.pending[path] = nil -- give up on this one: it stays a text card
            else
                extract_attempts[path] = n + 1
                self.requested[path] = true
                new = true
            end
        end
    end
    if not new then return end
    -- Never replace a running job: Project: Title kills it, and books interrupted a few times get
    -- marked "unsupported" for good. Retry once the current job has finished.
    if bim:isExtractingInBackground() then
        for path in pairs(self.pending) do self.requested[path] = nil end
        if not self._retry_task then
            self._retry_task = function() self:requestExtraction() end
        end
        UIManager:unschedule(self._retry_task)
        UIManager:scheduleIn(2, self._retry_task)
        return
    end
    -- one job for everything still missing
    local dimen = bim.max_cover_dimen or 600
    local files = {}
    for path in pairs(self.pending) do
        table.insert(files, { filepath = path, cover_specs = { max_cover_w = dimen, max_cover_h = dimen } })
    end
    local ok, launched = pcall(bim.extractInBackground, bim, files)
    if not ok or launched == false then
        logger.warn("kindlehome: background extraction did not start", launched)
        return
    end
    if not self._poll_task then
        self._poll_task = function() self:pollExtraction() end
    end
    UIManager:unschedule(self._poll_task)
    UIManager:scheduleIn(1.5, self._poll_task)
end

function HomeView:pollExtraction()
    local bim = getBIM()
    if not bim or self.closed then return end
    local changed = false
    for path in pairs(self.pending) do
        local row = bim:getBookInfo(path, false)
        if row and (row.cover_fetched or row.ignore_cover) then
            self.pending[path] = nil
            self.info[path] = nil
            changed = true
        end
    end
    if changed then
        self:refreshBelowHeader("ui")
    end
    if next(self.pending) then
        if bim:isExtractingInBackground() then
            UIManager:scheduleIn(1.5, self._poll_task)
        else
            self.requested = nil -- job ended (or was replaced): allow one more request on next paint
        end
    end
end

---------------------------------------------------------------------------------------------
-- Status bar clock / battery / wifi

-- Wi-Fi state for the status bar: "off", or 0..3 bars (0 = on but not connected). On a Kindle this asks wifid
-- directly (enable, cmState, signalStrength "n/5"); elsewhere it falls back to KOReader's NetworkMgr.
local lipc_h
local function wifiState()
    if Device:isKindle() then
        if lipc_h == nil then
            lipc_h = false
            for _, mod in ipairs{ "libopenlipclua", "liblipclua" } do   -- KOReader ships one or the other
                local ok, lipc = pcall(require, mod)
                if ok and lipc then
                    local ok2, h = pcall(function()
                        if lipc.init then return lipc.init("com.github.koreader.kindlehome") end
                        return lipc.open_no_name()
                    end)
                    if ok2 and h then lipc_h = h; break end
                end
            end
        end
        if lipc_h then
            local ok_en, en = pcall(lipc_h.get_int_property, lipc_h, "com.lab126.wifid", "enable")
            if ok_en and en == 0 then return "off" end
            local ok_st, st = pcall(lipc_h.get_string_property, lipc_h, "com.lab126.wifid", "cmState")
            if ok_st and st then
                if st ~= "CONNECTED" then return 0 end
                local _, ss = pcall(lipc_h.get_string_property, lipc_h, "com.lab126.wifid", "signalStrength")
                local n, m = tostring(ss or ""):match("(%d+)/(%d+)")
                n, m = tonumber(n), tonumber(m)
                if n and m and m > 0 then return math.max(1, math.min(3, math.ceil(n * 3 / m))) end
                return 3
            end
        end
    end
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if not ok then return "off" end
    local ok_c, conn = pcall(NetworkMgr.isConnected, NetworkMgr)
    if ok_c and conn then return 3 end
    local ok_on, on = pcall(NetworkMgr.isWifiOn, NetworkMgr)
    return (ok_on and on) and 0 or "off"
end

function HomeView:updateStatus()
    local ok, cap = pcall(function() return Device:getPowerDevice():getCapacity() end)
    self.batt = ok and tonumber(cap) or self.batt or 0
    self.wifi_state = wifiState()
end

-- checks Wi-Fi every 15 s while the home screen is up; repaints the status bar only when it changed (e-ink)
function HomeView:scheduleWifi()
    if not self._wifi_task then
        self._wifi_task = function()
            if self.closed then return end
            if wifiState() ~= self.wifi_state then self:refreshStatus() end
            UIManager:scheduleIn(15, self._wifi_task)
        end
    end
    UIManager:unschedule(self._wifi_task)
    UIManager:scheduleIn(15, self._wifi_task)
end

function HomeView:refreshStatus()
    if self:asleep() then return end -- no clock/battery/Wi-Fi repaints over the sleep screen
    self:updateStatus()
    self:statusDirty()
end

function HomeView:scheduleClock()
    if not self._clock_task then
        self._clock_task = function()
            if self.closed then return end
            self:refreshStatus()
            self:scheduleClock()
        end
    end
    UIManager:unschedule(self._clock_task)
    UIManager:scheduleIn(60 - (os.time() % 60) + 1, self._clock_task)
end

-- Asleep, or the sleep screen is still up (a lock-screen plugin such as ScreenLock PIN keeps it up after waking
-- until the PIN is entered): no status bar drawn over it.
function HomeView:asleep()
    return self.suspended or Device.screen_saver_mode or Device.screen_saver_lock or false
end

function HomeView:statusDirty()
    UIManager:setDirty(self.fm, function()
        return "ui", Geom:new{ x = 0, y = 0, w = self.dimen.w, h = self.L.status_h }
    end)
end

-- Going to sleep: stop the clock and Wi-Fi timers and blank the status bar. Under a full-screen sleep screen
-- nothing is painted; with "Leave screen as is" the home screen stays up, without the bar.
function HomeView:onSuspend()
    if self.closed then return end
    self.suspended = true
    if self._clock_task then UIManager:unschedule(self._clock_task) end
    if self._wifi_task then UIManager:unschedule(self._wifi_task) end
    self:statusDirty()
end

function HomeView:onResume()
    if self.closed then return end
    self.suspended = false
    self:refreshStatus()
    self:scheduleClock()
    self:scheduleWifi()
end

function HomeView:onNetworkConnected() if not self.closed then self:refreshStatus() end end
function HomeView:onNetworkDisconnected() if not self.closed then self:refreshStatus() end end

---------------------------------------------------------------------------------------------
-- Teardown

function HomeView:detach()
    self.closed = true
    if self._clock_task then UIManager:unschedule(self._clock_task) end
    if self._wifi_task then UIManager:unschedule(self._wifi_task) end
    if self._poll_task then UIManager:unschedule(self._poll_task) end
    if self._retry_task then UIManager:unschedule(self._retry_task) end
    if self._index_soon then UIManager:unschedule(self._index_soon) end
    if self.index_task then
        UIManager:unschedule(self.index_task)
        self.index_task = nil
        pcall(function() getIndex():flush() end)
    end
    self:closeInput()
end

function HomeView:onCloseWidget()
    self:detach()
    -- The hidden FileChooser never gets this event (it is not in the widget tree anymore):
    -- let it (Project: Title's CoverMenu) stop its background jobs and close its database.
    if self.fc and self.fc.onCloseWidget then
        pcall(self.fc.onCloseWidget, self.fc)
    end
end

return HomeView
