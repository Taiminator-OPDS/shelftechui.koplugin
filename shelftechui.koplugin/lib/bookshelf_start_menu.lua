--[[
The start menu (the newspaper on home's bar, the reader's launcher): the news
page, over most of the screen, with your plugins down its left side.

    News · Friday, December 18                              ⟳  ☰  🗑
   ┌[Meanwhile…]──────────────────────────────────────────╱╲──┐
   │ YOUR 2026 WRAPPED!   (comic lettering, halftone)    < NEW! >│  (Wrapped,
   └─────────────────────────────────────────────────────╲╱───┘   while ready)
    PLUGINS            ⇅ 👁  │  All  TheCourt  Slaw        (the sources)
    [S] Storefront           │  checked 17:42
    [L] LocalSend            │  ● Quebec (Attorney General) v. Luamba
    [K] Kindle extensions    │    TheCourt · 2026-12-01
    …                        │  ● R. v. Anderson
    ‹ 1/2 ›                  │    …                               ‹ 1/3 ›
  ─────────────────────────────────────────────────────────────
  (◉)        Close book                                       ⚙   ⏻

Plugins: a tap opens one; a hold moves it (its row goes black with its place
number, ⌃ over it and ⌄ under it; a tap on the row types a place, a tap
anywhere else is done: "startmenu_order") or changes its icon (a glyph, or a picture in
koreader/icons: "startmenu_icons"). 👁: every plugin, KOReader's own too;
crossed out, only the ones you installed ("startmenu_all"). ⇅: the order:
yours (as moved), A to Z, newest first, most opened, last opened
("startmenu_uses"). A plugin opens the way it does from KOReader's menu
(lib/bookshelf_plugin_scan).
News (bos_news): the sources as chips (All, or one), what's new first, a dot
for what you haven't opened. A tap opens it as a book (fetched and made the
first time; started, not finished: a black "Resume" ribbon on the right,
sticking out past the card; finished: grey, at the bottom); a swipe left on
one hides it (gone, with its book); a hold pins it (a thumbtack: never
deleted) or unpins it.
🗑: delete all the news now (pinned items stay), and auto-delete: never, or
after 1, 3, 7, 14 or 30 days ("news_keep_days"). ⟳ checks now (it's checked on its
own when the page opens, every half hour at most); ☰ turns sources on and
off, adds an RSS or Atom feed, removes one you added.
Wrapped (bos_wrapped.ready: 1 December to 9 January; a month's Recap, the
1st to the 10th): a comic panel across the top; a tap opens it.
(◉): your Hardcover picture, which opens Hardcover's settings. (The quote of
the day is on the sleep screen now: bos_daily.installSleepQuote.)

  StartMenu.open(bw, bottom_inset, _burger, context)   context: "library" | "reader"
  StartMenu._live    the menu while it is open
--]]

local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Device = require("device")
local _ = require("gettext")
local T = require("ffi/util").template

local Look = require("bos_look")
local WHITE = require("ffi/blitbuffer").COLOR_WHITE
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

-- A plugin's mark: its glyph, its picture, or its first letter, in a d × d
-- square.
local function mark(bb, x, y, d, p)
    local TextWidget = require("ui/widget/textwidget")
    local m = p.icon
    -- (a picture from koreader/icons, as the icon picker gives it: [icon=NAME])
    local img = m and m:match("^%[icon=([^%]]+)%]$")
    if img then
        local dir = require("datastorage"):getDataDir() .. "/icons/"
        local lfs = require("libs/libkoreader-lfs")
        local file = lfs.attributes(dir .. img .. ".svg", "mode") and dir .. img .. ".svg" or dir .. img .. ".png"
        local ok = pcall(function()
            local iw = require("ui/widget/imagewidget"):new{ file = file, width = d, height = d, alpha = true }
            iw:paintTo(bb, x, y)
            iw:free()
        end)
        if ok then return end
        m = nil
    end
    local face = m and UI.symbolFace(UI.ptForPx(math.floor(d * 0.62))) or Look.serif(UI.ptForPx(math.floor(d * 0.66)), true)
    m = m or (p.title:match("[%w]") or "?"):upper()
    local t = TextWidget:new{ text = m, face = face, fgcolor = Look.INK }
    local sz = t:getSize()
    t:paintTo(bb, x + math.floor((d - sz.w) / 2), y + math.floor((d - sz.h) / 2))
    t:free()
end

