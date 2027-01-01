--[[
ShelfTechUI's section of the Settings app. Every option says what it does,
in a line of grey under it.

    HOME
      Status bar ›             which chips, their order, long-press
      Swipe down on home ›     reading summary / settings / KOReader's menu
      Reading summary ›        what the summary shows
    IN A BOOK
      Quick Settings ›         which tiles, their order, long-press, sliders
      Swipe down in a book ›   Quick Settings / settings / KOReader's menu
      Reading toolbar ›        what opens it, what it shows
      Text sheet               ShelfTechUI's Aa sheet, or KOReader's own
    ABOUT
--]]

local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Geom = require("ui/geometry")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("gettext")

local Controls = require("bos_controls")
local Store = require("bos_settings_store")
local UI = require("bos_ui")
local S = UI.S

local Page = {}

Page.VERSION = "1.47.0"

-- Dispatcher's sub-menus edit tables in place and flag `caller.updated`.
local saver = setmetatable({}, { __newindex = function() Store.save() end })

local function readerToolbar()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local ui = ReaderUI and ReaderUI.instance
    return ui and ui.bookshelfos and ui.bookshelfos.toolbar
end

local function refreshHome()
    UIManager:nextTick(function() require("bos_home").refresh() end)
end

--- A radio page: choices = { { key, text, description }, ... }.
local function radios(key, choices, on_change)
    local items = {}
    for _i, c in ipairs(choices) do
        table.insert(items, {
            text = c.text,
            description = c.description,
            right_widget_func = c.widget,
            radio = true,
            checked_func = function() return Store.get(key) == c.key end,
            callback = function()
                Store.set(key, c.key)
                if on_change then on_change(c.key) end
            end,
        })
    end
    return items
end

local function choiceName(key, choices)
    local v = Store.get(key)
    for _i, c in ipairs(choices) do if c.key == v then return c.short or c.text end end
end

local function toggle(key, text, description, on_change, extra)
    local item = {
        text = text,
        description = description,
        checked_func = function() return Store.get(key) ~= false end,
        callback = function()
            Store.set(key, Store.get(key) == false)
            if on_change then on_change() end
        end,
    }
    for k, v in pairs(extra or {}) do item[k] = v end
    return item
end

-- ---------------------------------------------------------------------------
-- A small page with the area that opens the reading toolbar shaded
-- ---------------------------------------------------------------------------

local ZoneIcon = require("ui/widget/widget"):extend{ zone = "medium" }

local ZONE_FRAC = { narrow = { 1/3, 1/3 }, medium = { 1/4, 1/2 }, wide = { 1/8, 3/4 } }

function ZoneIcon:getSize() return Geom:new{ w = S(30), h = S(40) } end

function ZoneIcon:paintTo(bb, x, y)
    local w, h = S(30), S(40)
    local t = math.max(1, S(1.5))
    bb:paintRect(x, y, w, h, UI.BLACK)
    bb:paintRect(x + t, y + t, w - 2 * t, h - 2 * t, UI.WHITE)
    local f = ZONE_FRAC[self.zone]
    if f then
        bb:paintRect(x + math.floor(w * f[1]), y + math.floor(h / 8), math.floor(w * f[2]),
            math.floor(h * 3 / 4), UI.DARK)
    end
    if self.edges then
        bb:paintRect(x + t, y + t, w - 2 * t, math.floor(h / 8), UI.LIGHT)
        bb:paintRect(x + t, y + h - t - math.floor(h / 8), w - 2 * t, math.floor(h / 8), UI.LIGHT)
    end
end

-- ---------------------------------------------------------------------------
-- Choosing controls (home chips / Quick Settings tiles)
-- ---------------------------------------------------------------------------

local SURFACE = {
    home = { thing = _("chip"), things = _("chips"),
             defaults = _("Light, Wi-Fi and Settings."),
             after = refreshHome },
    qs = { thing = _("tile"), things = _("tiles"),
           defaults = _("Wi-Fi, Night, Rotate and Refresh.") },
}

