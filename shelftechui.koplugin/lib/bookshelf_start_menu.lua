--[[
The start menu (≡ on home's bar, the reader's launcher): an app launcher, as
a desktop's start menu, over most of the screen.

    Wednesday, December 9                                      ⇅  👁
    “The quote of the day…”  — Book, Author     tap: whole; hold: another
  [ S ] [ L ] [ B ] [ K ]      the plugins, a tile each: a tap opens it;
                               a hold moves it (a d-pad round its place
                               number: "startmenu_order") or changes its
                               icon (a glyph, or a picture in koreader/icons:
                               "startmenu_icons")
  [ Storefront ] [ LocalSend ] …   (its own screen, or its settings menu)
  ─────────────────────────────────────────────────────────────
  (◉)        Close book        ‹ 1/2 ›                       ⚙   ⏻

👁: every plugin, KOReader's own too; crossed out, only the ones you
installed (remembered: "startmenu_all"). ⇅ (left of it): the order: yours
(as moved), A to Z, newest first (the plugin folder's date), most opened,
last opened (counted here: "startmenu_uses"). (◉): your Hardcover picture, which
opens Hardcover's settings. A plugin opens the way it does from KOReader's
menu (lib/bookshelf_plugin_scan): its own screen, or its menu of settings. The quote's source and the rest are in
Settings → Home → Quote in the start menu (bos_daily.quoteItems).

  StartMenu.open(bw, bottom_inset, _burger, context)   context: "library" | "reader"
  StartMenu._live    the menu while it is open
--]]

local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Device = require("device")
local _ = require("gettext")
local T = require("ffi/util").template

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
            p.added = require("libs/libkoreader-lfs").attributes(path, "modification") or 0
            -- (the icon you chose for it, held down on its tile)
            local mine = (require("bos_settings_store").get("startmenu_icons") or {})[p.key]
            p.own_icon = p.icon
            if type(mine) == "string" and mine ~= "" then p.icon, p.custom = mine, true end
            out[#out + 1] = p
        end
    end
    table.sort(out, function(a, b)
        if a.yours ~= b.yours then return a.yours end
        return a.title:lower() < b.title:lower()
    end)
    -- (then the order chosen with the sort key: "startmenu_sort"; by default
    -- yours, the order you moved them into: "startmenu_order", keys in turn)
    local Store = require("bos_settings_store")
    local how = Store.get("startmenu_sort") or "mine"
    local uses = Store.get("startmenu_uses") or {}
    for i, p in ipairs(out) do p._i = i end
    local by
    if how == "az" then
        by = function(a, b) return a.title:lower() < b.title:lower() end
    elseif how == "added" then
        by = function(a, b) if a.added ~= b.added then return a.added > b.added end return a._i < b._i end
    elseif how == "used" or how == "recent" then
        local f = how == "used" and "n" or "t"
        by = function(a, b)
            local ua, ub = (uses[a.key] or {})[f] or 0, (uses[b.key] or {})[f] or 0
            if ua ~= ub then return ua > ub end
            return a._i < b._i
        end
    else
        local rank = {}
        for i, k in ipairs(Store.get("startmenu_order") or {}) do rank[k] = i end
        by = function(a, b)
            local ra, rb = rank[a.key], rank[b.key]
            if ra and rb then return ra < rb end
            if ra or rb then return ra ~= nil end
            return a._i < b._i
        end
    end
    table.sort(out, by)
    return out
end

local SORTS = {
    { "mine", _("Your order") },
    { "az", _("A to Z") },
    { "added", _("Newest first") },
    { "used", _("Most opened") },
    { "recent", _("Last opened") },
}

-- The d-pad that moves a plugin: arrows round its place number (a tap on
-- the number asks for one). move(delta) or move(nil, n); place() → n, of.
local DPad = require("ui/widget/container/inputcontainer"):extend{ width = nil }
function DPad:init()
    self.k = S(60)
    self.gap = S(10)
    self.height = 3 * self.k + 2 * self.gap + S(56)
    self.dimen = Geom:new{ w = self.width, h = self.height }
    local range = function() return self.dimen end
    self.ges_events = { TapRow = { require("ui/gesturerange"):new{ ges = "tap", range = range } } }
end
function DPad:getSize() return Geom:new{ w = self.width, h = self.height } end
function DPad:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    bb:paintRect(x, y, self.width, self.height, Look.PAPER)
    local n, of = self.place()
    Look.label(bb, T(_("Move %1"), self.title), x, y, self.width, S(24), 12, { keep_case = true, bold = true })
    Look.label(bb, T(_("place %1 of %2 · tap the number to type one"), n, of), x, y + S(24), self.width, S(20), 9,
        { color = Look.GRAY, keep_case = true })
    local k, g = self.k, self.gap
    local gx = x + math.floor((self.width - 3 * k - 2 * g) / 2)
    local gy = y + S(52)
    self.keys = {}
    for _i, c in ipairs({ { 1, 0, "\u{2191}", "up" }, { 0, 1, "\u{2190}", "left" }, { 1, 1, tostring(n), "number" },
            { 2, 1, "\u{2192}", "right" }, { 1, 2, "\u{2193}", "down" } }) do
        local r = Look.button(bb, gx + c[1] * (k + g), gy + c[2] * (k + g), k, k, c[3],
            { size = c[4] == "number" and 16 or 18, keep_case = true, on = c[4] == "number" })
        self.keys[#self.keys + 1] = { r = r, what = c[4] }
    end
end
function DPad:onTapRow(_arg, ges)
    local p = ges and ges.pos
    for _i, key in ipairs(self.keys or {}) do
        local r = key.r
        if p and p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h then
            if key.what == "number" then
                local n, of = self.place()
                local InputDialog = require("ui/widget/inputdialog")
                local dlg
                dlg = InputDialog:new{
                    title = T(_("Move %1 to place (1–%2)"), self.title, of),
                    input = tostring(n), input_type = "number",
                    buttons = { {
                        { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
                        { text = _("Move"), is_enter_default = true, callback = function()
                            local v = tonumber(dlg:getInputText())
                            UIManager:close(dlg)
                            if v then self.move(nil, math.floor(v)) end
                            UIManager:setDirty(self._menu, "ui")
                        end },
                    } },
                }
                UIManager:show(dlg)
                dlg:onShowKeyboard()
            else
                local d = ({ left = -1, right = 1, up = -self.cols(), down = self.cols() })[key.what]
                self.move(d)
                UIManager:setDirty(self._menu, "ui")
            end
            return true
        end
    end
    return true
end

local function launch(p)
    local fn = require("lib/bookshelf_plugin_scan").resolve(p.key, p.method)
    if fn then
        -- (how often, and when, each is opened: for the sort)
        local Store = require("bos_settings_store")
        local uses = Store.get("startmenu_uses") or {}
        local u = uses[p.key] or {}
        uses[p.key] = { n = (u.n or 0) + 1, t = os.time() }
        Store.set("startmenu_uses", uses)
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
    -- (a picture from koreader/icons, as the icon picker gives it: [icon=NAME])
    local img = mark and mark:match("^%[icon=([^%]]+)%]$")
    if img then
        local dir = require("datastorage"):getDataDir() .. "/icons/"
        local lfs = require("libs/libkoreader-lfs")
        local file = lfs.attributes(dir .. img .. ".svg", "mode") and dir .. img .. ".svg" or dir .. img .. ".png"
        local d = math.floor(box * 0.56)
        local ok = pcall(function()
            local iw = require("ui/widget/imagewidget"):new{ file = file, width = d, height = d, alpha = true }
            iw:paintTo(bb, bx + math.floor((box - d) / 2), y + math.floor((box - d) / 2))
            iw:free()
        end)
        mark = not ok and (p.title:match("[%w]") or "?"):upper() or nil
    end
    local face = (mark and not img) and UI.symbolFace(22) or Look.serif(24, true)
    if not mark and not img then mark = (p.title:match("[%w]") or "?"):upper() end
    if mark then
        local t = TextWidget:new{ text = mark, face = face, fgcolor = Look.INK }
        local sz = t:getSize()
        t:paintTo(bb, bx + math.floor((box - sz.w) / 2), y + math.floor((box - sz.h) / 2))
        t:free()
    end
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local name = TextBoxWidget:new{ text = p.title, face = Look.text(12) or UI.face(12), width = w,
        alignment = "center", height = h - box - S(8), height_overflow_show_ellipsis = true, fgcolor = Look.INK }
    name:paintTo(bb, x, y + box + S(8))
    name:free()
end

-- A glyph, centred in a rect.
local function glyph(bb, g, r, px, color)
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = g, face = UI.symbolFace(UI.ptForPx(px)), fgcolor = color or Look.INK }
    local sz = t:getSize()
    t:paintTo(bb, r.x + math.floor((r.w - sz.w) / 2), r.y + math.floor((r.h - sz.h) / 2))
    t:free()
end

-- Your Hardcover picture, round, d across (kept decoded while it's the same).
local avatar_bb, avatar_key
local function avatar(bb, x, y, d)
    local path = require("bos_hardcover").avatarPath()
    if path then
        local key = path .. d .. (require("libs/libkoreader-lfs").attributes(path, "modification") or 0)
        if avatar_key ~= key then
            if avatar_bb then avatar_bb:free() end
            avatar_bb, avatar_key = nil, key
            pcall(function()
                local RenderImage = require("ui/renderimage")
                local src = RenderImage:renderImageFile(path, false)
                local w, h = src:getWidth(), src:getHeight()
                local k = math.max(d / w, d / h)
                local sc = RenderImage:scaleBlitBuffer(src, math.ceil(w * k), math.ceil(h * k), true)
                avatar_bb = sc
            end)
        end
    end
    local r = math.floor(d / 2)
    if avatar_bb then
        local ox = math.floor((avatar_bb:getWidth() - d) / 2)
        local oy = math.floor((avatar_bb:getHeight() - d) / 2)
        bb:blitFrom(avatar_bb, x, y, ox, oy, d, d)
        -- (round: the paper back outside the circle, row by row)
        for dy = 0, d - 1 do
            local cy = dy - r + 0.5
            local half = math.floor(math.sqrt(math.max(0, r * r - cy * cy)))
            local side = r - half
            if side > 0 then
                bb:paintRect(x, y + dy, side, 1, Look.PAPER)
                bb:paintRect(x + d - side, y + dy, side, 1, Look.PAPER)
            end
        end
    else
        -- (none yet: the person glyph)
        glyph(bb, "\u{F007}", Geom:new{ x = x, y = y, w = d, h = d }, math.floor(d * 0.5))
    end
    bb:paintBorder(x, y, d, d, math.max(1, S(1.5)), Look.INK, r)
end

--- The start button drawn again (bars or chevron) as the drawer opens or shuts.
function StartMenu.launcherDirty(bw, rect)
    pcall(function()
        if bw and bw._burger_dimen then
            UIManager:setDirty(bw, "ui", bw._burger_dimen)
            return
        end
        local rd = package.loaded["apps/reader/readerui"]
        local ui = rd and rd.instance
        if ui then UIManager:setDirty(ui, "ui", rect or require("lib/bookshelf_reader_buttons").tapRect()) end
    end)
end

function StartMenu.open(bw, bottom_inset, _burger, context)
    if StartMenu._live and not StartMenu._live.closed then UIManager:close(StartMenu._live) end
    local Quotes = require("lib/bookshelf_quotes")
    local Store = require("bos_settings_store")
    local HC = require("bos_hardcover")
    Quotes.opened = (Quotes.opened or 0) + 1
    local in_reader = context == "reader"
    local all = plugins()
    local mine = {}
    for _i, p in ipairs(all) do if p.yours then mine[#mine + 1] = p end end
    -- (the eye: every plugin, or yours; as it was left)
    local o = { all = Store.get("startmenu_all") ~= false, pg = 1 }
    if #mine == 0 then o.all = true end
    local W, H = Screen:getWidth(), Screen:getHeight()
    local page
    page = Page:new{
        caption = os.date("%A, %B ") .. tonumber(os.date("%d")),
        card = { w = W, h = math.floor(H * 0.74), bottom = (bottom_inset or S(48)) + S(6), no_close = true },
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            local key = S(44)
            -- the eye, in line with the date, at the right (no ×: a tap outside
            -- puts the drawer away, and the start button shows it's open)
            local hh = Page.HEADER_H + S(8)
            local er = Geom:new{ x = r.x + r.w - key - S(14), y = r.y + Look.LINE, w = key, h = hh }
            glyph(bb, o.all and "\u{F06E}" or "\u{F070}", er, S(22), #mine == 0 and Look.LIGHT or nil)
            if #mine > 0 then
                self:hit(er, function(p)
                    o.all, o.pg = not o.all, 1
                    Store.set("startmenu_all", o.all)
                    p:refresh("ui")
                end)
            end
            -- the sort, left of the eye
            local sr = Geom:new{ x = er.x - key - S(6), y = er.y, w = key, h = hh }
            glyph(bb, "\u{F0DC}", sr, S(20))
            self:hit(sr, function(p)
                local cur = Store.get("startmenu_sort") or "mine"
                local items = {}
                for _i, s in ipairs(SORTS) do
                    items[#items + 1] = { text = (s[1] == cur and "\u{2713}  " or "     ") .. s[2], callback = function()
                        Store.set("startmenu_sort", s[1] ~= "mine" and s[1] or nil)
                        all = plugins()
                        mine = {}
                        for _j, q in ipairs(all) do if q.yours then mine[#mine + 1] = q end end
                        o.pg = 1
                        p:refresh("ui")
                    end }
                end
                UI.openList(items, sr)
            end)
            local foot_h = S(52)
            local foot = r.y + r.h - S(12) - foot_h
            -- the quote of the day, unframed
            local okQ, q = pcall(Quotes.ofTheDay)
            if okQ and q and q.text then
                local who = {}
                if q.title and q.title ~= "" then who[#who + 1] = q.title end
                if q.author and q.author ~= "" then who[#who + 1] = q.author end
                local face = Look.serif(15, false, true)
                local text = "\u{201C}" .. q.text .. "\u{201D}"
                local th = Page.wrap(bb, text, face, x, y, w, 3, S(24))
                local qh = th + (#who > 0 and S(24) or 0)
                if #who > 0 then
                    Look.label(bb, "\u{2014} " .. table.concat(who, ", "), x, y + th, w, S(22), 10,
                        { color = Look.GRAY, keep_case = true })
                end
                self:hit(Geom:new{ x = x, y = y, w = w, h = qh }, function(p)
                    UIManager:close(p)
                    require("bos_daily").showQuote(q, { bw = bw })
                end, function(p)
                    Quotes.reroll()
                    p:refresh("ui")
                end)
                y = y + qh + S(18)
            end
            -- the plugins
            local list = o.all and all or mine
            local cols = W > H and 6 or 4
            o.cols = cols
            local gap = S(10)
            local tw = math.floor((w - (cols - 1) * gap) / cols)
            local th = S(112)
            local rows = math.max(1, math.floor((foot - S(14) - y + gap) / (th + gap)))
            local per = rows * cols
            local pages = math.max(1, math.ceil(#list / per))
            o.per = per
            o.pg = math.max(1, math.min(o.pg, pages))
            if #list == 0 then
                Page.wrap(bb, _("No plugins to show."), Look.serif(15, false, true), x, y, w, 2, S(23), Look.GRAY)
            end
            for i = (o.pg - 1) * per + 1, math.min(#list, o.pg * per) do
                local k = i - (o.pg - 1) * per - 1
                local tx = x + (k % cols) * (tw + gap)
                local ty = y + math.floor(k / cols) * (th + gap)
                local p = list[i]
                tile(bb, tx, ty, tw, th, p)
                local rect = Geom:new{ x = tx, y = ty, w = tw, h = th }
                self:hit(rect, function(pg)
                    UIManager:close(pg)
                    UIManager:nextTick(function() launch(p) end)
                end, function(pg)
                    -- held: move it, or change its icon
                    local function set(v)
                        local icons = Store.get("startmenu_icons") or {}
                        icons[p.key] = v
                        Store.set("startmenu_icons", next(icons) and icons or nil)
                        p.icon, p.custom = v or p.own_icon, v ~= nil
                        pg:refresh("ui")
                    end
                    local items = { { text = _("Move…"), callback = function()
                        local key = p.key
                        local function shown() return o.all and all or mine end
                        local function place()
                            for i, q in ipairs(shown()) do if q.key == key then return i, #shown() end end
                            return 1, #shown()
                        end
                        local function move(delta, to)
                            local l = shown()
                            local from = place()
                            to = math.max(1, math.min(#l, to or (from + delta)))
                            if to == from then return end
                            table.insert(l, to, table.remove(l, from))
                            -- (the order kept: these, then the rest as they were)
                            local keys, seen = {}, {}
                            for _i, q in ipairs(l) do keys[#keys + 1] = q.key seen[q.key] = true end
                            for _i, q in ipairs(all) do if not seen[q.key] then keys[#keys + 1] = q.key end end
                            Store.set("startmenu_order", keys)
                            Store.set("startmenu_sort", nil) -- (a move is your order)
                            all = plugins()
                            mine = {}
                            for _i, q in ipairs(all) do if q.yours then mine[#mine + 1] = q end end
                            o.pg = math.floor((to - 1) / (o.per or 1)) + 1
                            pg:refresh("ui")
                        end
                        UIManager:show(UI.ChipMenu:new{ anchor = rect, width = S(420),
                            build = function(_m, iw)
                                return { DPad:new{ width = iw, title = p.title, place = place, move = move,
                                    cols = function() return o.cols or 4 end } }
                            end })
                    end }, { text = _("Change icon…"), callback = function()
                        require("lib/bookshelf_icons_library"):show(function(v)
                            if v and v ~= "" then set(v) end
                        end, { dynamic = false, svg = true })
                    end } }
                    if p.custom then items[2] = { text = _("Its own icon"), callback = function() set(nil) end } end
                    UI.openList(items, rect)
                end)
            end
            -- the foot: (you) · Close book · ‹ 1/2 › · ⚙ ⏻, no boxes
            bb:paintRect(r.x + S(12), foot - S(8), r.w - S(24), Look.LINE, Look.INK)
            local ax = x
            if HC.signedIn() then
                local d = S(40)
                avatar(bb, ax, foot + math.floor((foot_h - d) / 2), d)
                self:hit(Geom:new{ x = ax - S(6), y = foot, w = d + S(12), h = foot_h }, function(p)
                    UIManager:close(p)
                    UIManager:nextTick(function() require("bos_hardcover_ui").settings() end)
                end)
                ax = ax + d + S(18)
                HC.fetchAvatar(function() if not self.closed then self:refresh("ui") end end)
            end
            if in_reader then
                local cw = Look.label(bb, _("Close book"), ax, foot, S(200), foot_h, 12, {}) or S(100)
                self:hit(Geom:new{ x = ax - S(6), y = foot, w = cw + S(12), h = foot_h }, function(p)
                    UIManager:close(p)
                    UIManager:nextTick(function()
                        local ui = liveUI()
                        if ui and ui.onHome then ui:onHome() end
                    end)
                end)
            end
            local rpw = Geom:new{ x = x + w - key, y = foot, w = key, h = foot_h }
            glyph(bb, UI.GLYPH.power, rpw, S(22))
            self:hit(rpw, function(p)
                local function act(id) return function()
                    UIManager:close(p)
                    UIManager:nextTick(function() require("dispatcher"):execute({ [id] = true }) end)
                end end
                UI.openList({
                    { text = _("Sleep"), callback = act("suspend") },
                    { text = _("Restart KOReader"), callback = act("restart") },
                    { text = _("Exit KOReader"), callback = act("exit") },
                }, rpw)
            end)
            local rs = Geom:new{ x = rpw.x - key - S(10), y = foot, w = key, h = foot_h }
            glyph(bb, UI.GLYPH.cog, rs, S(22))
            self:hit(rs, function(p)
                UIManager:close(p)
                UIManager:nextTick(function() require("dispatcher"):execute({ bookshelfos_settings = true }) end)
            end)
            if pages > 1 then
                -- (the page, between: ‹ n/m ›; a swipe turns it too)
                local pw = S(170)
                local px = rs.x - S(16) - pw
                local rp = Geom:new{ x = px, y = foot, w = key, h = foot_h }
                local rn = Geom:new{ x = px + pw - key, y = foot, w = key, h = foot_h }
                glyph(bb, "\u{F053}", rp, S(16), o.pg > 1 and Look.INK or Look.LIGHT)
                glyph(bb, "\u{F054}", rn, S(16), o.pg < pages and Look.INK or Look.LIGHT)
                Look.label(bb, o.pg .. "/" .. pages, px + key, foot, pw - 2 * key, foot_h, 11, { align = "center" })
                if o.pg > 1 then self:hit(rp, function(p) o.pg = o.pg - 1 p:refresh("ui") end) end
                if o.pg < pages then self:hit(rn, function(p) o.pg = o.pg + 1 p:refresh("ui") end) end
            end
        end,
        on_swipe = function(self, dir)
            -- (a page of plugins along; down, it goes)
            if dir == "west" then o.pg = o.pg + 1 self:refresh("ui")
            elseif dir == "east" and o.pg > 1 then o.pg = o.pg - 1 self:refresh("ui")
            elseif dir == "south" then self:onClose() end
        end,
        on_close = function()
            StartMenu._live = nil
            StartMenu.launcherDirty(bw, _burger)
        end,
    }
    StartMenu._live = page
    page:show()
    StartMenu.launcherDirty(bw, _burger)
    return page
end

return StartMenu