-- A glyph, centred in a rect.
local function glyph(bb, g, r, px, color)
    local TextWidget = require("ui/widget/textwidget")
    local t = TextWidget:new{ text = g, face = UI.symbolFace(UI.ptForPx(px)), fgcolor = color or Look.INK }
    local sz = t:getSize()
    t:paintTo(bb, r.x + math.floor((r.w - sz.w) / 2), r.y + math.floor((r.h - sz.h) / 2))
    t:free()
end

-- A thumbtack, comic style (a pinned item): its head, body and flange in
-- black with a white glint, a short needle, a hard grey shadow; centred on
-- cx, from top.
local function tack(bb, cx, top)
    local function shape(dx, dy, ink)
        local function bar(w, h, y, rad)
            local x = cx - math.floor(w / 2) + dx
            if rad then bb:paintRoundedRect(x, top + y + dy, w, h, ink, rad)
            else bb:paintRect(x, top + y + dy, w, h, ink) end
        end
        bar(S(16), S(6), 0, S(3))
        bar(S(9), S(10), S(5))
        bar(S(19), S(5), S(14), S(2))
        bar(S(2), S(8), S(19))
    end
    shape(S(3), S(3), Look.MID or Look.GRAY)
    shape(0, 0, Look.INK)
    bb:paintRect(cx - S(5), top + S(2), S(3), S(2), WHITE)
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

-- ------------------------------------------------------------------ Wrapped

