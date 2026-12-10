--[[
The reading summary (Bookshelf home): swipe down from the top of the shelf.

    6:42 PM                                   82%  ⌔     ← the status line
    ████████████████████████████████████████████████
    █ 42 MIN │ 5 H 10 │ 6 DAYS │ 12             ›  █     ← your figures, white on
    █ TODAY  │ 7 DAYS │ STREAK │ THIS YEAR         █        black: tap for Insights
    ████████████████████████████████████████████████
    ┌──┐  ┌──┐  ┌──┐  ┌──┐                              ← the books you read last:
    │░░│  │░░│  │▓▓│  │░░│                                 tap one to open it; each
    │▓▓│  │▓▓│  │▓▓│  │░░│                                 solid up to how far you
    └──┘  └──┘  └──┘  └──┘                                  are, washed out above
    ┌──────────────────────────────────────────────┐
    │ lugubrious · Moby-Dick       [⟳] [✗] [■✓■]   │     ← the next word due, from
    │ …It is a lugubrious and melancholy…  ALL WORDS › │      KOReader's vocabulary
    └──────────────────────────────────────────────┘        builder (bos_dict's Words);
                                                            tap the card: look it up

Figures from KOReader's reading statistics (statistics.sqlite3), read only;
covers from Bookshelf (or KOReader's cover browser). Tap outside it, swipe
up, or press Back to close.
--]]

local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("gettext")

local Store = require("bos_settings_store")
local UI = require("bos_ui")
local S, BLACK, WHITE = UI.S, UI.BLACK, UI.WHITE
local Screen = Device.screen

local function inside(pos, r)
    return pos and r and pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h
end

-- ---------------------------------------------------------------------------
-- Figures (KOReader's statistics database, read-only)
-- ---------------------------------------------------------------------------

local function withDB(fn)
    local DataStorage = require("datastorage")
    local path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    local lfs = require("libs/libkoreader-lfs")
    if lfs.attributes(path, "mode") ~= "file" then return nil end
    local SQ3 = require("lua-ljsqlite3/init")
    local ok_o, conn = pcall(SQ3.open, path, "ro")
    if not ok_o or not conn then return nil end
    local ok, res = pcall(function()
        conn:exec("PRAGMA busy_timeout=200;")
        return fn(conn)
    end)
    conn:close()
    if not ok then logger.warn("ShelfTechUI: statistics query failed:", res) return nil end
    return res
end

local function maxSec()
    local stats = G_reader_settings:readSetting("statistics")
    return (stats and stats.max_sec) or 120
end

local function dayStart(t)
    local d = os.date("*t", t)
    return os.time({ year = d.year, month = d.month, day = d.day, hour = 0, min = 0, sec = 0 })
end

--- Seconds read since `since` (each page capped, as KOReader counts it).
local function secondsSince(conn, since)
    local stmt = conn:prepare("SELECT sum(min(duration, ?)) FROM page_stat_data WHERE start_time >= ?")
    local row = stmt:reset():bind(maxSec(), since):step()
    stmt:close()
    return tonumber(row and row[1]) or 0
end

local function figures()
    return withDB(function(conn)
        local now = os.time()
        local today = dayStart(now)
        local f = {}
        f.today = secondsSince(conn, today)
        f.week = secondsSince(conn, today - 6 * 86400)
        -- streak: consecutive days with some reading, ending today (or
        -- yesterday, so the morning doesn't break it)
        local days = {}
        local stmt = conn:prepare("SELECT DISTINCT strftime('%Y-%m-%d', start_time, 'unixepoch', 'localtime') "
            .. "FROM page_stat_data WHERE start_time >= ?")
        local row = stmt:reset():bind(today - 400 * 86400):step()
        while row do
            days[row[1]] = true
            row = stmt:step()
        end
        stmt:close()
        local streak, t = 0, now
        if not days[os.date("%Y-%m-%d", t)] then t = t - 86400 end
        while days[os.date("%Y-%m-%d", t)] do
            streak = streak + 1
            t = t - 86400
        end
        f.streak = streak
        local y = os.date("*t", now)
        local year_start = os.time({ year = y.year, month = 1, day = 1, hour = 0 })
        stmt = conn:prepare("SELECT count(DISTINCT id_book) FROM page_stat_data WHERE start_time >= ?")
        row = stmt:reset():bind(year_start):step()
        stmt:close()
        f.books_year = tonumber(row and row[1]) or 0
        return f
    end)
end

--- Seconds spent reading one book (by KOReader's partial md5).
local function bookSeconds(conn, file)
    local util = require("util")
    local md5 = util.partialMD5(file)
    if not md5 then return nil end
    local stmt = conn:prepare("SELECT sum(min(p.duration, ?)) FROM page_stat_data p "
        .. "JOIN book b ON b.id = p.id_book WHERE b.md5 = ?")
    local row = stmt:reset():bind(maxSec(), md5):step()
    stmt:close()
    return tonumber(row and row[1])
end

local function duration(sec, short)
    sec = sec or 0
    local m = math.floor(sec / 60 + 0.5)
    if m < 60 then return T(short and _("%1m") or _("%1 min"), m) end
    local h = math.floor(m / 60)
    m = m % 60
    if short then return T(_("%1h%2"), h, string.format("%02d", m)) end
    return m > 0 and T(_("%1 h %2"), h, string.format("%02d", m)) or T(_("%1 h"), h)
end

-- ---------------------------------------------------------------------------
-- Recent books
-- ---------------------------------------------------------------------------

local function recentFiles(n)
    local out = {}
    local ok, ReadHistory = pcall(require, "readhistory")
    if not ok then return out end
    pcall(function() ReadHistory:reload() end)
    local lfs = require("libs/libkoreader-lfs")
    for _i, e in ipairs(ReadHistory.hist or {}) do
        if #out >= n then break end
        if e.file and not e.dim and lfs.attributes(e.file, "mode") == "file" then
            table.insert(out, { file = e.file, title = e.text })
        end
    end
    return out
end

local function coverBB(file)
    local okR, Repo = pcall(require, "lib/bookshelf_book_repository")
    if okR and Repo and Repo.getCoverBB then
        local ok, bb = pcall(Repo.getCoverBB, file)
        if ok and bb then return bb end
    end
    local okB, BIM = pcall(require, "bookinfomanager")
    if okB and BIM then
        local ok, info = pcall(BIM.getBookInfo, BIM, file, true)
        if ok and info and info.cover_bb and not info.ignore_cover then return info.cover_bb end
    end
end

local function titleOf(entry)
    local title = entry.title or entry.file:match("([^/]+)$") or ""
    return (title:gsub("%.%w+$", ""))
end

local Look = require("bos_look")

-- A part of the panel that draws its own keys: paintTo records each key's
-- rect and what it does (self:hit), a tap runs the one under it.
local Part = InputContainer:extend{ width = nil, height = nil }

function Part:init()
    self.dimen = Geom:new{ w = self.width, h = self.height }
    local range = function() return self.dimen end
    self.ges_events = { TapPart = { GestureRange:new{ ges = "tap", range = range } } }
end
function Part:getSize() return Geom:new{ w = self.width, h = self.height } end
function Part:hit(rect, fn) table.insert(self.hits, { rect = rect, fn = fn }) end
function Part:onTapPart(_, ges)
    for i = #(self.hits or {}), 1, -1 do
        local h = self.hits[i]
        if inside(ges.pos, h.rect) then h.fn() return true end
    end
    return false
end
function Part:repaint()
    UIManager:widgetRepaint(self, self.dimen.x, self.dimen.y)
    UIManager:setDirty(nil, "ui", self.dimen)
end

--- Your figures, white on black; the band is the key to Insights.
local Band = Part:extend{ items = nil, on_tap = nil }

function Band:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    self.hits = {}
    local sh = Look.SHADOW_SMALL
    local w, h = self.width - sh, self.height - sh - S(2)
    Look.box(bb, x, y, w, h, { fill = BLACK, shadow = sh })
    local cw = math.floor((w - S(46)) / #self.items)
    for i, it in ipairs(self.items) do
        local fx = x + (i - 1) * cw
        Look.label(bb, it.value, fx, y + S(10), cw, S(32), 17, { align = "center", color = WHITE })
        Look.label(bb, it.label, fx, y + S(42), cw, S(18), 8, { align = "center", color = WHITE })
        if i > 1 then bb:paintRect(fx, y + S(14), math.max(1, S(1)), h - S(28), WHITE) end
    end
    Look.label(bb, "\u{203A}", x + w - S(46), y, S(40), h, 22, { align = "center", color = WHITE })
    self:hit(Geom:new{ x = x, y = y, w = w, h = h }, self.on_tap)
end

--- The books you read last, in one row: each cover in full up to how far
--- you are, washed out above it (a book half read: its lower half solid).
local Covers = Part:extend{ books = nil, on_open = nil }
Covers.H = S(132)

function Covers:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    self.hits = {}
    bb:paintRect(x, y, self.width, self.height, WHITE)
    local n = #self.books
    local ch = Covers.H
    local cw = math.floor(ch / 1.5)
    local sh = Look.SHADOW_SMALL
    -- spread across the panel, the first at its left edge
    local gap = n > 1 and math.min(S(40), math.floor((self.width - sh - n * cw) / (n - 1))) or 0
    local badges = Store.get("summary_badges") ~= false
    for i, b in ipairs(self.books) do
        local cx = x + (i - 1) * (cw + gap)
        if sh > 0 then bb:paintRect(cx + sh, y + sh, cw, ch, UI.shadowGray()) end
        local drawn = false
        if b.cover then
            drawn = pcall(function()
                local scaled = b.cover:scale(cw, ch)
                bb:blitFrom(scaled, cx, y, 0, 0, cw, ch)
                scaled:free()
            end)
        end
        if not drawn then
            bb:paintRect(cx, y, cw, ch, WHITE)
            Look.stripes(bb, cx, y, cw, ch)
            require("bos_page").wrap(bb, titleOf(b), Look.serif(12, true), cx + S(6), y + S(8), cw - S(12), 4, S(18))
        end
        -- how far: solid below, washed out above, a hairline between
        local pct = math.max(0, math.min(1, b.pct or 0))
        local solid = math.floor(ch * pct + 0.5)
        if solid < ch then
            bb:lightenRect(cx, y, cw, ch - solid, 0.72)
            if solid > 0 then bb:paintRect(cx, y + ch - solid - math.max(1, S(1)), cw, math.max(1, S(1)), BLACK) end
        end
        local t = UI.line()
        bb:paintRect(cx, y, cw, t, BLACK) bb:paintRect(cx, y + ch - t, cw, t, BLACK)
        bb:paintRect(cx, y, t, ch, BLACK) bb:paintRect(cx + cw - t, y, t, ch, BLACK)
        if badges and b.seconds and b.seconds > 0 then
            local text = duration(b.seconds, true)
            local tw = Look.textWidth(Look.case(text), 9) + S(10)
            Look.box(bb, cx + cw - tw - S(4), y + ch - S(22), tw, S(18), { fill = BLACK, border = 0 })
            Look.label(bb, text, cx + cw - tw - S(4), y + ch - S(22), tw, S(18), 9, { align = "center", color = WHITE })
        end
        local file = b.file
        self:hit(Geom:new{ x = cx, y = y, w = cw, h = ch }, function() self.on_open(file) end)
    end
end

--- The next word due, reviewed here: ✓ (got it), ✗ (forgot), ⟳ (another);
--- tap anywhere else on the card to look it up, "All words ›" for My words.
local Words = Part:extend{ due = nil, panel = nil }
Words.CARD = S(100)

function Words:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    self.hits = {}
    local Dict = require("bos_dict")
    local Page = require("bos_page")
    local sh = Look.SHADOW_SMALL
    local w, ch = self.width - sh, Words.CARD
    local i = self.i or 1
    local it = self.due[i]
    local panel = self.panel
    bb:paintRect(x, y, self.width, self.height, WHITE)
    Look.box(bb, x, y, w, ch, { shadow = sh })
    local ix, iw = x + S(16), w - S(32)
    -- the card is the word: a tap anywhere looks it up (the keys and
    -- All words ›, added after, are found first)
    if it then
        self:hit(Geom:new{ x = x, y = y, w = w, h = ch },
            function() panel:closeThen(function() Dict.lookUp(it.word) end) end)
    end
    -- row 1: the word (and its book) | ⟳ ✗ ✓ ; row 2: where you met it | All words ›
    local r1, r1h = y + S(10), S(44)
    local r2 = r1 + r1h + S(8)
    local aw = Look.textWidth(Look.case(_("All words") .. " \u{203A}"), 11) + S(4)
    Look.label(bb, _("All words") .. " \u{203A}", ix + iw - aw, r2, aw, S(26), 11, { align = "right" })
    self:hit(Geom:new{ x = ix + iw - aw - S(10), y = r2 - S(8), w = aw + S(26), h = y + ch - r2 + S(8) },
        function() panel:closeThen(function() Dict.words() end) end)
    if not it then
        Page.wrap(bb, T(_("All reviewed: %1 known, %2 to see again soon."), self.got or 0, self.forgot or 0),
            Look.serif(17, false, true), ix, r1 + S(8), iw, 1, S(28))
        return
    end
    local kh, kw, gap = S(42), S(50), S(8)
    local keys_w = 3 * kw + 2 * gap
    local ww = iw - keys_w - S(14)
    local wf = Look.serif(22, true)
    local used = Look.label(bb, it.word, ix, r1, ww, r1h, 22, { keep_case = true, bold = false, face = wf }) or 0
    if it.book and used + S(40) < ww then
        Look.label(bb, "\u{00B7} " .. it.book, ix + used + S(10), r1 + S(3), ww - used - S(10), r1h, 12,
            { keep_case = true, bold = false, face = Look.serif(12, false, true) })
    end
    local c = Dict.wordContext(it)
    if c then Page.wrap(bb, c, Look.serif(14, false, true), ix, r2, iw - aw - S(14), 1, S(26)) end
    local function answer(got)
        Dict.wordsData.answer(it, got)
        if got then self.got = (self.got or 0) + 1 else self.forgot = (self.forgot or 0) + 1 end
        self.i = i + 1
        self:repaint()
    end
    local function key(k, g, fn, on)
        local kx = ix + iw - (4 - k) * kw - (3 - k) * gap
        local r = Look.button(bb, kx, r1 + math.floor((r1h - kh) / 2), kw, kh, nil, { on = on, paint = function(bb2, bx, by, bw, bh, ink)
            local t = require("ui/widget/textwidget"):new{ text = g, face = UI.symbolFace(UI.ptForPx(S(17))), fgcolor = ink }
            local sz = t:getSize()
            t:paintTo(bb2, bx + math.floor((bw - sz.w) / 2), by + math.floor((bh - sz.h) / 2))
            t:free()
        end })
        self:hit(r, fn)
    end
    -- another word: a different one due, or (none) any of yours
    key(1, UI.GLYPH.shuffle, function()
        local pool = {}
        for k = i + 1, #self.due do pool[#pool + 1] = k end
        if #pool > 0 then
            local k = pool[math.random(#pool)]
            self.due[i], self.due[k] = self.due[k], self.due[i]
        else
            local all = Dict.wordsData.all()
            if #all > 1 then
                local pick
                repeat pick = all[math.random(#all)] until pick.word ~= it.word
                self.due[i] = pick
            end
        end
        self:repaint()
    end)
    key(2, UI.GLYPH.times, function() answer(false) end)
    key(3, UI.GLYPH.check, function() answer(true) end, true)
end

-- ---------------------------------------------------------------------------
-- The panel
-- ---------------------------------------------------------------------------

local Summary = InputContainer:extend{
    name = "bookshelfos_summary",
    covers_header = true,
}

function Summary:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.pad = UI.sidePad()
    self.shadow = S(3)
    local w = W - 2 * self.pad
    local rows = VerticalGroup:new{ align = "left" }
    table.insert(rows, VerticalSpan:new{ width = self.pad })
    local status = UI.buildStatusRow(w)
    if status then
        table.insert(rows, status)
        table.insert(rows, VerticalSpan:new{ width = S(14) })
    end

    local panel = self
    if Store.get("summary_stats") ~= false then
        local f = figures()
        if f then
            table.insert(rows, Band:new{ width = w, height = S(80) + Look.SHADOW_SMALL + S(2), items = {
                { value = duration(f.today), label = _("Today") },
                { value = duration(f.week), label = _("Last 7 days") },
                { value = T(f.streak == 1 and _("%1 day") or _("%1 days"), f.streak), label = _("Streak") },
                { value = tostring(f.books_year), label = _("Books this year") },
            }, on_tap = function() panel:closeThen(function() require("bos_insights_app").open() end) end })
        else
            table.insert(rows, UI.InfoRow:new{ width = w,
                text = _("Reading statistics are off: turn them on in Tools → Reading statistics.") })
        end
        table.insert(rows, VerticalSpan:new{ width = S(14) })
    end

    local n = math.min(6, Store.get("summary_books") or 4)
    local books = recentFiles(n)
    if #books > 0 then
        withDB(function(conn)
            for _i, b in ipairs(books) do
                local ok, sec = pcall(bookSeconds, conn, b.file)
                b.seconds = ok and sec or nil
            end
        end)
        local DocSettings = require("docsettings")
        for _i, b in ipairs(books) do
            b.cover = coverBB(b.file)
            pcall(function()
                local ds = DocSettings:open(b.file)
                b.pct = ds:readSetting("percent_finished")
                local props = ds:readSetting("doc_props")
                if props and props.title and props.title ~= "" then b.title = props.title end
            end)
        end
        table.insert(rows, Covers:new{ width = w, height = Covers.H + Look.SHADOW_SMALL + S(2), books = books,
            on_open = function(file) panel:closeThen(function() panel.openBook(file) end) end })
        table.insert(rows, VerticalSpan:new{ width = S(14) })
    end
    -- the words due (KOReader's vocabulary builder)
    if Store.get("summary_words") ~= false then
        local due = {}
        local now = os.time()
        for _i, it in ipairs(require("bos_dict").wordsData.all()) do if it.due <= now then due[#due + 1] = it end end
        table.sort(due, function(a, b2) return a.due < b2.due end)
        if #due > 0 then
            table.insert(rows, Words:new{ width = w, height = Words.CARD + Look.SHADOW_SMALL + S(2), due = due, panel = self })
            table.insert(rows, VerticalSpan:new{ width = S(14) })
        end
    end
    self.rows = rows
    self[1] = rows
    self.panel_h = rows:getSize().h
    self.panel = Geom:new{ x = 0, y = 0, w = W, h = self.panel_h }
    local range = function() return self.dimen end
    self.ges_events = {
        SumTap = { GestureRange:new{ ges = "tap", range = range } },
        SumSwipe = { GestureRange:new{ ges = "swipe", range = range } },
        SumHold = { GestureRange:new{ ges = "hold", range = range } },
    }
    if Device:hasKeys() then self.key_events = { Close = { { Device.input.group.Back } } } end
end

function Summary.openBook(file)
    require("bos_shelf").open(file)
end

function Summary:region()
    return Geom:new{ x = 0, y = 0, w = self.dimen.w, h = self.panel_h + UI.line() + self.shadow }
end

function Summary:paintTo(bb, x, y)
    local W = self.dimen.w
    bb:paintRect(0, 0, W, self.panel_h, WHITE)
    self.rows:paintTo(bb, self.pad, 0)
    bb:paintRect(0, self.panel_h, W, UI.line(), BLACK)
    bb:paintRect(0, self.panel_h + UI.line(), W, self.shadow, UI.shadowGray())
end

function Summary:onShow()
    UIManager:setDirty(self, function() return "ui", self:region() end)
    return true
end

function Summary:onCloseWidget()
    local r = self:region()
    UIManager:setDirty(nil, function() return "ui", r end)
    if Summary.live == self then Summary.live = nil end
end

function Summary:closeThen(fn)
    UIManager:close(self)
    UIManager:nextTick(function()
        pcall(function() UIManager:forceRePaint() end)
        local ok, err = pcall(fn)
        if not ok then logger.warn("ShelfTechUI: summary action failed:", err) end
    end)
end

function Summary:onSumTap(_, ges)
    if not inside(ges.pos, self.panel) then UIManager:close(self) end
    return true
end

function Summary:onSumSwipe(_, ges)
    if ges.direction == "north" or not inside(ges.pos, self.panel) then UIManager:close(self) end
    return true
end

function Summary:onSumHold() return true end
function Summary:onClose() UIManager:close(self) return true end

--- Seconds read on each of the last n days, oldest first: { { t, secs } }.
local function days(n)
    return withDB(function(conn)
        local out = {}
        local today = dayStart(os.time())
        local stmt = conn:prepare("SELECT sum(min(duration, ?)) FROM page_stat_data WHERE start_time >= ? AND start_time < ?")
        for i = n - 1, 0, -1 do
            local t0 = today - i * 86400
            local row = stmt:reset():bind(maxSec(), t0, t0 + 86400):step()
            table.insert(out, { t = t0, secs = tonumber(row and row[1]) or 0 })
        end
        stmt:close()
        return out
    end)
end

local M = { Panel = Summary, figures = figures, days = days, duration = duration }

function M.show()
    if Summary.live then
        UIManager:close(Summary.live)
        return
    end
    local panel = Summary:new{}
    Summary.live = panel
    UIManager:show(panel)
    return panel
end

return M
