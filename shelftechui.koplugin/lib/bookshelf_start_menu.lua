--[[
The start menu (≡ on home's bar, the reader's launcher): an app launcher, as
a desktop's start menu, over most of the screen.

  [ Wednesday, December 9                                   × ]
  [ “The quote of the day…”  — Book, Author ]   tap: whole; hold: another
  [ YOURS | ALL ]                                         ‹ 1/2 ›
  [ S ] [ L ] [ B ] [ K ]      the plugins, a tile each: a tap opens it
  [ Storefront ] [ LocalSend ] …   (its own screen, or its settings menu)
  ─────────────────────────────────────────────────────────────
  [ ⚙ Settings ]            [ Close book ]                [ ⏻ ]

Yours: the plugins you installed; All: KOReader's own too. A plugin opens
the way it does from KOReader's menu (lib/bookshelf_plugin_scan): its own
screen, or its menu of settings. The quote's source and the rest are in
Settings → Home → Quote in the start menu (bos_daily.quoteItems).

  StartMenu.open(bw, bottom_inset, _burger, context)   context: "library" | "reader"
  StartMenu._live    the menu while it is open
--]]

local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Device = require("device")
local _ = require("gettext")

local Look = require("bos_look")
local Page = require("bos_page")
local UI = require("bos_ui")
local Screen = Device.screen
local S = Look.S

local StartMenu = {}

-- KOReader's own plugins (the rest are yours)
local BUNDLED = {}
for n in ([[archiveviewer autodim autofrontlight autostandby autosuspend autoturn autowarmth batterystat
    bookshortcuts calibre cloudstorage coverbrowser coverimage docsettingtweak exporter externalkeyboard
    gestures hello hotkeys httpinspector japanese keepalive kosync movetoarchive newsdownloader opds
    patchmanagement perceptionexpander profiles qrclipboard readtimer SSH statistics systemstat terminal
    texteditor timesync vocabbuilder wallabag zsync]]):gmatch("%S+") do BUNDLED[n] = true end

local function liveUI()
    local rd = package.loaded["apps/reader/readerui"]
    if rd and rd.instance then return rd.instance end
    local fm = package.loaded["apps/filemanager/filemanager"]
    return fm and fm.instance or nil
end