-- a closed polygon (pts: {x, y, x, y, …}) filled, a row at a time
local function fillPoly(bb, pts, color)
    local n = #pts / 2
    local y0, y1 = math.huge, -math.huge
    for i = 2, #pts, 2 do y0 = math.min(y0, pts[i]) y1 = math.max(y1, pts[i]) end
    for yy = math.floor(y0), math.ceil(y1) do
        local cy, xs = yy + 0.5, {}
        for i = 1, n do
            local ax, ay = pts[2 * i - 1], pts[2 * i]
            local j = i % n + 1
            local bx, by = pts[2 * j - 1], pts[2 * j]
            if (ay <= cy and by > cy) or (by <= cy and ay > cy) then
                xs[#xs + 1] = ax + (cy - ay) * (bx - ax) / (by - ay)
            end
        end
        table.sort(xs)
        for k = 1, #xs - 1, 2 do
            local a, b = math.floor(xs[k] + 0.5), math.floor(xs[k + 1] + 0.5)
            if b > a then bb:paintRect(a, yy, b - a, 1, color) end
        end
    end
end

-- a comic burst: spikes points round cx, cy (radii r and r * inner)
local function burst(cx, cy, rx, ry, spikes, inner)
    local pts = {}
    for i = 0, 2 * spikes - 1 do
        local a = math.pi * i / spikes - math.pi / 2 + 0.2
        local k = (i % 2 == 0) and 1 or inner * (1 + 0.08 * math.sin(i * 2.3))
        pts[#pts + 1] = cx + math.cos(a) * rx * k
        pts[#pts + 1] = cy + math.sin(a) * ry * k
    end
    return pts
end

-- comic lettering: the text leaning forward, white, outlined in black, with
-- a hard shadow; fitted to w. Its width.
local function letters(bb, text, file, size, x, y, w, h)
    local Blitbuffer = require("ffi/blitbuffer")
    local TextWidget = require("ui/widget/textwidget")
    local t
    repeat
        if t then t:free() end
        t = TextWidget:new{ text = text, face = Look.face(file, size), fgcolor = Blitbuffer.COLOR_BLACK }
        size = size - 1
    until (t:getSize().w + t:getSize().h * 0.25 + S(10) <= w and t:getSize().h <= h) or size < 8
    local sz = t:getSize()
    local tmp = Blitbuffer.new(sz.w, sz.h, Blitbuffer.TYPE_BB8)
    tmp:fill(WHITE)
    t:paintTo(tmp, 0, 0)
    t:free()
    -- the ink as runs, a row at a time (the top rows pushed right: the lean)
    local runs = {}
    for yy = 0, sz.h - 1 do
        local lean = math.floor((sz.h - yy) * 0.22)
        local start
        for xx = 0, sz.w do
            local dark = xx < sz.w and tmp:getPixel(xx, yy):getColor8().a < 128
            if dark and not start then start = xx
            elseif not dark and start then runs[#runs + 1] = { start + lean, yy, xx - start } start = nil end
        end
    end
    tmp:free()
    local ty = y + math.floor((h - sz.h) / 2)
    local o, sh = math.max(2, S(2)), math.max(3, S(4))
    local function paint(dx, dy, c) for _i, r in ipairs(runs) do bb:paintRect(x + r[1] + dx, ty + r[2] + dy, r[3], 1, c) end end
    for dx = -o, o + sh, 1 do for dy = -o, o + sh, 1 do
        if dx * dx + dy * dy <= o * o or (dx > 0 and dy > 0 and dx == dy) then paint(dx, dy, Look.INK) end
    end end
    for k = 1, sh do paint(o + k, o + k, Look.INK) end
    paint(0, 0, WHITE)
    return sz.w + math.floor(sz.h * 0.22)
end

--- Wrapped's banner, at the top of the start menu while it's ready (1
--- December to 9 January; a month's Recap, the 1st to the 10th): a comic
--- panel; a tap opens it. Its height (0: none).
function StartMenu.wrappedBanner(page, bb, x, y, w)
    local okW, year, seen = pcall(function() return require("bos_wrapped").ready() end)
    if not (okW and year) then return 0 end
    local recap = type(year) == "string"
    local month = recap and os.date("%B", os.time{ year = tonumber(year:sub(1, 4)), month = tonumber(year:sub(6, 7)), day = 1 })
    local h, sh = S(124), S(7)
    local pw, ph = w - sh, h - sh
    -- the panel: a hard shadow, a thick frame, halftone dots thickening to the right
    bb:paintRect(x + sh, y + sh, pw, ph, Look.INK)
    bb:paintRect(x, y, pw, ph, WHITE)
    local step = S(11)
    for gy = y + step, y + ph - step / 2, step do
        local row = math.floor((gy - y) / step)
        for gx = x + step + (row % 2) * math.floor(step / 2), x + pw - step / 2, step do
            local r = math.floor(step * 0.42 * ((gx - x) / pw) ^ 1.6)
            if r >= 1 then bb:paintCircle(gx, gy, r, Look.LIGHT) end
        end
    end
    local fr = math.max(3, S(4))
    for k = 0, fr - 1 do bb:paintBorder(x + k, y + k, pw - 2 * k, ph - 2 * k, 1, Look.INK) end
    -- the burst, at the right, over the frame
    local br = math.floor(h * 0.62)
    local bx, by = x + pw - math.floor(br * 0.95), y + math.floor(ph / 2)
    fillPoly(bb, burst(bx + sh, by + sh, br * 1.12, br * 0.86, 11, 0.7), Look.INK)
    fillPoly(bb, burst(bx, by, br * 1.12, br * 0.86, 11, 0.7), Look.INK)
    fillPoly(bb, burst(bx, by, br * 1.12 - fr * 1.6, br * 0.86 - fr * 1.6, 11, 0.7), WHITE)
    local bt = not seen and _("NEW!") or (recap and month:sub(1, 3):upper() or tostring(year))
    local bw2 = math.floor(br * 1.1)
    letters(bb, bt, "Inter-ExtraBold.ttf", 20, bx - math.floor(bw2 / 2), by - math.floor(br * 0.4), bw2, math.floor(br * 0.8))
    -- the caption box, over the top left corner
    local cap = recap and _("Meanwhile, last month…") or _("Meanwhile, in your library…")
    local cf = Look.face("RobotoCondensed-BoldItalic.ttf", 9)
    local cw = math.min(Look.textWidth(cap, 9, true, cf) + S(20), math.floor(pw * 0.5))
    local cx, cy, chh = x + S(14), y - S(8), S(30)
    bb:paintRect(cx + S(3), cy + S(3), cw, chh, Look.INK)
    bb:paintRect(cx, cy, cw, chh, WHITE)
    bb:paintBorder(cx, cy, cw, chh, math.max(2, S(2)), Look.INK)
    Look.label(bb, cap, cx, cy, cw, chh, 9, { face = cf, keep_case = true, align = "center" })
    -- the title, and what a tap does
    local room = bx - math.floor(br * 1.12) - x - S(20)
    local title = recap and T(_("Your %1 recap!"), month) or T(_("Your %1 Wrapped!"), year)
    letters(bb, title:upper(), "Inter-ExtraBold.ttf", 30, x + S(22), cy + chh + S(2), room, S(62))
    Look.label(bb, seen and _("Tap for another look ›") or _("Tap to open it ›"), x + S(24), y + ph - S(36), room, S(26), 10,
        { face = Look.face("RobotoCondensed-Bold.ttf", 10), keep_case = true })
    page:hit(Geom:new{ x = x, y = y - S(8), w = w, h = h + S(8) }, function(p)
        UIManager:close(p)
        UIManager:nextTick(function() require("bos_wrapped").open(year) end)
    end)
    return h
end

function StartMenu.open(bw, bottom_inset, _burger, context)
    if StartMenu._live and not StartMenu._live.closed then UIManager:close(StartMenu._live) end
    local Store = require("bos_settings_store")
    local HC = require("bos_hardcover")
    local News = require("bos_news")
    local in_reader = context == "reader"
    local all = plugins()
    local mine = {}
    local function regroup()
        mine = {}
        for _i, q in ipairs(all) do if q.yours then mine[#mine + 1] = q end end
    end
    regroup()
    -- (the eye: every plugin, or yours; as it was left. src: the news
    -- source shown, nil for all of them)
    local o = { all = Store.get("startmenu_all") ~= false, pg = 1, npg = 1, src = Store.get("news_shown") }
    if #mine == 0 then o.all = true end
    -- moving a plugin (o.moving: its key): its place in the list shown,
    -- and a move by delta or to place n (the order kept: those shown, then
    -- the rest as they were)
    local function shown() return o.all and all or mine end
    local function place()
        for j, q in ipairs(shown()) do if q.key == o.moving then return j, #shown() end end
        return 1, #shown()
    end
    local function move(pg, delta, to)
        local l = shown()
        local from = place()
        to = math.max(1, math.min(#l, to or (from + delta)))
        if to == from then return end
        table.insert(l, to, table.remove(l, from))
        local keys, seen = {}, {}
        for _j, q in ipairs(l) do keys[#keys + 1] = q.key seen[q.key] = true end
        for _j, q in ipairs(all) do if not seen[q.key] then keys[#keys + 1] = q.key end end
        Store.set("startmenu_order", keys)
        Store.set("startmenu_sort", nil) -- (a move is your order)
        all = plugins()
        regroup()
        o.pg = math.floor((to - 1) / (o.per or 1)) + 1
        pg:refresh("ui")
    end
    local W, H = Screen:getWidth(), Screen:getHeight()
    local page
    page = Page:new{
        caption = _("News") .. " \u{00B7} " .. os.date("%A, %B ") .. tonumber(os.date("%d")),
        card = { w = W, h = math.floor(H * 0.88), bottom = (bottom_inset or S(48)) + S(6), no_close = true },
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            local key = S(44)
            local hh = Page.HEADER_H + S(8)
            -- the header's keys: delete (the trash, in the corner), the sources
            -- (☰), and check now (⟳)
            local rdel = Geom:new{ x = r.x + r.w - key - S(14), y = r.y + Look.LINE, w = key, h = hh }
            glyph(bb, "\u{F1F8}", rdel, S(19))
            self:hit(rdel, function(p) StartMenu.trashMenu(p, rdel, o) end)
            local rsrc = Geom:new{ x = rdel.x - key - S(6), y = rdel.y, w = key, h = hh }
            glyph(bb, "\u{F1DE}", rsrc, S(20))
            self:hit(rsrc, function(p) StartMenu.sourcesMenu(p, rsrc, o) end)
            local rref = Geom:new{ x = rsrc.x - key - S(6), y = rsrc.y, w = key, h = hh }
            glyph(bb, "\u{F021}", rref, S(19), News._busy and Look.LIGHT or nil)
            self:hit(rref, function(p)
                News.refresh(function() if not p.closed then p:refresh("ui") end end, true)
                p:refresh("ui")
            end)
            -- Wrapped, while it's ready: a banner across the top
            local wb = StartMenu.wrappedBanner(self, bb, x, y + S(10), w)
            if wb > 0 then y = y + S(10) + wb + S(22) end
            local foot_h = S(52)
            local foot = r.y + r.h - S(12) - foot_h
            local bottom = foot - S(16)
            local lw = math.max(S(140), math.floor(w * 0.25))
            local gapc = S(24)
            local nx, nw = x + lw + gapc, w - lw - gapc
            bb:paintRect(x + lw + math.floor(gapc / 2), y, Look.LINE, bottom - y, Look.LIGHT)
            local function pager(px, pw, at, n, of, set)
                -- (‹ n/m ›, at the foot of a column)
                if of <= 1 then return end
                local rp = Geom:new{ x = px, y = at, w = key, h = S(40) }
                local rn = Geom:new{ x = px + pw - key, y = at, w = key, h = S(40) }
                glyph(bb, "\u{F053}", rp, S(15), n > 1 and Look.INK or Look.LIGHT)
                glyph(bb, "\u{F054}", rn, S(15), n < of and Look.INK or Look.LIGHT)
                Look.label(bb, n .. "/" .. of, px + key, at, pw - 2 * key, S(40), 11, { align = "center" })
                if n > 1 then self:hit(rp, function(p) set(n - 1) p:refresh("ui") end) end
                if n < of then self:hit(rn, function(p) set(n + 1) p:refresh("ui") end) end
            end

            -- ---------------------------------------------------- the plugins
            local sk = S(38)
            local er = Geom:new{ x = x + lw - sk, y = y, w = sk, h = S(34) }
            glyph(bb, o.all and "\u{F06E}" or "\u{F070}", er, S(18), #mine == 0 and Look.LIGHT or nil)
            if #mine > 0 then
                self:hit(er, function(p)
                    o.all, o.pg = not o.all, 1
                    Store.set("startmenu_all", o.all)
                    p:refresh("ui")
                end)
            end
            local sr = Geom:new{ x = er.x - sk - S(2), y = y, w = sk, h = S(34) }
            glyph(bb, "\u{F0DC}", sr, S(17))
            self:hit(sr, function(p)
                local cur = Store.get("startmenu_sort") or "mine"
                local items = {}
                for _i, s in ipairs(SORTS) do
                    items[#items + 1] = { text = (s[1] == cur and "\u{2713}  " or "     ") .. s[2], callback = function()
                        Store.set("startmenu_sort", s[1] ~= "mine" and s[1] or nil)
                        all = plugins()
                        regroup()
                        o.pg = 1
                        p:refresh("ui")
                    end }
                end
                UI.openList(items, sr)
            end)
            Look.label(bb, o.moving and _("Moving") or _("Plugins"), x, y, lw - 2 * sk - S(6), S(34), 10,
                { color = Look.GRAY })
            local list = o.all and all or mine
            local rh, d = S(58), S(34)
            local ly = y + S(44)
            local rows = math.max(1, math.floor((bottom - S(44) - ly) / rh))
            local pages = math.max(1, math.ceil(#list / rows))
            o.per = rows
            o.pg = math.max(1, math.min(o.pg, pages))
            if #list == 0 then
                Page.wrap(bb, _("No plugins to show."), Look.serif(14, false, true), x, ly, lw, 2, S(22), Look.GRAY)
            end
            local mrow
            for i = (o.pg - 1) * rows + 1, math.min(#list, o.pg * rows) do
                local ry = ly + (i - (o.pg - 1) * rows - 1) * rh
                local p = list[i]
                local rect = Geom:new{ x = x, y = ry, w = lw, h = rh }
                if p.key == o.moving then
                    -- (the one moving: black, its place where its mark was)
                    mrow = rect
                    bb:paintRoundedRect(x - S(6), ry + S(4), lw + S(12), rh - S(8), Look.INK, S(8))
                    Look.label(bb, tostring(i), x, ry, d, rh, 15, { align = "center", color = WHITE })
                    Look.label(bb, p.title, x + d + S(14), ry, lw - d - S(14), rh, 12,
                        { keep_case = true, color = WHITE })
                else
                    mark(bb, x, ry + math.floor((rh - d) / 2), d, p)
                    Look.label(bb, p.title, x + d + S(14), ry, lw - d - S(14), rh, 12, { keep_case = true })
                end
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
                        o.moving = p.key
                        pg:refresh("ui")
                    end }, { text = _("Change icon…"), callback = function()
                        require("lib/bookshelf_icons_library"):show(function(v)
                            if v and v ~= "" then set(v) end
                        end, { dynamic = false, svg = true })
                    end } }
                    if p.custom then items[2] = { text = _("Its own icon"), callback = function() set(nil) end } end
                    UI.openList(items, rect)
                end)
            end
            pager(x, lw, bottom - S(40), o.pg, pages, function(n) o.pg = n end)
            -- the mover: ⌃ over the row, ⌄ under it (on the rows next to it);
            -- its hits saved for last, so they come before everything else
            local mover = {}
            if mrow then
                local n, of = place()
                local cw, ch = math.min(lw, S(96)), S(32)
                local cx = x + math.floor((lw - cw) / 2)
                for _i, c in ipairs({ { -1, mrow.y - ch + S(2), "\u{F077}", n > 1 },
                        { 1, mrow.y + mrow.h - S(2), "\u{F078}", n < of } }) do
                    local cr = Look.button(bb, cx, c[2], cw, ch, nil, { enabled = c[4],
                        paint = function(b2, bx, by, bw2, bh, ink)
                            glyph(b2, c[3], Geom:new{ x = bx, y = by, w = bw2, h = bh }, S(18), ink)
                        end })
                    if c[4] then mover[#mover + 1] = { cr, function(pg) move(pg, c[1]) end } end
                end
                -- (the row: type a place)
                mover[#mover + 1] = { mrow, function(pg)
                    local InputDialog = require("ui/widget/inputdialog")
                    local dlg
                    dlg = InputDialog:new{
                        title = T(_("Move to place (1–%1)"), of), input = tostring(n), input_type = "number",
                        buttons = { {
                            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
                            { text = _("Move"), is_enter_default = true, callback = function()
                                local v = tonumber(dlg:getInputText())
                                UIManager:close(dlg)
                                if v then move(pg, nil, math.floor(v)) end
                            end },
                        } },
                    }
                    UIManager:show(dlg)
                    dlg:onShowKeyboard()
                end }
            elseif o.moving and place() then
                -- (moved off this page: the page it's on)
                o.pg = math.floor((place() - 1) / rows) + 1
            end

            -- ---------------------------------------------------- the news
            local sources = {}
            for _i, s in ipairs(News.sources()) do if s.on then sources[#sources + 1] = s end end
            if o.src then
                local found = false
                for _i, s in ipairs(sources) do if s.id == o.src then found = true end end
                if not found then o.src = nil end
            end
            local cx, ch = nx, S(40)
            local chips = { { id = nil, short = _("All") } }
            for _i, s in ipairs(sources) do chips[#chips + 1] = s end
            for _i, c in ipairs(chips) do
                local cw = Look.textWidth(c.short, 11) + S(30)
                if cx + cw > nx + nw then break end
                local rc = Look.button(bb, cx, y, cw, ch, c.short, { size = 11, keep_case = true, on = o.src == c.id })
                self:hit(rc, function(p)
                    o.src, o.npg = c.id, 1
                    Store.set("news_shown", c.id)
                    p:refresh("ui")
                end)
                cx = cx + cw + S(10)
            end
            local sy = y + ch + S(10)
            -- (one source: its state; all: the first that has a problem, else when checked)
            local status = News.status(o.src)
            if not o.src then
                for _i, s in ipairs(sources) do
                    local st = News.status(s.id)
                    if News.problemOf(s.id) then status = s.short .. ": " .. st break end
                end
            end
            Look.label(bb, status, nx, sy, nw, S(24), 9, { color = Look.GRAY, keep_case = true })
            local iy0 = sy + S(34)
            local items = #sources > 0 and News.items(o.src) or {}
            -- (pages of items as they fit: titles wrap to two lines)
            local tface, mface = Look.serif(14, true), Look.serif(10)
            local gut = S(22)
            -- (the title face's own line height, so two lines cut short fit exactly)
            local tl = Page.wrap(nil, "Ag", tface, 0, 0, nw - gut)
            local heights = {}
            for i, it in ipairs(items) do
                heights[i] = Page.wrap(nil, it.title or "", tface, 0, 0, nw - gut, 2, tl) + S(24) + S(16)
            end
            local starts, yy = { 1 }, 0
            local room = bottom - S(44) - iy0
            for i = 1, #items do
                if yy + heights[i] > room and yy > 0 then starts[#starts + 1] = i yy = 0 end
                yy = yy + heights[i]
            end
            local npages = #items > 0 and #starts or 1
            o.npg = math.max(1, math.min(o.npg, npages))
            local short = {}
            for _i, s in ipairs(News.sources()) do short[s.id] = s.short end
            if #sources == 0 then
                Page.wrap(bb, _("No news sources are on. ☰ above turns them on, or adds a feed."),
                    Look.serif(14, false, true), nx, iy0, nw, 3, S(22), Look.GRAY)
            elseif #items == 0 then
                Page.wrap(bb, News._busy and _("Checking for news…") or _("Nothing yet. ⟳ above checks now (on Wi-Fi)."),
                    Look.serif(14, false, true), nx, iy0, nw, 3, S(22), Look.GRAY)
            end
            local iy = iy0
            o.rows = {}
            local last = (starts[o.npg + 1] or (#items + 1)) - 1
            for i = starts[o.npg] or 1, math.min(#items, last) do
                local it = items[i]
                local done = it.state == "done"
                -- (started, not finished: a black "Resume" ribbon on the right,
                -- sticking out past the card's edge, folded round behind it)
                local rib_w = 0
                if it.state == "reading" then
                    local rt = _("Resume")
                    local rh, nd, over = S(26), S(8), S(10)
                    local edge = r.x + r.w
                    rib_w = Look.textWidth(rt, 9, true) + S(30)
                    local rx, ry = edge + over - rib_w, iy + math.floor((tl - rh) / 2)
                    -- a hard shadow, the ribbon, its notched end, the fold
                    bb:paintRect(rx + S(4), ry + S(4), edge - rx - S(4), rh, Look.MID or Look.GRAY)
                    bb:paintRect(rx, ry, rib_w, rh, Look.INK)
                    for yy = 0, rh - 1 do
                        local cut = nd - math.floor(math.abs(yy - (rh - 1) / 2) * 2 * nd / rh)
                        if cut > 0 then bb:paintRect(rx, ry + yy, cut, 1, WHITE) end
                    end
                    for k = 0, over - 1 do bb:paintRect(edge, ry + rh + k, over - k, 1, Look.INK) end
                    Look.label(bb, rt, rx + nd, ry, rib_w - nd - over, rh, 9,
                        { color = WHITE, keep_case = true, bold = true, align = "center" })
                    rib_w = rib_w - over - (edge - (nx + nw)) + S(10)
                end
                local th = Page.wrap(bb, it.title or "", tface, nx + gut, iy, nw - gut - rib_w, 2, tl,
                    done and Look.GRAY or nil)
                if it.pinned then
                    tack(bb, nx + math.floor(gut / 2) - S(6), iy + S(1))
                elseif not it.read and not done then
                    local dd = S(10)
                    bb:paintRect(nx + S(2), iy + S(8), dd, dd, Look.INK)
                end
                local meta = {}
                if not o.src then meta[#meta + 1] = short[it.src] end
                if it.cite and it.cite ~= "" then meta[#meta + 1] = it.cite end
                if it.date then meta[#meta + 1] = it.date end
                if it.subjects and it.subjects ~= "" then meta[#meta + 1] = it.subjects end
                local mx, my = nx + gut, iy + th - S(2)
                Look.label(bb, table.concat(meta, " \u{00B7} "), mx, my, nw - (mx - nx), S(24), 10,
                    { color = Look.GRAY, keep_case = true, face = mface })
                local rect = Geom:new{ x = nx, y = iy, w = nw, h = heights[i] - S(6) }
                o.rows[#o.rows + 1] = { rect = rect, it = it }
                self:hit(rect, function(p)
                    UIManager:close(p)
                    UIManager:nextTick(function() News.open(it) end)
                end, function(p)
                    -- (held: pinned, or not)
                    News.pin(it, not it.pinned)
                    p:refresh("ui")
                    UIManager:show(require("ui/widget/notification"):new{
                        text = it.pinned and _("Pinned: kept when news is deleted") or _("Unpinned") })
                end)
                iy = iy + heights[i]
            end
            pager(nx, nw, bottom - S(40), o.npg, npages, function(n) o.npg = n end)

            -- the foot: (you, and your friends) · Close book · ⏻, no boxes
            bb:paintRect(r.x + S(12), foot - S(8), r.w - S(24), Look.LINE, Look.INK)
            local ax = x
            if HC.signedIn() then
                local dv = S(40)
                local ay = foot + math.floor((foot_h - dv) / 2)
                avatar(bb, ax, ay, dv)
                -- (the friends glyph beside it: your picture opens them)
                local fr = Geom:new{ x = ax + dv + S(6), y = foot, w = S(30), h = foot_h }
                glyph(bb, "\u{F0C0}", fr, S(18))
                local spot = Geom:new{ x = ax - S(6), y = foot, w = dv + S(42), h = foot_h }
                self:hit(spot, function(p)
                    UIManager:close(p)
                    UIManager:nextTick(function() require("bos_hardcover_ui").friends(spot) end)
                end)
                ax = ax + dv + S(48)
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
            if o.moving then
                -- (moving: a tap anywhere else is done)
                self:hit(self.card_rect, function(p) o.moving = nil p:refresh("ui") end)
                for _i, m in ipairs(mover) do self:hit(m[1], m[2]) end
            end
        end,
        on_swipe = function(self, dir, ges)
            -- (left on an item: hidden; else a page of news along; down, it goes)
            local at = ges and ges.pos
            if dir == "west" and at then
                for _i, row in ipairs(o.rows or {}) do
                    local rr = row.rect
                    if at.x >= rr.x and at.x < rr.x + rr.w and at.y >= rr.y and at.y < rr.y + rr.h then
                        return StartMenu.hideItem(self, row.it, o)
                    end
                end
            end
            if dir == "west" then o.npg = o.npg + 1 self:refresh("ui")
            elseif dir == "east" and o.npg > 1 then o.npg = o.npg - 1 self:refresh("ui")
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
    -- (old news deleted as set; news checked on its own: every half hour at most, on Wi-Fi)
    if News.autoPurge() > 0 then page:refresh("ui") end
    -- (news books from before they had covers: theirs, a few at a time)
    UIManager:scheduleIn(1, function() pcall(News.coverOld, 4) end)
    News.refresh(function() if not page.closed then page:refresh("ui") end end)
    return page
end

--- An item hidden (swiped left): gone with its book, and not brought back
--- by its feed. A pinned one stays.
function StartMenu.hideItem(page, it, o)
    if it.pinned then
        UIManager:show(require("ui/widget/notification"):new{ text = _("Pinned: hold it to unpin it first") })
        return true
    end
    require("bos_news").hide(it)
    page:refresh("ui")
    UIManager:show(require("ui/widget/notification"):new{ text = T(_("Hidden: %1"), it.title or "") })
    return true
end

--- The trash: delete all the news now (pinned items stay), and auto-delete.
function StartMenu.trashMenu(page, anchor, o)
    local News = require("bos_news")
    local Store = require("bos_settings_store")
    local cur = Store.get("news_keep_days")
    local items = { { text = _("Delete all news now (pinned stay)"), callback = function()
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = _("Delete all news items, and the books made from them? Pinned items stay."),
            ok_text = _("Delete"),
            ok_callback = function()
                local n = News.purge()
                o.npg = 1
                page:refresh("ui")
                UIManager:show(require("ui/widget/notification"):new{ text = T(_("%1 deleted"), n) })
            end,
        })
    end } }
    local function pick(days, label)
        items[#items + 1] = { text = (cur == days and "\u{2713}  " or "     ") .. label, callback = function()
            Store.set("news_keep_days", days)
            if News.autoPurge() > 0 then o.npg = 1 end
            page:refresh("ui")
        end }
    end
    pick(nil, _("Auto-delete: never"))
    for _i, d in ipairs(News.KEEP_DAYS) do
        pick(d, d == 1 and _("Auto-delete after a day") or T(_("Auto-delete after %1 days"), d))
    end
    UI.openList(items, anchor)
end

--- ☰: the news sources on or off, a feed added, one you added removed.
function StartMenu.sourcesMenu(page, anchor, o)
    local News = require("bos_news")
    local items = {}
    for _i, s in ipairs(News.sources()) do
        items[#items + 1] = { text = (s.on and "\u{2713}  " or "     ") .. s.name, callback = function()
            News.toggle(s.id)
            page:refresh("ui")
            News.refresh(function() if not page.closed then page:refresh("ui") end end, true)
        end }
    end
    items[#items + 1] = { text = _("Add a feed (RSS or Atom)…"), callback = function()
        local InputDialog = require("ui/widget/inputdialog")
        local dlg
        dlg = InputDialog:new{
            title = _("Add a feed"),
            input_hint = "https://example.com/feed.xml",
            buttons = { {
                { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
                { text = _("Add"), is_enter_default = true, callback = function()
                    local url = dlg:getInputText()
                    UIManager:close(dlg)
                    local id = News.addFeed(url)
                    if id then
                        o.src, o.npg = id, 1
                        page:refresh("ui")
                        News.refresh(function() if not page.closed then page:refresh("ui") end end, true)
                    end
                end },
            } },
        }
        UIManager:show(dlg)
        dlg:onShowKeyboard()
    end }
    for _i, s in ipairs(News.sources()) do
        if not s.preset then
            items[#items + 1] = { text = T(_("Remove %1"), s.name), callback = function()
                News.remove(s.id)
                if o.src == s.id then o.src = nil end
                page:refresh("ui")
            end }
        end
    end
    UI.openList(items, anchor)
end

return StartMenu
