-- kt4-patches KOReader patch (written by Claude, an AI): security and privacy settings that survive KOReader updates.
--  * SSH server (port 2222): always key-only. "Login without password (DANGEROUS)" is forced off and removed
--    from the menu, and so is the key-only toggle, so it can't be switched back to password-less.
--  * No automatic phoning out: the Screen lock PIN plugin's weekly GitHub update check is turned off
--    (checks stay available from its menu), if that plugin is installed.
-- Lives in koreader/patches/, which KOReader updates never touch.
local PluginLoader = require("pluginloader")
local logger = require("logger")

G_reader_settings:delSetting("SSH_allow_no_password")
G_reader_settings:makeTrue("SSH_key_only_auth")
G_reader_settings:saveSetting("screenlockpin_check_updates_interval", 0)

local function hardenSSH(SSH)
    if SSH._kt4p_hardened then return end
    SSH._kt4p_hardened = true
    local orig_init = SSH.init
    SSH.init = function(self, ...)
        local r = orig_init(self, ...)
        self.allow_no_password = false
        self.key_only_auth = true
        return r
    end
    local orig_start = SSH.start
    SSH.start = function(self, ...)
        self.allow_no_password = false -- never pass dropbear -n
        self.key_only_auth = true      -- always pass dropbear -s
        return orig_start(self, ...)
    end
    local orig_menu = SSH.addToMainMenu
    SSH.addToMainMenu = function(self, menu_items, ...)
        local r = orig_menu(self, menu_items, ...)
        local entry = menu_items and menu_items.ssh
        local items = entry and entry.sub_item_table
        if type(items) == "table" then
            for i = #items, 1, -1 do
                local it = items[i]
                local text = it.text
                if not text and it.text_func then
                    local ok, t = pcall(it.text_func)
                    text = ok and t or nil
                end
                if type(text) == "string" and (text:find("without password", 1, true) or text:find("key only", 1, true)) then
                    table.remove(items, i)
                end
            end
        end
        return r
    end
end

local orig_create = PluginLoader.createPluginInstance
PluginLoader.createPluginInstance = function(self, plugin, attr)
    if plugin and plugin.name == "SSH" then
        local ok, err = pcall(hardenSSH, plugin)
        if not ok then logger.warn("kt4p-privacy: SSH hardening failed:", err) end
    end
    return orig_create(self, plugin, attr)
end
logger.info("kt4p-privacy: SSH key-only, no automatic update checks")