local function holdPage(surface, c)
    local holds = Controls.holds(surface)
    local default_name = c.hold and c.hold["name_" .. surface]
    local sub = {
        {
            text = default_name and T(_("Default: %1"), default_name) or _("Default: nothing"),
            description = _("What this control does on its own when you hold it."),
            radio = true,
            checked_func = function()
                local t = holds[c.id]
                if type(t) ~= "table" then return true end
                for k, _v in pairs(t) do if k ~= "settings" then return false end end
                return true
            end,
            callback = function()
                holds[c.id] = nil
                Store.save()
            end,
            separator = true,
        },
        { heading = _("Or any KOReader action") },
    }
    local picks = {}
    Dispatcher:addSubMenu(saver, picks, holds, c.id)
    -- keep the categories: drop "Nothing" (that's "Default" here) and the
    -- trailing Execute / QuickMenu entries, which don't apply to a long-press
    local cut
    for i, item in ipairs(picks) do
        if item.text_func and i > 1 then cut = i break end
    end
    if cut then for i = #picks, cut, -1 do table.remove(picks, i) end end
    table.remove(picks, 1)
    for _i, item in ipairs(picks) do table.insert(sub, item) end
    return sub
end

local function arrange(surface)
    local SortWidget = require("ui/widget/sortwidget")
    local list = {}
    for _i, c in ipairs(Controls.shown(surface)) do
        table.insert(list, { text = c.spacer and ("\u{2014}\u{2014}  " .. _("Spacer") .. "  \u{2014}\u{2014}") or c.name,
                             orig_item = c.id })
    end
    if #list < 2 then
        UIManager:show(InfoMessage:new{ text = T(_("Add at least two %1 first."), SURFACE[surface].things) })
        return
    end
    UIManager:show(SortWidget:new{
        title = surface == "home" and _("Order of the chips (left to right)")
                                   or _("Order of the tiles (left to right, top to bottom)"),
        item_table = list,
        callback = function()
            local ids = {}
            for _i, it in ipairs(list) do table.insert(ids, it.orig_item) end
            -- chosen but unavailable here keep their place at the end
            for _i, id in ipairs(Controls.ids(surface)) do
                local found = false
                for _j, x in ipairs(ids) do if x == id then found = true end end
                if not found then table.insert(ids, id) end
            end
            Controls.setIds(surface, ids)
            if SURFACE[surface].after then SURFACE[surface].after() end
        end,
    })
end


-- ---------------------------------------------------------------------------
-- Your own shortcuts: a plugin's menu entry, or any KOReader action
-- ---------------------------------------------------------------------------

local SURFACE_NAME = { home = _("Home chips"), qs = _("Quick Settings tiles") }

local function afterAll()
    refreshHome()
end

local function addTo(surface, id)
    if not Controls.isOn(surface, id) then Controls.toggle(surface, id) end
    afterAll()
end

local function glyphWidget(key)
    return function()
        local TextWidget = require("ui/widget/textwidget")
        return TextWidget:new{ text = UI.GLYPH[key] or "", face = UI.symbolFace(UI.ptForPx(S(22))) }
    end
end

local function customPage(d)
    local sub = {
        {
            text = _("Name"),
            description = _("What the chip or tile says. Empty: the plugin's or action's own name."),
            mandatory_func = function() return Controls.customName(d) end,
            keep_menu_open = true,
            callback = function(tm)
                local InputDialog = require("ui/widget/inputdialog")
                local dlg
                dlg = InputDialog:new{
                    title = _("Shortcut name"),
                    input = d.name or "",
                    input_hint = Controls.customName(d),
                    buttons = { {
                        { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
                        { text = _("Save"), is_enter_default = true, callback = function()
                            local v = dlg:getInputText()
                            d.name = (v and v ~= "") and v or nil
                            Store.save()
                            UIManager:close(dlg)
                            afterAll()
                            if tm then tm:updateItems() end
                        end },
                    } },
                }
                UIManager:show(dlg)
                dlg:onShowKeyboard()
            end,
        },
        {
            text = _("Icon"),
            description = _("The symbol on the chip or tile."),
            right_widget_func = glyphWidget(d.glyph or "puzzle"),
            sub_item_table_func = function()
                local icons = {}
                for _i, key in ipairs(Controls.GLYPHS) do
                    table.insert(icons, {
                        text = key:gsub("^%l", string.upper),
                        right_widget_func = glyphWidget(key),
                        radio = true,
                        checked_func = function() return (d.glyph or "puzzle") == key end,
                        callback = function() d.glyph = key Store.save() afterAll() end,
                    })
                end
                return icons
            end,
        },
    }
    if d.kind == "action" then
        table.insert(sub, {
            text = _("Action"),
            description = _("What tapping it does: any KOReader action, including the ones plugins add."),
            mandatory_func = function() return Controls.actionName(d.action) or _("none") end,
            sub_item_table_func = function()
                local picks = {}
                local caller = setmetatable({}, { __newindex = function() Store.save() afterAll() end })
                Dispatcher:addSubMenu(caller, picks, d, "action")
                local cut
                for i, item in ipairs(picks) do
                    if item.text_func and i > 1 then cut = i break end
                end
                if cut then for i = #picks, cut, -1 do table.remove(picks, i) end end
                table.remove(picks, 1) -- "Nothing"
                return picks
            end,
        })
    else
        table.insert(sub, {
            text = _("Plugin"),
            description = _("Tap runs its entry in KOReader's menu (or opens its page here). Hold does what holding the entry does, often its settings."),
            mandatory = d.plugin_name or d.plugin,
            enabled = false,
        })
    end
    table.insert(sub, { heading = _("Where it shows") })
    for _i, surface in ipairs{ "home", "qs" } do
        table.insert(sub, {
            text = SURFACE_NAME[surface],
            checked_func = function() return Controls.isOn(surface, d.id) end,
            callback = function() Controls.toggle(surface, d.id) afterAll() end,
        })
    end
    table.insert(sub, {
        text = _("Remove this shortcut"),
        separator = false,
        keep_menu_open = true,
        callback = function(tm)
            UIManager:show(ConfirmBox:new{
                text = T(_("Remove the shortcut \"%1\"?"), Controls.customName(d)),
                ok_text = _("Remove"),
                ok_callback = function()
                    Controls.removeCustom(d.id)
                    afterAll()
                    if tm and tm.backToUpperMenu then tm:backToUpperMenu() end
                end,
            })
        end,
    })
    return sub
end

local function newPluginPage(surface)
    local list = Controls.pluginEntries()
    local sub = {}
    for _i, e in ipairs(list) do
        table.insert(sub, {
            text = e.name,
            description = e.plugin and T(_("From the %1 plugin."), e.plugin) or nil,
            keep_menu_open = true,
            callback = function(tm)
                local d = Controls.newCustom{ kind = "plugin", plugin = e.key, plugin_name = e.name }
                addTo(surface, d.id)
                UIManager:show(InfoMessage:new{ timeout = 2,
                    text = T(_("%1 added to the %2."), e.name, SURFACE_NAME[surface]:lower()) })
                if tm and tm.backToUpperMenu then tm:backToUpperMenu() end
            end,
        })
    end
    if #sub == 0 then
        table.insert(sub, { text = _("No plugins with a menu entry here."), enabled = false })
    end
    return sub
end

local function newActionPage(surface)
    local pending = { action = nil }
    local picks = {}
    local caller = setmetatable({}, { __newindex = function()
        if type(pending.action) == "table" and next(pending.action) ~= nil then
            local d = Controls.newCustom{ kind = "action", action = pending.action }
            pending.action = nil
            addTo(surface, d.id)
            UIManager:show(InfoMessage:new{ timeout = 2,
                text = T(_("%1 added to the %2."), Controls.customName(d), SURFACE_NAME[surface]:lower()) })
        end
    end })
    Dispatcher:addSubMenu(caller, picks, pending, "action")
    local cut
    for i, item in ipairs(picks) do
        if item.text_func and i > 1 then cut = i break end
    end
    if cut then for i = #picks, cut, -1 do table.remove(picks, i) end end
    table.remove(picks, 1)
    return picks
end

local function customItems(surface)
    local items = {
        { heading = _("Your own shortcuts") },
        {
            text = _("Add a plugin…"),
            description = _("Any plugin with an entry in KOReader's menu. Tap runs it; hold opens what holding its entry does (often its settings)."),
            page_title = _("Add a plugin"),
            sub_item_table_func = function() return newPluginPage(surface) end,
        },
        {
            text = _("Add a KOReader action…"),
            description = _("Any action KOReader or a plugin offers for gestures, as a shortcut."),
            page_title = _("Add an action"),
            sub_item_table_func = function() return newActionPage(surface) end,
        },
        {
            text = _("Edit your shortcuts"),
            description = _("Name, icon, action, where each shows, or remove it."),
            mandatory_func = function() return tostring(#Controls.customs()) end,
            sub_item_table_func = function()
                local sub = {}
                for _i, d in ipairs(Controls.customs()) do
                    table.insert(sub, {
                        text = Controls.customName(d),
                        right_widget_func = glyphWidget(d.glyph or "puzzle"),
                        page_title = Controls.customName(d),
                        sub_item_table_func = function() return customPage(d) end,
                    })
                end
                if #sub == 0 then
                    table.insert(sub, { text = _("No shortcuts of your own yet."), enabled = false })
                end
                return sub
            end,
        },
    }
    return items
end

local function controlItems(surface)
    local spec = SURFACE[surface]
    local items = {}
    table.insert(items, { heading = T(_("%1 (tap to add or remove)"), spec.things:gsub("^%l", string.upper)) })
    for _i, c in ipairs(Controls.candidates(surface)) do
        local ok, avail = pcall(c.available)
        table.insert(items, {
            text = c.name,
            description_func = function()
                local d = c.says and c.says[surface] or ""
                if Controls.isOn(surface, c.id) then
                    d = d .. " " .. T(_("Hold: %1."), Controls.holdName(surface, c))
                end
                if not (ok and avail) then
                    d = d .. " " .. (surface == "qs" and _("(Only in a book.)") or _("(Not on this device.)"))
                end
                return d
            end,
            checked_func = function() return Controls.isOn(surface, c.id) end,
            callback = function()
                Controls.toggle(surface, c.id)
                if spec.after then spec.after() end
            end,
        })
    end
    for _i, it in ipairs(customItems(surface)) do table.insert(items, it) end
    table.insert(items, { heading = _("Arrange") })
    table.insert(items, {
        text = T(_("Order of the %1…"), spec.things),
        description = surface == "home"
            and _("The chips sit at the right of the shelf, in this order from left to right.")
            or _("The tiles fill rows of four, in this order."),
        keep_menu_open = true,
        callback = function() arrange(surface) end,
    })
    if surface == "home" then
        table.insert(items, {
            text = _("Add a spacer"),
            description = _("Splits the bar: put it after the chips you want on the left (in the order above). Time on the left, the rest on the right, for example."),
            keep_menu_open = true,
            mandatory_func = function()
                local n = 0
                for _i, id in ipairs(Controls.ids("home")) do if Controls.isSpacer(id) then n = n + 1 end end
                return n > 0 and tostring(n) or nil
            end,
            callback = function(tm)
                Controls.addSpacer("home")
                refreshHome()
                if tm then tm:updateItems() end
                arrange("home")
            end,
        })
        table.insert(items, {
            text = _("Remove the spacers"),
            enabled_func = function()
                for _i, id in ipairs(Controls.ids("home")) do if Controls.isSpacer(id) then return true end end
                return false
            end,
            keep_menu_open = true,
            callback = function(tm)
                Controls.removeSpacers("home")
                refreshHome()
                if tm then tm:updateItems() end
            end,
        })
    end
    table.insert(items, {
        text = _("Long-press actions"),
        description = T(_("What holding each %1 does: its own default, or any KOReader action."), spec.thing),
        -- (Settings search finds this row, not every action under every control)
        stui_search_shallow = true,
        sub_item_table_func = function()
            local sub = {}
            for _i, c in ipairs(Controls.shown(surface)) do
                if not c.spacer then table.insert(sub, {
                    text = c.name,
                    page_title = T(_("Hold %1"), c.name),
                    mandatory_func = function() return Controls.holdName(surface, c) end,
                    sub_item_table_func = function() return holdPage(surface, c) end,
                }) end
            end
            if #sub == 0 then
                table.insert(sub, { text = T(_("No %1 chosen yet."), spec.things), enabled = false })
            end
            return sub
        end,
    })
    table.insert(items, {
        text = T(_("Reset the %1"), spec.things),
        description = T(_("Back to %1 with their own long-presses."), spec.defaults),
        keep_menu_open = true,
        callback = function(tm)
            Controls.reset(surface)
            if spec.after then spec.after() end
            if tm then tm:updateItems() end
        end,
    })
    return items
end

local function countText(surface)
    local n = 0
    for _i, c in ipairs(Controls.shown(surface)) do if not c.spacer then n = n + 1 end end
    return T(n == 1 and _("%1 control") or _("%1 controls"), n)
end

-- ---------------------------------------------------------------------------
-- The pages
-- ---------------------------------------------------------------------------

local HOME_SWIPE = {
    { key = "summary", text = _("Reading summary"),
      description = _("Today's reading, your streak and your recent books with the time spent on each.") },
    { key = "settings", text = _("Settings"), short = _("Settings"),
      description = _("This Settings app. (The ⚙ chip opens it too, if you keep it.)") },
    { key = "menu", text = _("KOReader's menu"), short = _("KOReader menu"),
      description = _("KOReader's original pull-down menu with its tabs of icons.") },
}

local READER_SWIPE = {
    { key = "qs", text = _("Quick Settings"),
      description = _("Wi-Fi, night mode and other tiles, brightness and warmth, and All settings.") },
    { key = "settings", text = _("Settings"),
      description = _("This Settings app.") },
    { key = "menu", text = _("KOReader's menu"), short = _("KOReader menu"),
      description = _("KOReader's original pull-down menu with its tabs of icons.") },
}

local ZONES = {
    { key = "narrow", text = _("A narrow column"), short = _("Narrow"),
      description = _("Only the middle third of the page opens the toolbar. Taps either side of it turn pages."),
      widget = function() return ZoneIcon:new{ zone = "narrow" } end },
    { key = "medium", text = _("The middle half"), short = _("Middle half"),
      description = _("The middle half of the page opens the toolbar; the outer quarters turn pages."),
      widget = function() return ZoneIcon:new{ zone = "medium" } end },
    { key = "wide", text = _("Most of the page"), short = _("Most"),
      description = _("Everything except a strip down each side opens the toolbar. Tap the strips to turn pages."),
      widget = function() return ZoneIcon:new{ zone = "wide" } end },
    { key = "off", text = _("Never"), short = _("Never"),
      description = _("Taps in the middle only turn pages, as in KOReader. The top and bottom edges can still open it (below)."),
      widget = function() return ZoneIcon:new{ zone = "off", edges = true } end },
}

local STATS_BUTTON = {
    { key = "panel", text = _("The stats panel"), short = _("Panel"),
      description = _("This chapter, the next one and the whole book, in a panel under the toolbar.") },
    { key = "koreader", text = _("KOReader's book statistics"), short = _("KOReader"),
      description = _("KOReader's full statistics screen for this book.") },
}

local function homeItems()
    return {
        toggle("home_status_bar", _("Show the status bar"),
            _("The row of chips across the top of the shelf. Off: the shelf gets that space back."), refreshHome),
        toggle("home_chip_labels", _("Names on the chips"),
            _("Show each chip's name next to its icon (LIGHT, WI-FI…). Off: icons only, like Kobo."), refreshHome,
            { checked_func = function() return Store.get("home_chip_labels") == true end,
              callback = function()
                  Store.set("home_chip_labels", not Store.get("home_chip_labels"))
                  refreshHome()
              end }),
        unpack(controlItems("home")),
    }
end

local function summaryItems()
    local items = {
        toggle("summary_stats", _("Reading figures"),
            _("Today, the last 7 days, your streak and the books you've read this year, from KOReader's reading statistics. Tap them for Insights.")),
        toggle("summary_badges", _("Time on each cover"),
            _("A small badge on each recent book with the time you've spent reading it.")),
        toggle("summary_words", _("Words to review"),
            _("The next word due in your vocabulary builder, with Got it and Forgot right there.")),
        { heading = _("Recent books") },
    }
    for _i, n in ipairs{ 3, 4, 5, 6 } do
        table.insert(items, {
            text = T(_("%1 books"), n),
            radio = true,
            checked_func = function() return (Store.get("summary_books") or 4) == n end,
            callback = function() Store.set("summary_books", n) end,
        })
    end
    table.insert(items, { heading = _("Try it") })
    table.insert(items, {
        text = _("Open the reading summary"),
        description = _("Closes Settings and opens it, as swiping down on home does."),
        callback = function()
            UIManager:nextTick(function() require("bos_summary").show() end)
        end,
    })
    return items
end

local function qsItems()
    local items = controlItems("qs")
    table.insert(items, { heading = _("Light") })
    table.insert(items, toggle("qs_brightness", _("Brightness slider"),
        _("A brightness slider under the tiles.")))
    table.insert(items, toggle("qs_warmth", _("Warmth slider"),
        _("A warmth slider under the tiles, on devices with warm light."), nil,
        { enabled_func = function() return UI.Light.hasWarmth() end }))
    return items
end

local function toolbarItems()
    local function rezone() local tb = readerToolbar() if tb then tb:registerZones() end end
    return {
        { heading = _("Opening it") },
        {
            text = _("Tapping the middle of the page"),
            description = _("How much of the middle of the page opens the toolbar. The shaded part of each picture is where to tap."),
            mandatory_func = function() return choiceName("toolbar_zone", ZONES) end,
            sub_item_table_func = function() return radios("toolbar_zone", ZONES, rezone) end,
        },
        toggle("toolbar_edges", _("Tapping the top or bottom edge"),
            _("Tapping near the top or bottom of the page opens the toolbar too. Off: the top opens what swiping down opens, and the bottom opens the text sheet.")),
        { heading = _("What it shows") },
        {
            text = _("The STATS button"),
            description = _("What STATS opens. Holding it always opens KOReader's statistics."),
            mandatory_func = function() return choiceName("stats_button", STATS_BUTTON) end,
            sub_item_table_func = function() return radios("stats_button", STATS_BUTTON) end,
        },
    }
end

--- Themes: the whole interface in one of six looks. Takes effect after a
--- restart (the theme is read once, at start), which it offers at once.
function Page.themeItems()
    local Theme = require("bos_theme")
    local items = { { heading = _("The whole interface in one look") } }
    for _i, id in ipairs(Theme.ORDER) do
        local th = Theme.THEMES[id]
        table.insert(items, {
            text = th.name,
            description = th.desc,
            radio = true,
            keep_menu_open = true,
            checked_func = function() return (Store.get("theme") or "retro") == id end,
            callback = function(tm)
                if (Store.get("theme") or "retro") == id then return end
                Store.set("theme", id)
                if tm and tm.updateItems then tm:updateItems() end
                if Theme.id() == id then return end -- back to the one in use
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = T(_("%1 is set. KOReader needs to restart to show it everywhere.\n\nRestart now?"), th.name),
                    ok_text = _("Restart"),
                    cancel_text = _("Later"),
                    ok_callback = function() UIManager:restartKOReader() end,
                })
            end,
        })
    end
    table.insert(items, { heading = _("Note") })
    table.insert(items, { text = _("Themes change everything ShelfTechUI restyles: its own screens, home, Glimpse, the store, and KOReader's search, dictionary, text sheet, pop-ups, lists and menus. The book's own page keeps your reading font."), enabled = false })
    return items
end

--- Home's own settings (the shelves' menu, KOReader tab "bookshelf_tab"),
--- spread through the Home section under plain headings, as if they'd
--- always been there: no separate "Bookshelf" menu inside it. Whatever
--- isn't recognised still shows (under More), so nothing's lost when a row
--- is added upstream.
local function plainText(it)
    local t = it.text
    if t == nil and it.text_func then
        local ok, r = pcall(it.text_func)
        t = ok and r or nil
    end
    if type(t) ~= "string" then return nil end
    -- (the menu's icon glyph in front: private-use characters, then spaces)
    return (t:gsub("^[\xEE\xEF][\x80-\xBF][\x80-\xBF]%s*", ""))
end

local function plainRow(it, text)
    local c = {}
    for k, v in pairs(it) do c[k] = v end
    c.text_func = nil
    c.text = text or plainText(it)
    if it.text_func and not text then
        local f = it.text_func
        c.text = nil
        c.text_func = function()
            local r = f()
            return type(r) == "string" and (r:gsub("^[\xEE\xEF][\x80-\xBF][\x80-\xBF]%s*", "")) or r
        end
    end
    c.separator = nil
    return c
end

-- where each of the shelves' own settings goes (by its English text, or the
-- start of it: some carry a value, "Modules: Off")
local SHELF_GROUPS = {
    { heading = "Shelves", rows = { "Edit shelves", "Adjust shelf/top panel size" } },
    { heading = "Top panel", rows = { "Status line", "Edit top panel content", "Modules" } },
    { heading = "Covers and lists", rows = { "Cover display", "List view" } },
    { heading = "_look", rows = { "Text size", "Home font", "Image contrast" } },
    { heading = "Library", rows = { "Library & search", "Hardcover enrichment" } },
    { heading = "More", rows = { "Behavior", "Advanced" } },
}

