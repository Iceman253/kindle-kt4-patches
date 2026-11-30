--[[
Fast book metadata for KOReader's metadata sorts (title / authors / series / keywords).

Stock KOReader looks up every book's metadata each time a folder is listed. Books that Project: Title hasn't
cached and that were never opened get *opened* (crengine) just to read their series: with ~145 such books that
was 26 s every time you went back from a book to the library. Here, each book is looked up once and the result
is kept in settings/kindlehome_props.lua, keyed by the file's mtime/size and its custom-metadata file's mtime
(so edits made in KOReader's Book information dialog still show up). For a miss:
  1. KOReader's own lookup without opening the document (Project: Title DB, sidecar, custom metadata);
  2. if that finds nothing, the EPUB's package file (one streaming pass over the zip, ~15 ms);
  3. only if both fail, KOReader's full lookup (opens the document), once.
]]
local Archiver = require("ffi/archiver")
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local M = {}

local cache
local function getCache()
    if not cache then
        cache = LuaSettings:open(DataStorage:getSettingsDir() .. "/kindlehome_props.lua")
    end
    return cache
end

local flush_scheduled = false
local function flushSoon()
    if flush_scheduled then return end
    flush_scheduled = true
    UIManager:scheduleIn(2, function()
        flush_scheduled = false
        if cache then cache:flush() end
    end)
end

local function xmlText(v)
    v = v:gsub("<!%[CDATA%[(.-)%]%]>", "%1"):gsub("<[^>]+>", " ")
    v = v:gsub("&#x(%x+);", function(h) return util.unicodeCodepointToUtf8(tonumber(h, 16)) end)
    v = v:gsub("&#(%d+);", function(d) return util.unicodeCodepointToUtf8(tonumber(d)) end)
    v = v:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&amp;", "&")
    return util.trim(v)
end

local function attr(tag, name)
    return tag:match(name .. '%s*=%s*"([^"]*)"') or tag:match(name .. "%s*=%s*'([^']*)'")
end

-- Elements called `name` with any namespace prefix (<dc:title>, <opf:meta>, <meta>): list of {attrs, content}.
-- content is nil for self-closing tags.
local function elements(opf, name)
    local res, pos = {}, 1
    while true do
        local s, e, prefix, attrs = opf:find("<([%w%-]*:?)" .. name .. "([^>]*)>", pos)
        if not s then break end
        pos = e + 1
        local boundary = attrs == "" or attrs:match("^[%s/]")
        if boundary and (prefix == "" or prefix:sub(-1) == ":") then
            if attrs:sub(-1) == "/" then
                res[#res + 1] = { attrs = attrs }
            else
                local cs, ce = opf:find("</" .. prefix:gsub("%p", "%%%0") .. name .. "%s*>", pos)
                if cs then
                    res[#res + 1] = { attrs = attrs, content = opf:sub(pos, cs - 1) }
                    pos = ce + 1
                end
            end
        end
    end
    return res
end

-- title, authors, series, series_index, keywords, language from the OPF text, joined like crengine ("\n")
local function parseOpf(opf)
    local function texts(name)
        local t = {}
        for _, el in ipairs(elements(opf, name)) do
            local v = el.content and xmlText(el.content)
            if v and v ~= "" then t[#t + 1] = v end
        end
        return t
    end
    local props = {}
    local titles, creators, subjects, langs = texts("title"), texts("creator"), texts("subject"), texts("language")
    props.title = titles[1]
    if #creators > 0 then props.authors = table.concat(creators, "\n") end
    if #subjects > 0 then props.keywords = table.concat(subjects, "\n") end
    props.language = langs[1]
    local metas = elements(opf, "meta")
    -- calibre (EPUB 2): <meta name="calibre:series" content="..."/>, <meta name="calibre:series_index" .../>
    for _, m in ipairs(metas) do
        local name = attr(m.attrs, "name")
        if name == "calibre:series" then
            props.series = xmlText(attr(m.attrs, "content") or "")
        elseif name == "calibre:series_index" then
            props.series_index = tonumber(attr(m.attrs, "content"))
        end
    end
    -- EPUB 3: <meta property="belongs-to-collection" id="c1">Name</meta> + refines="#c1" group-position
    if not props.series or props.series == "" then
        for _, m in ipairs(metas) do
            if attr(m.attrs, "property") == "belongs-to-collection" and m.content then
                local id = attr(m.attrs, "id")
                local ctype, position
                if id then
                    for _, r in ipairs(metas) do
                        if attr(r.attrs, "refines") == "#" .. id and r.content then
                            local p = attr(r.attrs, "property")
                            if p == "collection-type" then ctype = xmlText(r.content) end
                            if p == "group-position" then position = tonumber(xmlText(r.content)) end
                        end
                    end
                end
                if ctype == nil or ctype == "series" then
                    props.series = xmlText(m.content)
                    props.series_index = position
                    break
                end
            end
        end
    end
    if props.series == "" then props.series = nil end
    if not props.series then props.series_index = nil end
    if not props.title and not props.authors then return end
    return props
end

local function readOpf(path)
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
    return opf and parseOpf(opf)
end

local function copy(t)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
end

-- keep only what the sorts and the list display use (descriptions etc. would bloat the cache file)
local KEEP = { "title", "authors", "series", "series_index", "keywords", "language", "pages", "display_title" }
local function plain(t)
    local c = {}
    for _, k in ipairs(KEEP) do
        local v, tv = t[k], type(t[k])
        if tv == "string" or tv == "number" or tv == "boolean" then c[k] = v end
    end
    return c
end

-- Returns a fresh props table (callers mutate it, e.g. series = "\u{FFFF}"), or nil to use KOReader's own lookup.
function M.get(ui, path)
    if not (ui and ui.bookinfo and path) then return end
    local a = lfs.attributes(path)
    if not a or a.mode ~= "file" then return end
    local cm_file = DocSettings:findCustomMetadataFile(path)
    local cm = cm_file and lfs.attributes(cm_file, "modification") or 0
    local c = getCache()
    local e = c:readSetting(path)
    if e and e.m == a.modification and e.s == a.size and e.cm == cm and e.p then
        return copy(e.p)
    end
    local BookInfo = require("apps/filemanager/filemanagerbookinfo")
    -- 1. everything KOReader knows without opening the book
    local props = ui.bookinfo:getDocProps(path, nil, true)
    if not (props and (props.title or props.authors)) then
        -- 2. the EPUB's own metadata
        local raw = path:lower():match("%.epub$") and readOpf(path)
        if raw then
            props = BookInfo.extendProps(raw, path)
        else
            -- 3. last resort: KOReader's full lookup (opens the document), cached so it happens once
            props = ui.bookinfo:getDocProps(path)
        end
    end
    if not props then return end
    local p = plain(props)
    c:saveSetting(path, { m = a.modification, s = a.size, cm = cm, p = p })
    flushSoon()
    return copy(p)
end

-- Drop entries for files that no longer exist (called occasionally).
function M.prune()
    local c = getCache()
    local dead = {}
    for path in pairs(c.data or {}) do
        if not lfs.attributes(path, "mode") then dead[#dead + 1] = path end
    end
    for _, path in ipairs(dead) do c:delSetting(path) end
    if #dead > 0 then flushSoon() end
end

-- Make the metadata sorts use M.get. Wraps each collate's item_func with a stand-in `ui` whose
-- bookinfo:getDocProps is ours, so KOReader's own per-sort logic stays as-is. If a KOReader update changes
-- what item_func needs, the call errors and we fall back to the original, so sorting never breaks.
function M.install(is_enabled)
    local ok, BookList = pcall(require, "ui/widget/booklist")
    if not ok or not BookList.collates or BookList._kindlehome_fastprops then return end
    BookList._kindlehome_fastprops = true
    for _, key in ipairs({ "title", "authors", "series", "keywords" }) do
        local col = BookList.collates[key]
        if col and type(col.item_func) == "function" then
            local orig = col.item_func
            col.item_func = function(item, ui, ...)
                if is_enabled() and ui and ui.bookinfo then
                    local stand_in = setmetatable({
                        bookinfo = setmetatable({
                            getDocProps = function(_, path, ...)
                                if select("#", ...) > 0 then return ui.bookinfo:getDocProps(path, ...) end
                                return M.get(ui, path) or ui.bookinfo:getDocProps(path)
                            end,
                        }, { __index = ui.bookinfo }),
                    }, { __index = ui })
                    local done = pcall(orig, item, stand_in, ...)
                    if done then return end
                end
                return orig(item, ui, ...)
            end
        end
    end
end

M._parseOpf = parseOpf -- for tests
return M