--- The plugins to show: { key, method, title, icon, yours }, yours first.
local function plugins()
    local Scan = require("lib/bookshelf_plugin_scan")
    local ui = liveUI()
    local out = {}
    for _i, p in ipairs(Scan.scan()) do
        local mod = ui and ui[p.key]
        local path = mod and type(mod.path) == "string" and mod.path or ""
        local dir = path:match("([^/]+)%.koplugin/?$")
        -- (plugins only, from their folders: not a book's own modules, nor
        -- ShelfTechUI and the parts of it KOReader sees as plugins)
        if dir and dir ~= "shelftechui" and not path:find("shelftechui.koplugin", 1, true) then
            p.yours = not BUNDLED[dir or p.key]
            out[#out + 1] = p
        end
    end
    table.sort(out, function(a, b)
        if a.yours ~= b.yours then return a.yours end
        return a.title:lower() < b.title:lower()
    end)
    return out
end

local function launch(p)
    local fn = require("lib/bookshelf_plugin_scan").resolve(p.key, p.method)
    if fn then
        local ok, err = pcall(fn)
        if not ok then require("logger").warn("ShelfTechUI: start menu:", p.key, err) end
    else
        UIManager:show(require("ui/widget/notification"):new{ text = _("This plugin has nothing to open here.") })
    end
end

-- A plugin's tile: its glyph (or first letter) in a box, its name under it.
local function tile(bb, x, y, w, h, p)
    local box = math.min(w - S(16), S(64))
    local bx = x + math.floor((w - box) / 2)
    Look.box(bb, bx, y, box, box, { shadow = Look.SHADOW_SMALL })
    local TextWidget = require("ui/widget/textwidget")
    local mark = p.icon
    local face = mark and UI.symbolFace(22) or Look.serif(24, true)
    if not mark then mark = (p.title:match("[%w]") or "?"):upper() end
    local t = TextWidget:new{ text = mark, face = face, fgcolor = Look.INK }
    local sz = t:getSize()
    t:paintTo(bb, bx + math.floor((box - sz.w) / 2), y + math.floor((box - sz.h) / 2))
    t:free()
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local name = TextBoxWidget:new{ text = p.title, face = Look.text(12) or UI.face(12), width = w,
        alignment = "center", height = h - box - S(8), height_overflow_show_ellipsis = true, fgcolor = Look.INK }
    name:paintTo(bb, x, y + box + S(8))
    name:free()
end

function StartMenu.open(bw, bottom_inset, _burger, context)
    if StartMenu._live and not StartMenu._live.closed then UIManager:close(StartMenu._live) end
    local Quotes = require("lib/bookshelf_quotes")
    Quotes.opened = (Quotes.opened or 0) + 1
    local in_reader = context == "reader"
    local all = plugins()
    local mine = {}
    for _i, p in ipairs(all) do if p.yours then mine[#mine + 1] = p end end
    local o = { which = #mine > 0 and "yours" or "all", pg = 1 }
    local W, H = Screen:getWidth(), Screen:getHeight()
    local page
    page = Page:new{
        caption = os.date("%A, %B ") .. tonumber(os.date("%d")),
        card = { w = W, h = math.floor(H * 0.74), bottom = (bottom_inset or S(48)) + S(6) },
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            local foot = r.y + r.h - S(16) - S(44)
            -- the quote of the day
            local okQ, q = pcall(Quotes.ofTheDay)
            if okQ and q and q.text then
                local who = {}
                if q.title and q.title ~= "" then who[#who + 1] = q.title end
                if q.author and q.author ~= "" then who[#who + 1] = q.author end
                local face = Look.serif(15, false, true)
                local th = Page.wrap(nil, "\u{201C}" .. q.text .. "\u{201D}", face, 0, 0, w - S(28), 4, S(24))
                local qh = th + S(20) + (#who > 0 and S(24) or 0)
                Look.box(bb, x, y, w - Look.SHADOW, qh, { shadow = Look.SHADOW })
                Page.wrap(bb, "\u{201C}" .. q.text .. "\u{201D}", face, x + S(14), y + S(10), w - S(28) - Look.SHADOW, 4, S(24))
                if #who > 0 then
                    Look.label(bb, "\u{2014} " .. table.concat(who, ", "), x + S(14), y + S(10) + th, w - S(28) - Look.SHADOW, S(22), 10,
                        { color = Look.GRAY, keep_case = true })
                end
                self:hit(Geom:new{ x = x, y = y, w = w, h = qh }, function(p)
                    UIManager:close(p)
                    require("bos_daily").showQuote(q, { bw = bw })
                end, function(p)
                    Quotes.reroll()
                    p:refresh("ui")
                end)
                y = y + qh + Look.SHADOW + S(16)
            end
            -- Yours | All, and the page
            local list = o.which == "yours" and mine or all
            local cols = W > H and 6 or 4
            local gap = S(10)
            local tw = math.floor((w - (cols - 1) * gap) / cols)
            local th = S(112)
            local rows = math.max(1, math.floor((foot - S(16) - (y + S(40) + S(14))) / (th + gap)))
            local per = rows * cols
            local pages = math.max(1, math.ceil(#list / per))
            o.pg = math.max(1, math.min(o.pg, pages))
            local segw = math.min(S(260), math.floor(w * 0.5))
            local by_key = Look.segments(bb, x, y, segw, S(40), {
                { key = "yours", text = _("Yours"), enabled = #mine > 0 },
                { key = "all", text = _("All") },
            }, o.which)
            for k, rect in pairs(by_key) do
                if k ~= "yours" or #mine > 0 then
                    self:hit(rect, function(p) o.which, o.pg = k, 1 p:refresh("ui") end)
                end
            end
            if pages > 1 then
                local kw = S(44)
                local rx = x + w - kw - Look.SHADOW_SMALL
                local rn = Look.button(bb, rx, y, kw, S(40), "\u{203A}", { size = 15, enabled = o.pg < pages })
                Look.label(bb, o.pg .. "/" .. pages, rx - S(70), y, S(66), S(40), 11, { align = "center" })
                local rp = Look.button(bb, rx - S(70) - kw, y, kw, S(40), "\u{2039}", { size = 15, enabled = o.pg > 1 })
                if o.pg < pages then self:hit(rn, function(p) o.pg = o.pg + 1 p:refresh("ui") end) end
                if o.pg > 1 then self:hit(rp, function(p) o.pg = o.pg - 1 p:refresh("ui") end) end
            end
            y = y + S(40) + S(16)
            if #list == 0 then
                Page.wrap(bb, _("No plugins to show."), Look.serif(15, false, true), x, y, w, 2, S(23), Look.GRAY)
            end
            for i = (o.pg - 1) * per + 1, math.min(#list, o.pg * per) do
                local k = i - (o.pg - 1) * per - 1
                local tx = x + (k % cols) * (tw + gap)
                local ty = y + math.floor(k / cols) * (th + gap)
                local p = list[i]
                tile(bb, tx, ty, tw, th, p)
                self:hit(Geom:new{ x = tx, y = ty, w = tw, h = th }, function(pg)
                    UIManager:close(pg)
                    UIManager:nextTick(function() launch(p) end)
                end)
            end
            -- Settings · (Close book) · ⏻
            bb:paintRect(r.x + S(12), foot - S(14), r.w - S(24), Look.LINE, Look.INK)
            local sw = math.min(S(220), math.floor(w * 0.4))
            local rs = Look.button(bb, x, foot, sw, S(44), _("Settings"), { size = 12 })
            self:hit(rs, function(p)
                UIManager:close(p)
                UIManager:nextTick(function() require("dispatcher"):execute({ bookshelfos_settings = true }) end)
            end)
            local pw = S(64)
            local rpw = Look.button(bb, x + w - pw - Look.SHADOW_SMALL, foot, pw, S(44), "\u{23FB}", { size = 15, keep_case = true })
            self:hit(rpw, function(p)
                local function act(id) return function()
                    UIManager:close(p)
                    UIManager:nextTick(function() require("dispatcher"):execute({ [id] = true }) end)
                end end
                UI.openList({
                    { text = _("Sleep"), callback = act("suspend") },
                    { text = _("Restart KOReader"), callback = act("restart") },
                    { text = _("Exit KOReader"), callback = act("exit") },
                }, Geom:new{ x = rpw.x, y = rpw.y, w = rpw.w, h = rpw.h })
            end)
            if in_reader then
                local cw = math.min(S(220), math.floor(w * 0.36))
                local rc = Look.button(bb, x + sw + S(14), foot, cw, S(44), _("Close book"), { size = 12 })
                self:hit(rc, function(p)
                    UIManager:close(p)
                    UIManager:nextTick(function()
                        local ui = liveUI()
                        if ui and ui.onHome then ui:onHome() end
                    end)
                end)
            end
        end,
        on_swipe = function(self, dir)
            -- (a page of plugins along; down, it goes)
            if dir == "west" then o.pg = o.pg + 1 self:refresh("ui")
            elseif dir == "east" and o.pg > 1 then o.pg = o.pg - 1 self:refresh("ui")
            elseif dir == "south" then self:onClose() end
        end,
        on_close = function() StartMenu._live = nil end,
    }
    StartMenu._live = page
    page:show()
    return page
end

return StartMenu