function Page.foldShelves(home, tabs, used, pick)
    local tab = tabs.bookshelf_tab
    local rows = {}
    local to_files
    if tab then
        used.bookshelf_tab = true
        home.tabs = home.tabs or {}
        table.insert(home.tabs, tab)
        for _i, it in ipairs(tab) do
            local t = plainText(it)
            if it.sub_item_table_func and t == _("Settings") then
                -- the settings page: its rows, lifted out of it
                local ok, sub = pcall(it.sub_item_table_func)
                if ok and type(sub) == "table" then
                    for _j, c in ipairs(sub) do
                        if type(c) == "table" and plainText(c) then rows[#rows + 1] = c end
                    end
                end
            elseif t and it.text_func and not it.sub_item_table and not it.sub_item_table_func and it.callback
                and (t == _("Go to the file browser") or t == _("Go to home")) then
                to_files = it
            elseif t and t ~= "KOMenu:separator" then
                rows[#rows + 1] = it
            end
        end
    end
    local taken = {}
    local function take(name)
        local want = _(name)
        for i, it in ipairs(rows) do
            local t = not taken[i] and plainText(it)
            if t and (t == want or t:sub(1, #want + 1) == want .. ":" or t:sub(1, #want) == want and t:find("\xE2\x80\xA6$")) then
                taken[i] = true
                return it
            end
        end
    end
    -- "Start menu" (where it opens, how wide) beside the start menu's entries
    local sm = take("Start menu")
    home._start_menu = sm and plainRow(sm, _("Start menu position")) or nil
    for _g, g in ipairs(SHELF_GROUPS) do
        local found = {}
        for _r, name in ipairs(g.rows) do
            local it = take(name)
            if it then
                local row = plainRow(it)
                if name == "Status line" then
                    -- (with ShelfTechUI's icon row on, that's what the top
                    -- panel shows, and edits to this line didn't show: the
                    -- switch is put beside it, and the line is only edited
                    -- when it's the one shown)
                    local Status = require("bos_status")
                    found[#found + 1] = {
                        text = _("Status line with icons"),
                        description = _("The status line as ShelfTechUI's icons, here and in the reading toolbar, Quick Settings, the reading summary and Settings: the time, the light, Wi-Fi and the battery. Off: your own line, made below (tap it to edit it)."),
                        checked_func = function() return Status.enabled() end,
                        callback = function()
                            Store.set("status_icons", not Status.enabled())
                            pcall(function() require("bos_home").refresh() end)
                        end,
                    }
                    local own_enabled = row.enabled_func
                    row.enabled_func = function()
                        if Status.enabled() then return false end
                        return own_enabled == nil or own_enabled()
                    end
                    row.description = _("Your own status line, of tokens (the time, the battery, what you're reading…). Shown when Status line with icons is off.")
                end
                found[#found + 1] = row
            end
        end
        if g.heading == "Top panel" then
            -- (ShelfTechUI: how the cover shows your progress)
            local STYLES = { { "circle", _("Circle") }, { "jigsaw", _("Jigsaw") } }
            local function now() return Store.get("cover_progress") or "circle" end
            local sub = {}
            for _s, st in ipairs(STYLES) do
                sub[#sub + 1] = { text = st[2], radio = true,
                    checked_func = function() return now() == st[1] end,
                    callback = function()
                        Store.set("cover_progress", st[1])
                        pcall(function() require("bos_home").refresh() end)
                    end }
            end
            found[#found + 1] = {
                text_func = function()
                    for _s, st in ipairs(STYLES) do if st[1] == now() then return T(_("Cover progress: %1"), st[2]) end end
                end,
                description = _("How the cover in the top panel shows how far you've read. Circle: what's left is a pale circle that closes in on the centre. Jigsaw: the cover builds itself up a piece at a time."),
                sub_item_table = sub,
            }
        end
        if g.heading == "_look" then
            -- (how big and how sharp: Look's)
            home._to_look = found
        elseif g.heading == "Library" then
            table.insert(home.items, { heading = _("Library") })
            pick(home.items, { _("Library"), _("For you") })
            for _r, it in ipairs(found) do table.insert(home.items, it) end
        elseif g.heading == "More" then
            for i, it in ipairs(rows) do
                if not taken[i] then found[#found + 1] = plainRow(it) end
            end
            if #found > 0 then table.insert(home.items, { heading = _("More") }) end
            for _r, it in ipairs(found) do table.insert(home.items, it) end
        elseif #found > 0 then
            table.insert(home.items, { heading = _(g.heading) })
            for _r, it in ipairs(found) do table.insert(home.items, it) end
        end
    end
    -- ("Go to the file browser": at the end, with the file browser's settings)
    home._to_files = to_files and plainRow(to_files) or nil
end

--- The Settings app's sections, by what things are for:
---
---   HOME     the home screen and library (ShelfTechUI's, Bookshelf's, the file browser's)
---   READING  everything in a book (and KOReader's navigation and typesetting menus)
---   LOOK     the theme and how big, plus which KOReader screens are restyled
---   CONNECT  Transfer, the store, online picks
---   DEVICE   KOReader's own settings menu (light, screen, network, gestures…)
---   TOOLS    KOReader's tools and search menus
---   SYSTEM   history and favourites, help, about, reset, exit
---
--- A KOReader menu goes whole into its section under a heading, so nothing
--- is lost when KOReader or a plugin adds a row.
function Page.sections(plugin)
    local all = Page.items(plugin)
    local by = {}
    for _i, it in ipairs(all) do if it.text then by[it.text] = it end end
    -- what's placed already: a KOReader menu folded in later doesn't repeat it
    local placed = {}
    local function pick(out, names)
        for _i, n in ipairs(names) do
            if by[n] then table.insert(out, by[n]) placed[n] = true end
        end
    end
    -- Rows most people set once, if ever, out of the way: "More options" at
    -- the end of a section, holding them.
    local function moreOptions(rows)
        if #rows == 0 then return nil end
        return { text = _("More options"),
            description = _("Settings most people never need to change."),
            sub_item_table = rows }
    end
    -- KOReader's menus, by tab id
    local tabs, used = {}, {}
    for _i, tab in ipairs(plugin:tabs()) do
        local n = 0
        for _j, it in ipairs(tab) do if it.text ~= "KOMenu:separator" then n = n + 1 end end
        if n > 0 and tab.id then tabs[tab.id] = tab end
    end
    -- a KOReader row under a clearer name here (a copy: KOReader's own menu keeps its name)
    local function renamed(it, text)
        local c = {}
        for k, v in pairs(it) do c[k] = v end
        c.text, c.text_func = text, nil
        return c
    end
    local RENAME = {
        [_("Settings")] = { stui_home_fm = _("File browser settings"), stui_tools = _("Look-up settings") },
        [_("Device")] = { stui_device = _("Keyboard, time and more") },
    }
    local function fold(sec, id, heading)
        local tab = tabs[id]
        if not tab then return end
        used[id] = true
        sec.tabs = sec.tabs or {}
        table.insert(sec.tabs, tab)
        if heading then table.insert(sec.items, { heading = heading }) end
        for _i, it in ipairs(tab) do
            local t = it.text
            if not (t and placed[t]) then
                local r = t and RENAME[t] and RENAME[t][sec.rename_as or sec.id]
                table.insert(sec.items, r and renamed(it, r) or it)
            end
        end
    end

    local home = { id = "stui_home", name = _("Home"), icon = "home", items = {} }
    table.insert(home.items, { heading = _("Home screen") })
    pick(home.items, { _("Status bar"), _("Swipe down on home"), _("Reading summary"),
        _("Edge swipes on home") })
    local home_more = {}
    pick(home_more, { _("Swipe down from any screen") })
    table.insert(home.items, moreOptions(home_more))
    -- the start menu: its quote, and where its key sits
    local sm_items = {}
    pick(sm_items, { _("Quote on the sleep screen") })
    table.insert(home.items, { heading = _("Start menu") })
    for _i, it in ipairs(sm_items) do table.insert(home.items, it) end
    Page.foldShelves(home, tabs, used, pick)
    if home._start_menu then
        -- (right after the quote, under Start menu)
        for i, it in ipairs(home.items) do
            if it == sm_items[#sm_items] then table.insert(home.items, i + 1, home._start_menu) break end
        end
        home._start_menu = nil
    end
    -- KOReader's file browser (behind home): its settings are Developer
    -- settings', all but where KOReader starts
    local fm = { id = "stui_home", items = {}, rename_as = "stui_home_fm" }
    fold(fm, "filemanager_settings")
    fold(fm, "filemanager")
    if home._to_files then table.insert(fm.items, home._to_files) home._to_files = nil end
    home.tabs = home.tabs or {}
    for _i, t in ipairs(fm.tabs or {}) do table.insert(home.tabs, t) end
    for i = #fm.items, 1, -1 do
        local t = fm.items[i].text or (fm.items[i].text_func and fm.items[i].text_func()) or ""
        if t:find(_("Start with"), 1, true) == 1 then
            table.insert(home.items, 2, table.remove(fm.items, i))
        end
    end

    local reading = { id = "stui_reading", name = _("Reading"), icon = "book.opened", items = { { heading = _("In a book") } } }
    pick(reading.items, { _("Reading toolbar"), _("Quick Settings"), _("Swipe down in a book"), _("Glimpse") })
    local reading_more = {}
    pick(reading_more, { _("Handles on a selection"), _("Progress sync in the background") })
    table.insert(reading.items, moreOptions(reading_more))
    fold(reading, "navi", _("Navigation"))
    fold(reading, "typeset", _("Typesetting"))
    table.insert(reading.items, { heading = _("Your reading") })
    table.insert(reading.items, { text = _("Insights"),
        description = _("Your reading in numbers: books, pages, ratings, the days and hours you read, the year's goal."),
        callback = function() require("bos_insights_app").open() end })
    table.insert(reading.items, { text = _("My words"),
        description = _("The words you've looked up, with the line you met each in, and their review."),
        callback = function() require("bos_dict").words() end })
    for _i, it in ipairs(require("bos_wrapped").settingsItems()) do table.insert(reading.items, it) end

    local look = { id = "stui_look", name = _("Look"), icon = "appbar.contrast", items = Page.themeItems() }
    -- (the note at the end of the themes moves under the fine-tuning)
    local note = table.remove(look.items)
    local note_heading = table.remove(look.items)
    table.insert(look.items, { heading = _("Fine-tuning") })
    for _i, it in ipairs(home._to_look or {}) do table.insert(look.items, it) end
    home._to_look = nil
    pick(look.items, { _("Interface size") })
    table.insert(look.items, {
        text = _("Paper texture"),
        description = _("A scatter of grey dots on the white of every screen, as on paper (Paper dots' Random style), with how many and how dark. Text, covers and lines are left alone."),
        mandatory_func = function() return Store.get("paper_dots") == true and _("On") or _("Off") end,
        callback = function()
            local UIm = require("ui/uimanager")
            local Paper = require("bos_paper")
            UIm:show(UI.ChipMenu:new{ centered = true, width = math.min(UI.S(440), require("device").screen:getWidth() - UI.S(40)),
                build = function(menu, w)
                    local rows = { UI.CheckRow:new{ width = w, text = _("Paper texture"),
                        checked = function() return Store.get("paper_dots") == true end,
                        toggle = function()
                            Store.set("paper_dots", Store.get("paper_dots") ~= true or nil)
                            UIm:setDirty("all", "full")
                        end } }
                    for _i, k in ipairs{ { "density", _("Density") }, { "contrast", _("Contrast") } } do
                        table.insert(rows, UI.MenuTitle:new{ width = w, text = k[2] })
                        table.insert(rows, UI.LightSlider:new{ ctl = Paper.control(k[1]), width = w,
                            value = "level", step = 10, show_label = false })
                    end
                    return rows
                end,
                on_close = function() UIm:setDirty("all", "full") end })
        end,
    })
    table.insert(look.items, note_heading)
    table.insert(look.items, note)

    -- Discover: finding and getting books, and the readers you follow (the
    -- network itself, Wi-Fi and Transfer, is Device's). Its id stays
    -- stui_connect (the store's "Libraries, formats and language" opens it).
    local connect = { id = "stui_connect", name = _("Discover"), icon = "star.full", items = {
        { heading = _("Store") },
        {
            text = _("Open the store"),
            description = _("Search the libraries as you type, browse their shelves, and download."),
            enabled_func = function() return require("bos_online").bookdrop() ~= nil end,
            callback = function() require("bos_store").open() end,
        },
    } }
    do
        -- which libraries, formats and language the store asks for
        local bd = require("bos_online").bookdrop()
        local okB, rows = pcall(function() return bd and bd.settingsItems and bd:settingsItems() or {} end)
        for _i, it in ipairs(okB and rows or {}) do
            table.insert(connect.items, it)
            if _i == 1 then
                -- right after the built-in libraries: yours
                table.insert(connect.items, {
                    text = _("Your libraries"),
                    description = _("Libraries you've added by their address: catalogues (OPDS), each with a shelf in the store, and websites searched through their own search. All are asked when you search."),
                    mandatory_func = function()
                        local n = #require("bos_store_libs").list()
                        return n == 0 and _("None") or tostring(n)
                    end,
                    sub_item_table_func = function() return require("bos_store").libraryItems() end,
                })
                -- the order they're asked in and listed by
                table.insert(connect.items, {
                    text = _("Library priority"),
                    description = _("Your libraries in order, built-in and added. The first ones are asked first, win ties in Best match, and come first in the By library sort. Tap a library to move it."),
                    mandatory_func = function()
                        local P = require("bookdrop_catalog_provider")
                        local first = P.order()[1]
                        return P.hasOwnOrder() and first and (P.sources[first] or first) or _("Default")
                    end,
                    sub_item_table_func = function() return require("bos_store").priorityItems() end,
                })
            end
        end
    end
    table.insert(connect.items, { heading = _("Hardcover") })
    table.insert(connect.items, {
        text = _("Hardcover"), hc_page = true,
        description = _("hardcover.app, inside home: Want to read is a shelf, what you're reading there joins Reading, your stars and shelves go there as you read, the readers you follow are a key on home's bar (their libraries and figures in Insights), and the store opens on what's popular there."),
        mandatory_func = function()
            local HC = require("bos_hardcover")
            local u = HC.user()
            return HC.signedIn() and (u and (u.name or u.username) or _("On")) or _("Sign in")
        end,
        sub_item_table_func = function() return require("bos_hardcover_ui").settingsItems() end,
    })
    table.insert(connect.items, { heading = _("Recommendations") })
    do
        -- online picks, lifted out of For you so they're one tap from here
        local fy = by[_("For you")]
        local sub = fy and fy.sub_item_table_func and fy.sub_item_table_func() or {}
        local lifted = { [_("Recommendations")] = true, [_("Get new recommendations now")] = true, [_("Want to read")] = true }
        for _i, it in ipairs(sub) do
            if lifted[it.text] then table.insert(connect.items, it) end
        end
        -- (and not again under Home → For you)
        if fy and fy.sub_item_table_func then
            local orig = fy.sub_item_table_func
            local home_fy = {}
            for k, v in pairs(fy) do home_fy[k] = v end
            home_fy.sub_item_table_func = function()
                local out = {}
                for _i, it in ipairs(orig() or {}) do
                    if not lifted[it.text] then table.insert(out, it) end
                end
                return out
            end
            for i, it in ipairs(home.items) do if it == fy then home.items[i] = home_fy end end
        end
    end

    placed[_("Transfer")], placed[_("Bookdrop store")] = true, true

    local device = { id = "stui_device", name = _("Device"), icon = "appbar.settings", items = {} }
    fold(device, "setting", _("This device"))
    -- the network: Wi-Fi (KOReader's Network, lifted out of This device, and
    -- ours) and Transfer, which works over it
    do
        local Transfer = require("bos_transfer")
        local net
        for i, it in ipairs(device.items) do
            if it.text == _("Network") then net = table.remove(device.items, i) break end
        end
        table.insert(device.items, { heading = _("Wi-Fi and Transfer") })
        if net then table.insert(device.items, net) end
        table.insert(device.items, {
            text = _("Hide Wi-Fi progress messages"),
            description = _("KOReader's \"Scanning for networks…\", \"Turning on Wi-Fi…\", \"Connecting to network…\" and the like aren't shown: the Wi-Fi chip and status line say it; \"Error connecting to the network\" isn't shown either. Questions and the list of networks still show."),
            checked_func = function() return Store.get("wifi_quiet") ~= false end,
            callback = function() Store.set("wifi_quiet", Store.get("wifi_quiet") == false) end,
        })
        table.insert(device.items, {
            text = _("Transfer"),
            description = _("Send books to this device from a browser on the same Wi-Fi. Opening it turns it on and shows a QR code; its folder, code and timer are on the same page. Also a Quick Settings tile."),
            mandatory_func = function() return Transfer.isRunning() and _("On") or _("Off") end,
            callback = function() Transfer.show() end,
        })
    end
    if require("bos_usbdrive").available() then
        table.insert(device.items, { heading = _("USB drive") })
        table.insert(device.items, {
            text = _("Use as a USB drive"),
            description = _("For a computer: KOReader closes while the computer has the Kindle (it can't stay open: it lives on the drive), and opens again by itself when you eject it, where you were. Plug in first."),
            callback = function() require("bos_usbdrive").start(true) end,
        })
        local USB_PLUGGED = {
            { key = true, text = _("Ask"), description = _("USB drive, or just charge.") },
            { key = "drive", text = _("USB drive, without asking"), short = _("USB drive"),
              description = _("Straight into USB drive mode. When it can't tell what it's plugged into, it still asks.") },
            { key = false, text = _("Nothing"), description = _("Just charges. USB drive mode from the control or above.") },
        }
        table.insert(device.items, {
            text = _("Plugged into a computer"),
            description = _("What happens when the Kindle is plugged into a computer. A wall charger only charges: the Kindle tells them apart by whether the other end talks to it."),
            mandatory_func = function() return choiceName("usb_ask", USB_PLUGGED) end,
            sub_item_table_func = function() return radios("usb_ask", USB_PLUGGED) end,
        })
    end

    local tools = { id = "stui_tools", name = _("Tools"), icon = "appbar.tools", items = {} }
    fold(tools, "tools", _("Tools"))
    fold(tools, "search", _("Search and look up"))
    -- KOReader's plugins for books from elsewhere: Discover's, beside the store
    do
        local SERVICES = { [_("Calibre")] = true, [_("Cloud storage")] = true, [_("Cloud storage+")] = true,
            [_("Wallabag")] = true, [_("News downloader (RSS/Atom)")] = true, [_("OPDS catalog")] = true,
            [_("Calibre metadata search")] = true }
        local moved = {}
        for i = #tools.items, 1, -1 do
            local it = tools.items[i]
            if not it.heading and it.text and SERVICES[it.text] then table.insert(moved, 1, table.remove(tools.items, i)) end
        end
        if #moved > 0 then
            table.insert(connect.items, { heading = _("Other services") })
            for _k, it in ipairs(moved) do table.insert(connect.items, it) end
        end
    end

    local system = { id = "stui_system", name = _("System"), icon = "appbar.menu", items = {} }
    fold(system, "main", _("Shortcuts"))
    -- KOReader's Exit menu, opened out: each one tap, under its own heading
    for i, it in ipairs(system.items) do
        if it.text == _("Exit") and (it.sub_item_table or it.sub_item_table_func) then
            local sub = it.sub_item_table_func and it.sub_item_table_func() or it.sub_item_table or {}
            table.remove(system.items, i)
            table.insert(system.items, { heading = _("Power") })
            local said = {
                [_("Exit")] = _("Close KOReader."),
                [_("Restart KOReader")] = _("Close and open KOReader again."),
                [_("Sleep")] = _("Put the device to sleep."),
                [_("Power off")] = _("Turn the device off."),
                [_("Reboot the device")] = _("Restart the device."),
            }
            -- Exit last, as the end of the list
            local exit_item
            for _j, e in ipairs(sub) do
                if type(e) == "table" and e.text and e.text ~= "KOMenu:separator" then
                    e.description = e.description or said[e.text]
                    if e.text == _("Exit") then exit_item = e else table.insert(system.items, e) end
                end
            end
            if exit_item then table.insert(system.items, exit_item) end
            break
        end
    end
    -- KOReader's own "Update" (its OTA menu) sits in its main tab: it updates
    -- KOReader, not ShelfTechUI. Taken out of the shortcuts and put under
    -- Updates, after ShelfTechUI's, named for what it updates.
    local ko_update
    do
        local C_ = _.pgettext or function(_ctx, t) return _(t) end
        local names = { [C_("Application update | Menu", "Update")] = true, [_("Update")] = true }
        for i = #system.items, 1, -1 do
            local it = system.items[i]
            if not it.heading and names[it.text] then
                ko_update = table.remove(system.items, i)
                break
            end
        end
    end
    -- Updates at the top of System: ShelfTechUI's first, then KOReader's
    local upd = { { heading = _("Updates") } }
    for _i, it in ipairs(require("bos_update").settingsItems()) do table.insert(upd, it) end
    if ko_update then
        local k = renamed(ko_update, _("KOReader updates"))
        k.description = _("KOReader itself (not ShelfTechUI): KOReader's own updater, for a new KOReader version.")
        table.insert(upd, k)
    end
    for i = #upd, 1, -1 do table.insert(system.items, 1, upd[i]) end
    table.insert(system.items, { heading = _("ShelfTechUI") })
    -- the guides (bos_tour): any of them again
    table.insert(system.items, { text = _("Guides"),
        description = _("How to get around ShelfTechUI, and each new feature, shown over the screen itself. New ones ask once; here they're all, any time."),
        sub_item_table_func = function()
            local Tour, out = require("bos_tour"), {}
            for _i, g in ipairs(Tour.GUIDES) do
                out[#out + 1] = { text = g.name, keep_menu_open = false, callback = function() Tour.run(g.id) end }
            end
            return out
        end })
    pick(system.items, { _("About ShelfTechUI"), _("Reset all ShelfTechUI settings") })

    -- Developer settings: every switch that gives KOReader's original
    -- screen back in place of ShelfTechUI's (all on as it comes), kept out of
    -- the way of everyday settings
    local dev = { id = "stui_dev", name = _("Developer settings"), icon = "appbar.tools", items = {
        { heading = _("ShelfTechUI in place of KOReader's own") },
        { text = _("Off: KOReader's original comes back"), enabled = false },
        toggle("custom_nav", _("Contents, Notebook and Pages"),
            _("The toolbar's CONTENTS, NOTEBOOK and PAGES buttons open ShelfTechUI's own pages, and KOReader's skim bar becomes PAGES too. Off: KOReader's lists, page browser and skim bar.")),
    } }
    pick(dev.items, { _("ShelfTechUI text sheet"), _("Compact selection menu"), _("ShelfTechUI's book page") })
    table.insert(dev.items, toggle("words_look", _("My words"),
        _("KOReader's vocabulary builder opens as My words. Off: KOReader's own.")))
    table.insert(dev.items, toggle("koreader_news_off", _("Turn off KOReader's News downloader"),
        _("ShelfTechUI's News does its job, so KOReader's own News downloader isn't loaded (it downloaded every item into a folder of books). Off: it's loaded again. Either way, from the next time KOReader starts."),
        function() require("bos_news").offKOReaderNews() end))
    table.insert(dev.items, toggle("insights_look", _("Insights for reading progress"),
        _("KOReader's Reading progress (Reading statistics, and its gesture) opens Insights. Off: KOReader's own page.")))
    table.insert(dev.items, {
        text = _("ShelfTechUI keyboard"),
        description = _("KOReader's keyboard in ShelfTechUI's look: white rounded keys with a black outline on a white board, a pressed key black within its rounded shape. Everything it does stays KOReader's. Off: KOReader's keyboard as it comes. (Seen the next time the keyboard opens.)"),
        checked_func = function() return Store.get("keyboard_look") ~= "koreader" end,
        callback = function() Store.set("keyboard_look", Store.get("keyboard_look") ~= "koreader" and "koreader" or nil) end,
    })
    -- KOReader's file browser, behind home (Start with stays on Home)
    if #fm.items > 0 then
        table.insert(dev.items, { heading = _("KOReader's file browser") })
        for _i, it in ipairs(fm.items) do table.insert(dev.items, it) end
    end
    -- (KOReader's screens in your theme, one switch each)
    local screens = by[_("KOReader screens")]
    if screens and screens.sub_item_table_func then
        for _i, it in ipairs(screens.sub_item_table_func()) do
            if it.heading == _("In your theme") then it = { heading = _("KOReader's screens in your theme") } end
            table.insert(dev.items, it)
        end
        placed[_("KOReader screens")] = true
    end

    Page.tidy{ home = home, reading = reading, look = look, discover = connect, device = device,
        tools = tools, system = system, dev = dev }
    local sections = {}
    for _i, sec in ipairs{ home, reading, look, connect, device, tools, system, dev } do
        local rows = 0
        for _j, it in ipairs(sec.items) do if not it.heading then rows = rows + 1 end end
        if rows > 0 then table.insert(sections, sec) end
    end
    -- any other KOReader menu (a plugin's own tab) keeps a section of its own
    for _i, tab in ipairs(plugin:tabs()) do
        if tab.id and tabs[tab.id] == tab and not used[tab.id] then
            table.insert(sections, { id = tostring(tab.id), name = plugin:tabName(tab), icon = tab.icon, items = tab })
        end
    end
    return sections
end

-- ---------------------------------------------------------------- tidying

-- A row's name as shown (its text, or what its text_func says).
local function rowName(it)
    if type(it) ~= "table" or it.heading then return nil end
    if it.text then return it.text end
    if it.text_func then
        local ok, t = pcall(it.text_func)
        if ok then return t end
    end
end

-- The index of the first row whose name starts with one of `names`.
local function findRow(items, names)
    for i, it in ipairs(items) do
        local n = rowName(it)
        if n then
            for _j, want in ipairs(names) do
                if n:sub(1, #want) == want then return i end
            end
        end
    end
end

-- Rows taken out by name (in the order asked), each once.
local function takeRows(items, names)
    local out = {}
    for _i, n in ipairs(names) do
        local i = findRow(items, { n })
        if i then out[#out + 1] = table.remove(items, i) end
    end
    return out
end

local function findHeading(items, h)
    for i, it in ipairs(items) do if it.heading == h then return i end end
end

-- A heading with no rows under it (before the next heading or the end) goes.
local function dropEmptyHeadings(items)
    for i = #items, 1, -1 do
        if items[i].heading and (i == #items or items[i + 1].heading) then table.remove(items, i) end
    end
end

-- A KOReader row's children (its sub_item_table, built if it's a function).
local function children(it)
    if not it then return {} end
    if it.sub_item_table then return it.sub_item_table end
    if it.sub_item_table_func then
        local ok, t = pcall(it.sub_item_table_func)
        if ok and type(t) == "table" then return t end
    end
    return {}
end

local function submenu(text, description, rows, extra)
    local r = { text = text, description = description, sub_item_table = rows }
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end

--- The News page's own settings (also on the page: its trash can and ⚙).
local function newsItems()
    local News = require("bos_news")
    local rows = { { heading = _("Sources") } }
    for _i, src in ipairs(News.sources()) do
        rows[#rows + 1] = { text = src.name,
            checked_func = function()
                for _j, s2 in ipairs(News.sources()) do if s2.id == src.id then return s2.on end end
            end,
            callback = function() News.toggle(src.id) end }
    end
    rows[#rows + 1] = { heading = _("Refresh by itself") }
    for _i, src in ipairs(News.sources()) do
        rows[#rows + 1] = { text = src.name,
            description = _("Refreshed when the News page opens, as often as set below; otherwise only when you tap \u{27F3}. A refresh replaces the feed with what it lists now: unpinned items it no longer lists go from it."),
            checked_func = function() return News.auto(src.id) end,
            callback = function() News.setAuto(src.id, not News.auto(src.id)) end }
    end
    -- how often it looks
    local function everyName(m)
        if m == 0 then return _("Each time the page opens")
        elseif m < 60 then return T(_("Every %1 minutes"), m)
        elseif m == 60 then return _("Every hour")
        elseif m < 1440 then return T(_("Every %1 hours"), math.floor(m / 60))
        else return _("Once a day") end
    end
    local every = {}
    for _i, m in ipairs(News.EVERY) do
        every[#every + 1] = { text = everyName(m), radio = true,
            checked_func = function() return News.every() == m end,
            callback = function() Store.set("news_every", m) end }
    end
    rows[#rows + 1] = { heading = _("Home") }
    rows[#rows + 1] = { text = _("News shelf on home"),
        description = _("A NEWS shelf on home with the articles you've downloaded, after For you. The News page in the start menu has them either way."),
        checked_func = function() return News.hasTab() end,
        callback = function()
            News.setTab(not News.hasTab())
            refreshHome()
        end }
    rows[#rows + 1] = { heading = _("Checking") }
    rows[#rows + 1] = { text = _("How often"),
        description = _("How often feeds that refresh by themselves are checked when you open the News page (on Wi-Fi). \u{27F3} on the page refreshes at once."),
        mandatory_func = function() return everyName(News.every()) end,
        sub_item_table = every }
    rows[#rows + 1] = { heading = _("Deleting") }
    local KEEP = { { key = nil, text = _("Never") }, { key = 1, text = _("After a day") } }
    for _i, d in ipairs({ 3, 7, 14, 30 }) do KEEP[#KEEP + 1] = { key = d, text = T(_("After %1 days"), d) } end
    local subs = {}
    for _i, k in ipairs(KEEP) do
        subs[#subs + 1] = { text = k.text, radio = true,
            checked_func = function() return Store.get("news_keep_days") == k.key end,
            callback = function() Store.set("news_keep_days", k.key) end }
    end
    rows[#rows + 1] = { text = _("Delete downloaded articles"),
        description = _("Downloaded articles older than this are deleted from the device. Pinned ones stay. The feed isn't touched: an article still in it can be downloaded again."),
        mandatory_func = function()
            for _i, k in ipairs(KEEP) do if Store.get("news_keep_days") == k.key then return k.text end end
        end,
        sub_item_table = subs }
    rows[#rows + 1] = { text = _("Delete all news now"),
        description = _("Every news item, and the books made from them. Pinned items stay. Items the feeds still list come back on the next check, without their books."),
        keep_menu_open = true,
        callback = function()
            local UIm = require("ui/uimanager")
            UIm:show(require("ui/widget/confirmbox"):new{
                text = _("Delete all news items, and the books made from them? Pinned items stay."),
                ok_text = _("Delete"),
                ok_callback = function() News.purge() end,
            })
        end }
    return rows
end

--- Settings rearranged for finding things: misplaced rows moved, actions
--- and repeats left out (they're on home and in the menus), long lists into
--- one row each. Works on the built sections, by row name.
function Page.tidy(S)
    local home, reading, look, discover = S.home, S.reading, S.look, S.discover
    local device, tools, system, dev = S.device, S.tools, S.system, S.dev

    -- Home -----------------------------------------------------------
    -- the quote is the sleep screen's (Device)
    local quote = takeRows(home.items, { _("Quote on the sleep screen") })[1]
    -- the start menu is the News page: where it sits, and its news
    local h = findHeading(home.items, _("Start menu"))
    if h then
        home.items[h] = { heading = _("News page") }
        table.insert(home.items, h + 1, submenu(_("News"),
            _("Which sources the News page gets, and when its items are deleted."), nil,
            { sub_item_table_func = newsItems }))
    end
    -- status line: one row
    local i = findRow(home.items, { _("Status line with icons") })
    if i then
        local lines = takeRows(home.items, { _("Status line with icons"), _("Status line") })
        table.insert(home.items, i, submenu(_("Status line"),
            _("The line of figures in the top panel: ShelfTechUI's icons, or Home's own line of words."), lines))
    end
    -- a submenu holding one row: that row in its place (its name's start
    -- changed from `from` to `to`)
    local function lift(items, name, from, to)
        local k = findRow(items, { name })
        local only = k and children(items[k])
        if not (only and #only == 1) then return end
        local c, tf = {}, only[1].text_func
        for key, v in pairs(only[1]) do c[key] = v end
        if from then
            c.text, c.text_func = nil, function()
                local t = tf and tf() or only[1].text or ""
                return (t:gsub("^" .. from, to))
            end
        end
        items[k] = c
    end
    -- where the newspaper key sits in the dock; the covers' contrast
    lift(home.items, _("Start menu position"))
    lift(look.items, _("Image contrast"))
    -- gestures on home: one row, with Behavior's taps and gestures (its
    -- page-turn animation stays a row of its own; "Closing book
    -- notification" goes: a closing book is parked, never announced)
    local taps = {}
    local bi = findRow(home.items, { _("Behavior") })
    if bi then
        local beh = table.remove(home.items, bi)
        for _k, c in ipairs(children(beh)) do
            local n = rowName(c)
            if n and n:find(_("Page turn animation"), 1, true) == 1 then table.insert(home.items, bi, c)
            elseif n ~= _("Closing book notification") then taps[#taps + 1] = c end
        end
    end
    i = findRow(home.items, { _("Swipe down on home") })
    if i then
        local g = takeRows(home.items, { _("Swipe down on home"), _("Edge swipes on home"), _("More options") })
        -- (More options holds "Swipe down from any screen": its rows in here)
        local rows = {}
        for _j, it in ipairs(g) do
            if rowName(it) == _("More options") then
                for _k, c in ipairs(children(it)) do rows[#rows + 1] = c end
            else rows[#rows + 1] = it end
        end
        for _k, c in ipairs(taps) do rows[#rows + 1] = c end
        table.insert(home.items, i, submenu(_("Gestures on home"),
            _("Swiping down on home, from the edges and from any screen; tapping and holding books; switching home's gestures on and off."), rows))
    end
    -- the library: one row, under Shelves (its page, then its settings)
    h = findHeading(home.items, _("Library"))
    if h then
        local lib = takeRows(home.items, { _("Library & search"), _("Library"), _("For you") })
        table.remove(home.items, h)
        local rows = {}
        for _j, it in ipairs(lib) do
            local n = rowName(it)
            if n == _("Library") then
                local c = {}
                for k, v in pairs(it) do c[k] = v end
                c.text = _("Open the library")
                table.insert(rows, 1, c)
            elseif n == _("Library & search") then
                for _k, ch in ipairs(children(it)) do rows[#rows + 1] = ch end
            else
                rows[#rows + 1] = it
            end
        end
        local at = findHeading(home.items, _("Top panel")) or (#home.items + 1)
        if #rows > 0 then
            table.insert(home.items, at, submenu(_("Library"),
                _("Every book on one page; scanning books for their details, page counts, collections, how authors' names are written; and putting For you back."), rows))
        end
    end

    -- Reading --------------------------------------------------------
    i = findRow(reading.items, { _("Wrapped") })
    if i then
        local w = takeRows(reading.items, { _("Wrapped: this year"), _("Wrapped: last year"), _("Tell me in December"),
            _("Wrapped in the start menu"), _("Recap"), _("Books read as more than one copy") })
        table.insert(reading.items, i, submenu(_("Wrapped and Recap"),
            _("Your year in books, and each month's: open them, and how long Wrapped stays in the start menu."), w))
    end
    -- looking words up: Tools' settings, here
    local lookup = takeRows(tools.items, { _("Look-up settings") })[1]
    if lookup then
        table.insert(reading.items, { heading = _("Looking up words") })
        table.insert(reading.items, lookup)
    end

    -- Look -----------------------------------------------------------
    i = findRow(look.items, { _("Text size") })
    if i then
        local sz = takeRows(look.items, { _("Interface size"), _("Text size") })
        table.insert(look.items, i, submenu(_("Sizes"),
            _("How big everything is (interface size), and each kind of text on home on its own."), sz))
    end

    -- Discover -------------------------------------------------------
    i = findRow(discover.items, { _("Libraries") })
    if i then
        local st = takeRows(discover.items, { _("Libraries"), _("Your libraries"), _("Library priority"), _("Formats"),
            _("Language of the books"), _("Order of results"), _("Z-Library"), _("Reset the store's choices"),
            _("Clear the store's covers") })
        table.insert(discover.items, i, submenu(_("Store settings"),
            _("Which libraries the store asks and in what order, your own libraries, formats, language and the order of results."), st))
    end

    -- Device ---------------------------------------------------------
    local misc = takeRows(device.items, { _("Keyboard, time and more") })[1]
    if misc then
        local kids = children(misc)
        local function kid(name)
            for _j, c in ipairs(kids) do
                local n = rowName(c)
                if n and n:sub(1, #name) == name then return c end
            end
        end
        local at = findHeading(device.items, _("Wi-Fi and Transfer")) or (#device.items + 1)
        local keyboard = kid(_("Keyboard"))
        local stui_kb = takeRows(dev.items, { _("ShelfTechUI keyboard") })[1]
        local add = {}
        if keyboard or stui_kb then
            add[#add + 1] = submenu(_("Keyboard"), _("ShelfTechUI's keyboard or KOReader's, its look, layouts and languages."), nil,
                { sub_item_table_func = function()
                    local t = {}
                    if stui_kb then t[#t + 1] = stui_kb end
                    for _j, c in ipairs(children(keyboard)) do t[#t + 1] = c end
                    return t
                end })
        end
        local time = kid(_("Time and date"))
        if time then add[#add + 1] = time end
        -- (the quote: with KOReader's own sleep screen choices, Screen →
        -- Sleep screen, when that's a plain list; else with the battery)
        local sleep = {}
        if quote then
            local scr
            for _j, c in ipairs(device.items) do if rowName(c) == _("Screen") then scr = c end end
            local screen_sub = children(scr or kid(_("Screen")))
            local ss
            for _j, c in ipairs(screen_sub) do if rowName(c) == _("Sleep screen") then ss = c end end
            if ss and type(ss.sub_item_table) == "table" then
                quote.separator = true
                table.insert(ss.sub_item_table, 1, quote)
            else
                sleep[#sleep + 1] = quote
            end
        end
        for _j, n in ipairs({ _("Autosuspend timeout"), _("Autoshutdown timeout"), _("Device status alerts") }) do
            local c = kid(n)
            if c then sleep[#sleep + 1] = c end
        end
        if #sleep > 0 then
            add[#add + 1] = submenu(_("Battery and sleep"),
                _("When it sleeps and turns off by itself, and its battery and charging alerts."), sleep)
        end
        local rest = {}
        local taken = {}
        for _j, r in ipairs(add) do taken[r] = true end
        for _j, c in ipairs(kids) do
            local n = rowName(c) or ""
            local skip = c == keyboard or c == time
            for _k, sl in ipairs(sleep) do if c == sl then skip = true end end
            if not skip and n ~= "" and n ~= "KOMenu:separator" then rest[#rest + 1] = c end
        end
        if #rest > 0 then add[#add + 1] = submenu(_("More options"), _("Settings most people never need to change."), rest) end
        for k, r in ipairs(add) do table.insert(device.items, at + k - 1, r) end
    elseif quote then
        table.insert(device.items, quote)
    end

    -- Tools ----------------------------------------------------------
    -- (look-ups and searches are things to do, in the menus and on home;
    -- the vocabulary builder is Reading's My words)
    takeRows(tools.items, { _("Dictionary lookup history"), _("Dictionary lookup"), _("Vocabulary builder"),
        _("Wikipedia lookup"), _("Wikipedia history"), _("Last file search results"), _("File search") })
    dropEmptyHeadings(tools.items)

    -- System ---------------------------------------------------------
    -- (places to go, on home and in the start menu)
    h = findHeading(system.items, _("Shortcuts"))
    if h then
        while system.items[h + 1] and not system.items[h + 1].heading do table.remove(system.items, h + 1) end
        table.remove(system.items, h)
    end
    h = findHeading(system.items, _("Updates"))
    if h then
        local rows = {}
        while system.items[h + 1] and not system.items[h + 1].heading do rows[#rows + 1] = table.remove(system.items, h + 1) end
        system.items[h] = submenu(_("Updates"),
            _("ShelfTechUI's updates: check now or by itself, betas, going back a version; and KOReader's."), rows,
            { mandatory_func = function()
                local U = require("bos_update")
                local rel = U.available()
                return rel and T(_("%1 available"), rel.version) or U.installed()
            end })
        table.insert(system.items, h, { heading = _("ShelfTechUI") })
        -- (About and Reset under the same heading, after it)
        local s2 = findHeading(system.items, _("ShelfTechUI"))
        local s3
        for j = #system.items, 1, -1 do if system.items[j].heading == _("ShelfTechUI") and j ~= s2 then s3 = j end end
        if s3 then table.remove(system.items, s3)
            local moved = {}
            while system.items[s3] and not system.items[s3].heading do moved[#moved + 1] = table.remove(system.items, s3) end
            for k, r in ipairs(moved) do table.insert(system.items, s2 + 1 + k, r) end
        end
    end

    -- Developer settings -----------------------------------------------
    local function fold(heading, text, description)
        local at = findHeading(dev.items, heading)
        if not at then return end
        local rows = {}
        while dev.items[at + 1] and not dev.items[at + 1].heading do rows[#rows + 1] = table.remove(dev.items, at + 1) end
        dev.items[at] = submenu(text, description, rows)
    end
    local fbh = findHeading(dev.items, _("KOReader's file browser"))
    if fbh then table.insert(dev.items, fbh, { heading = _("KOReader's own") }) end
    fold(_("KOReader's file browser"), _("KOReader's file browser"),
        _("Its display mode, sorting and settings, behind home."))
    fold(_("KOReader's screens in your theme"), _("KOReader's screens in your theme"),
        _("Which of KOReader's own screens take your theme."))
    -- (their note goes inside the screens' list)
    local n = findHeading(dev.items, _("Note"))
    if n then
        local note = dev.items[n + 1]
        table.remove(dev.items, n) if note and not note.heading then table.remove(dev.items, n) end
        local screens = dev.items[findRow(dev.items, { _("KOReader's screens in your theme") }) or 0]
        if screens and note then table.insert(screens.sub_item_table, note) end
    end
end

function Page.items()
    return {
        { heading = _("Home") },
        {
            text = _("Status bar"),
            description = _("The chips across the top of the shelf: which ones, their order, and what holding each does."),
            mandatory_func = function()
                return Store.get("home_status_bar") == false and _("Off") or countText("home")
            end,
            sub_item_table_func = homeItems,
            page_title = _("Home status bar"),
        },
        {
            text = _("Quote on the sleep screen"),
            description = _("A quote on the sleep screen, under the cover: from your highlights, quotes files or both, a new one daily or each time it sleeps, and the books and colors it leaves out."),
            sub_item_table_func = function() return require("bos_daily").quoteItems() end,
        },
        {
            text = _("For you"),
            description = _("Recommendations from what you read (Open Library), and your Want to read list."),
            sub_item_table_func = function()
                return {
                    {
                        text = _("Recommendations"),
                        description = _("Books you don't have yet, from what you read: more in your series, more by authors you read, popular in your genres. They fill FOR YOU on home and the first row of the store; and a Recommendations tab in a book's window (hold a book); tapping one opens its page in the store. From Open Library, over Wi-Fi only, fetched at most once a day in the background, no account."),
                        checked_func = function() return require("bos_online").enabled() end,
                        callback = function()
                            require("bos_online").setEnabled(not require("bos_online").enabled())
                            refreshHome()
                        end,
                    },
                    {
                        text = _("Get new recommendations now"),
                        enabled_func = function() return require("bos_online").enabled() end,
                        keep_menu_open = true,
                        callback = function() require("bos_online").setup() end,
                    },
                    {
                        text = _("Want to read"),
                        callback = function() require("bos_online").showWant() end,
                    },
                    {
                        text = _("Add the For you shelf to home again"),
                        description = _("If you removed it: the FOR YOU shelf, with today's recommendations (as many as home's grid holds)."),
                        keep_menu_open = true,
                        callback = function()
                            Store.set("foryou_seeded", nil)
                            require("bos_recs").seed()
                            require("bos_online").syncShelves()
                            refreshHome()
                            UIManager:show(InfoMessage:new{ text = _("Added to home."), timeout = 2 })
                        end,
                    },
                }
            end,
        },
        {
            text = _("Library"),
            description = _("Every book on one page: search, sort, filter by status, A–Z, and select several to set their status or add them to a collection. Also in the start menu."),
            callback = function() require("bos_library").show() end,
        },
        toggle("home_edge_swipes", _("Edge swipes on home"),
            _("On home: slide up or down along the left edge for brightness, the right edge for warmth, and swipe diagonally anywhere for a full refresh.")),
        {
            text = _("Interface size"),
            description = _("Everything bigger, from 100% to 120% (KOReader's screen DPI, scaled from your device's). KOReader restarts to apply it."),
            mandatory_func = function() return require("bos_device").currentSize() .. "%" end,
            sub_item_table_func = function()
                local Dev = require("bos_device")
                local sub = {}
                for _i, p in ipairs(Dev.SIZES) do
                    table.insert(sub, { text = p .. "%", checked_func = function() return Dev.currentSize() == p end,
                        callback = function() Dev.setSize(p) end })
                end
                return sub
            end,
        },
        {
            text = _("Swipe down on home"),
            description = _("What pulling down from the top of the shelf opens."),
            mandatory_func = function() return choiceName("home_swipe", HOME_SWIPE) end,
            sub_item_table_func = function() return radios("home_swipe", HOME_SWIPE) end,
        },
        {
            text = _("Swipe down from any screen"),
            description = _("A swipe down from the top edge of Settings, Hardcover, the store, Bookdrop and ShelfTechUI's other pages opens Quick Settings, with Return to last book at its end; over a book's pages, what a swipe down in a book opens."),
            checked_func = function() return Store.get("pulldown_everywhere") ~= false end,
            callback = function() Store.set("pulldown_everywhere", Store.get("pulldown_everywhere") == false and nil or false) end,
        },
        {
            text = _("Reading summary"),
            description = _("The panel swiping down on home opens: what it shows."),
            sub_item_table_func = summaryItems,
        },
        { heading = _("In a book") },
        {
            text = _("Quick Settings"),
            description = _("The panel you swipe down in a book: its tiles, their order, what holding each does, and the light sliders."),
            mandatory_func = function() return countText("qs") end,
            sub_item_table_func = qsItems,
        },
        {
            text = _("Swipe down in a book"),
            description = _("What pulling down from the top of a page opens."),
            mandatory_func = function() return choiceName("reader_swipe", READER_SWIPE) end,
            sub_item_table_func = function() return radios("reader_swipe", READER_SWIPE) end,
        },
        {
            text = _("Reading toolbar"),
            description = _("The bar you get by tapping the page: where to tap, and what it shows."),
            sub_item_table_func = toolbarItems,
        },
        toggle("highlight_popup", _("Compact selection menu"),
            _("When you've selected text, a small bar just under it (Highlight · Note · Copy · Look up · ⋯), clear of the handles; ⋯ shows the rest of the actions. Off: KOReader's highlight menu.")),
        toggle("highlight_handles", _("Handles on a selection"),
            _("When you've selected text, a handle at each end: drag one to take in more words, or fewer, before you highlight.")),
        toggle("end_card", _("ShelfTechUI's book page"),
            _("KOReader's Book status, and the page past a book's end, in the ShelfTechUI look: how far you are, its status, your stars (sent to Hardcover too, when you're signed in there), your review, and -- once it's finished -- what to read next, with Close book. Off: KOReader's own.")),
        toggle("reader_status", _("Kindle status bars"),
            _("In a book, the Kindle's lines at the top and foot of the page: the author and book, the time and the chapter, and how far you are. Tap the foot to change what it says; hold it for the choices. Off, or while the Bookends plugin is installed: KOReader's own status bar."),
            function()
                local ReaderUI = package.loaded["apps/reader/readerui"]
                local ui = ReaderUI and ReaderUI.instance
                local mine = ui and ui.view and ui.view.view_modules.stui_status
                if mine then mine:sync() mine:refresh() end
            end),
        toggle("kosync_background", _("Progress sync in the background"),
            _("KOReader's progress sync (KOSync) asks its server for your place when a book opens and sends it when the book closes, and the screen used to wait for the answer (2 s or more each time). With this on, it doesn't wait: the answer is used when it comes.")),
        {
            text = _("Glimpse"),
            description = _("Maps, family trees and other pictures in the book, from anywhere in it, without losing your place: GLIMPSE on the reading toolbar. Its settings: where it opens, the gallery, which images count."),
            enabled_func = function()
                local ReaderUI = package.loaded["apps/reader/readerui"]
                local ui = ReaderUI and ReaderUI.instance
                return ui and ui.glimpse and ui.glimpse._menuItems and true or false
            end,
            sub_item_table_func = function()
                local ReaderUI = package.loaded["apps/reader/readerui"]
                local ui = ReaderUI and ReaderUI.instance
                local ok, items = pcall(function() return ui.glimpse:_menuItems() end)
                return ok and items or { { text = _("Open a book to change Glimpse's settings."), enabled = false } }
            end,
        },
        toggle("text_sheet", _("ShelfTechUI text sheet"),
            _("Aa opens ShelfTechUI's sheet for fonts, size, spacing and margins. Off: KOReader's original bottom menu.")),
        {
            text = _("KOReader screens"),
            description = _("The dictionary, search, the skim bar, the highlight menu, notifications, pop-ups, KOReader's menu, the calendar, the message while a book opens and the screen as KOReader restarts or quits, in your theme."),
            mandatory_func = function()
                local n = 0
                for _i, k in ipairs{ "dictionary", "skim", "search", "highlight", "toasts", "dialogs", "menu", "calendar", "opening", "exit" } do
                    if Store.get("skin_" .. k) ~= false then n = n + 1 end
                end
                return T(_("%1 of 10"), n)
            end,
            sub_item_table_func = function()
                return {
                    { heading = _("In your theme") },
                    toggle("skin_dictionary", _("The dictionary"),
                        _("A small window (at most half the screen) with a start menu of dictionaries and DICT · WIKI · HIGHLIGHT chips. Off: KOReader's own pop-up.")),
                    toggle("skin_skim", _("The skim bar"),
                        _("Skim document: chip buttons and home's progress bar.")),
                    toggle("skin_search", _("Search"),
                        _("The search dialogs: chip buttons in a book; the file search as a themed window with themed results.")),
                    toggle("skin_highlight", _("The highlight menu"),
                        _("What you get after selecting text, and a highlight's edit menu: the text quoted, actions in segmented strips.")),
                    toggle("skin_toasts", _("Notifications"),
                        _("KOReader's short messages (like \"Bookmark added\") as a small themed window.")),
                    toggle("skin_dialogs", _("System pop-ups and lists"),
                        _("KOReader's notices, confirmations, button dialogs, number and time pickers, radio lists, text viewer and progress windows as themed cards with your theme's buttons; its lists' page counters as chips.")),
                    toggle("skin_menu", _("KOReader's main menu"),
                        _("Its tab bar in your theme, the open tab inverted.")),
                    toggle("skin_calendar", _("The reading calendar"),
                        _("A themed grid: today in black, books as bars.")),
                    toggle("skin_opening", _("Opening a book"),
                        _("While a book opens, a card with its title and one of your highlights from it, in place of KOReader's \"Opening file\" message.")),
                    toggle("skin_exit", _("Restarting or quitting"),
                        _("As KOReader closes, a terminal says whether it's restarting, quitting or handing the drive to a computer, and stays up until what comes next has drawn. Off: KOReader's last screen stays as it was.")),
                    { heading = _("Note") },
                    { text = _("Changes apply the next time each screen opens."), enabled = false },
                }
            end,
        },
        { heading = _("About") },
        {
            text = _("About ShelfTechUI"),
            description = T(_("Version %1, and who it's built on."), Page.VERSION),
            keep_menu_open = true,
            callback = function()
                UIManager:show(InfoMessage:new{
                    text = _("ShelfTechUI") .. " " .. Page.VERSION .. "\n\n"
                        .. _("A complete retro-tech interface for KOReader: home, reading toolbar, Quick Settings, text sheet, Contents, Notebook, Pages, pinned pages, six themes and a Settings app.") .. "\n\n"
                        .. _("Home is built on Bookshelf by AndyHazz; includes Glimpse by Erik Fanki and the Bookdrop store (both AGPL-3.0), in ShelfTechUI's themes. The reading toolbar is based on the Kobo-style toolbar by Lina (nessnos, MIT). Inspired by Shortcuts Toolbar by xusoo and KoboUI by nessnos, and by ideas from Aleph (BookOrbit); no Aleph code is used."),
                })
            end,
        },
        {
            text = _("Reset all ShelfTechUI settings"),
            description = _("Every option on these pages back to how it came."),
            keep_menu_open = true,
            callback = function(tm)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset all ShelfTechUI settings?"),
                    ok_text = _("Reset"),
                    ok_callback = function()
                        G_reader_settings:delSetting("bookshelfos")
                        refreshHome()
                        local tb = readerToolbar()
                        if tb then tb:registerZones() end
                        if tm then tm:updateItems() end
                    end,
                })
            end,
        },
    }
end

return Page
