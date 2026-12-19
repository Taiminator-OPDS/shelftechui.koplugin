--[[
The status bar on Bookshelf home: Kobo-style chips across the top,
right-aligned, just above Bookshelf's own status line.

Which chips, their order and their long-press come from Settings →
ShelfTechUI → Home status bar (bos_controls). By default:

    ☼  Light      a menu under the chip: brightness, warmth, night mode
    ⌔  Wi-Fi      a menu: on/off, status, choose a network   (filled while on)
    ⚙  Settings   the Settings app

A chip stays filled while its menu is open.

In a book (StatusBar.Reader), the lines at the top and foot of the page, as
on a Kindle, in place of KOReader's own status bar (its footer):

    Author (Book)          12:53          Chapter   (author and book in turn)
    12 mins left in chapter                   43%

(A book with no chapters of its own, its contents one line or none: the
author alone, no chapter.) The names shrink a little to fit their half of
the line, then are cut short. A tap on the foot (its own touch zone, before
page turns) changes what its left side says: time left in the chapter,
pages left in it, time left in the book, pages left in it, the page,
nothing; a hold has the choices. The lines
sit in the page's top and bottom margins. Only in books that flow (EPUB and
the like): a PDF or comic page is left clear. Off (Settings → Reading →
Kindle status bars), or while the Bookends plugin is there: KOReader's own.
--]]

local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

local Controls = require("bos_controls")
local Store = require("bos_settings_store")
local UI = require("bos_ui")
local S, BLACK, WHITE = UI.S, UI.BLACK, UI.WHITE

local function inside(pos, r)
    return pos and r and pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h
end

local function glyphOf(c)
    local g = c.glyph
    if type(g) == "function" then return g() end
    return g
end

local StatusBar = InputContainer:extend{
    width = nil,
}

-- A field (the "Search field" control) is at least this wide, and grows to
-- take the room its row has left.
local FIELD_MIN = 150

function StatusBar:init()
    self.labels = Store.get("home_chip_labels") == true
    self.chip_h = S(40)
    self.height = self.chip_h
    self.gap = S(8)
    self.pad = S(12)
    self.glyph_pt = UI.ptForPx(self.chip_h * 0.48)
    -- retro: monospaced capitals, square chips with a hard shadow
    self.shadow = S(3)
    self.f_text, self.text_bold = require("bos_look").mono(15), true
    self.f_label, self.label_bold = require("bos_look").mono(12), true
    self.chips = self.chips or Controls.shown("home")
    self:layout()
    self.dimen = Geom:new{ w = self.width, h = self.height }
    local range = function() return self.dimen end
    self.ges_events = {
        TapChip = { GestureRange:new{ ges = "tap", range = range } },
        HoldChip = { GestureRange:new{ ges = "hold", range = range } },
    }
end

function StatusBar:getSize() return Geom:new{ w = self.width, h = self.height } end

--- What the chip says: its live text (battery %, time), else its name when
--- names are on, else nothing (icon only).
function StatusBar:chipText(c)
    local t = c.home.text and c.home.text()
    if t then return t, self.f_text, self.text_bold end
    if self.labels or not glyphOf(c) then return UI.caps(c.name), self.f_label, self.label_bold end
end

function StatusBar:chipWidth(c)
    if c.field then return S(FIELD_MIN) end
    local glyph_w = glyphOf(c) and math.floor(self.chip_h * 0.5) or 0
    local text, f, b = self:chipText(c)
    if not text then return math.max(self.chip_h + S(6), glyph_w + 2 * self.pad) end
    local tw = UI.textWidth(text, f, b)
    return self.pad + glyph_w + (glyph_w > 0 and S(6) or 0) + tw + self.pad
end

function StatusBar:paintChip(bb, c, x, y, w)
    local h = self.chip_h
    local active = false
    if c.active and not c.no_fill_home then
        local ok, v = pcall(c.active)
        active = ok and v and true or false
    end
    local sel = active or self.pressed == c
    local ink = sel and WHITE or BLACK
    -- pressed or on: pushed down onto its shadow
    local sh = self.shadow
    if sel then
        x, y = x + sh, y + sh
    else
        require("bos_look").shadow(bb, x, y, w, h, sh, nil, true)
    end
    -- (home's chips stay rounded in every theme)
    require("bos_look").box(bb, x, y, w, h, { border = UI.line(), fill = sel and BLACK or WHITE, round = true })
    local glyph = glyphOf(c)
    local glyph_w = glyph and math.floor(h * 0.5) or 0
    local text, f, b = self:chipText(c)
    local tw = text and UI.textWidth(text, f, b) or 0
    local content_w = glyph_w + ((glyph and text) and S(6) or 0) + tw
    local cx = x + math.floor((w - content_w) / 2)
    if glyph then
        local t = TextWidget:new{ text = glyph, face = UI.symbolFace(self.glyph_pt), fgcolor = ink }
        local sz = t:getSize()
        t:paintTo(bb, cx + math.floor((glyph_w - sz.w) / 2), y + math.floor((h - sz.h) / 2))
        t:free()
    end
    if text then
        UI.drawText(bb, text, f, cx + glyph_w + (glyph and S(6) or 0), y, h, ink, tw + S(2), b)
    end
    c._rect = Geom:new{ x = sel and x - sh or x, y = sel and y - sh or y, w = w + sh, h = h + sh }
end

--- Rows of chips, each right-aligned (as Kobo's top bar). Too many for one
--- row: names go first, then the chips wrap onto another row.
function StatusBar:layout()
    local function measure()
        local widths, total = {}, 0
        for i, c in ipairs(self.chips) do
            widths[i] = c.spacer and 0 or self:chipWidth(c)
            total = total + widths[i] + ((i > 1 and not c.spacer) and self.gap or 0)
        end
        return widths, total
    end
    local widths, total = measure()
    if total > self.width and self.labels then
        self.labels = false
        widths, total = measure()
    end
    local rows, row, used = {}, {}, 0
    for i, c in ipairs(self.chips) do
        local need = widths[i] + ((#row > 0 and not c.spacer) and self.gap or 0)
        if #row > 0 and used + need + self.shadow > self.width then
            table.insert(rows, { items = row, w = used + self.shadow })
            row, used = {}, 0
            need = widths[i]
        end
        table.insert(row, { c = c, w = widths[i] })
        used = used + need
    end
    if #row > 0 then table.insert(rows, { items = row, w = used + self.shadow }) end
    self.rows = rows
    self.row_gap = S(8)
    self.height = math.max(1, #rows) * self.chip_h + math.max(0, #rows - 1) * self.row_gap + self.shadow
end

--- A field among the chips (the search field): a box as wide as it's given,
--- a magnifier and what it searches. Pressed: filled, like a chip.
function StatusBar:paintField(bb, c, x, y, w)
    local Look = require("bos_look")
    local h = self.chip_h
    local sel = self.pressed == c
    local sh = self.shadow
    if sel then x, y = x + sh, y + sh else Look.shadow(bb, x, y, w, h, sh, nil, true) end
    Look.box(bb, x, y, w, h, { border = UI.line(), fill = sel and BLACK or WHITE, round = true })
    local ink = sel and WHITE or BLACK
    local t = TextWidget:new{ text = UI.GLYPH.search, face = UI.symbolFace(UI.ptForPx(math.floor(h * 0.38))), fgcolor = ink }
    local sz = t:getSize()
    t:paintTo(bb, x + S(12), y + math.floor((h - sz.h) / 2))
    t:free()
    local lx = x + S(12) + sz.w + S(10)
    local _ = require("gettext")
    local hint = w > S(300) and _("Search your books and the store") or w > S(190) and _("Books and the store") or _("Search")
    local face = Look.text(13) or UI.face(13)
    local t2 = TextWidget:new{ text = hint, face = face, fgcolor = sel and WHITE or Look.GRAY, max_width = math.max(1, w - (lx - x) - S(8)) }
    local s2 = t2:getSize()
    t2:paintTo(bb, lx, y + math.floor((h - s2.h) / 2))
    t2:free()
    c._rect = Geom:new{ x = sel and x - sh or x, y = sel and y - sh or y, w = w + sh, h = h + sh }
end

--- What the chips show right now (text, glyph, on or off), as one string:
--- when it changes, the bar is laid out and painted again.
function StatusBar:signature()
    local t = {}
    for i, c in ipairs(self.chips) do
        if c.spacer or c.field then
            t[i] = ""
        else
            local on = false
            if c.active and not c.no_fill_home then
                local ok, v = pcall(c.active)
                on = ok and v and true or false
            end
            t[i] = tostring(glyphOf(c)) .. "|" .. tostring((self:chipText(c))) .. "|" .. (on and "1" or "0")
        end
    end
    return table.concat(t, "\n")
end

--- What's behind the bar (keep_bg): copied off the screen as the shelf
--- paints, before the chips are drawn, so a change of the time or the
--- battery repaints the bar alone (quickRepaint).
function StatusBar:keepBg(bb, x, y)
    if self._quick or not self.keep_bg then return end
    local Screen = require("device").screen
    if bb ~= Screen.bb then
        -- a clipped paint of the shelf: what's behind may have changed here
        self:dropBg()
        return
    end
    local w, h = self.width, self.height
    if not (w and h and w > 0 and h > 0) then return end
    local Blitbuffer = require("ffi/blitbuffer")
    if not (self._bg and self._bg:getWidth() == w and self._bg:getHeight() == h and self._bg:getType() == bb:getType()) then
        self:dropBg()
        self._bg = Blitbuffer.new(w, h, bb:getType())
    end
    self._bg:blitFrom(bb, 0, 0, x, y, w, h)
    self._bg_at = { x = x, y = y }
end

function StatusBar:dropBg()
    if self._bg then pcall(function() self._bg:free() end) end
    self._bg, self._bg_at = nil, nil
end

--- The bar alone, drawn again where it is, on what was behind it; true if done.
function StatusBar:quickRepaint()
    local d, at = self.dimen, self._bg_at
    if not (self._bg and d and at and d.x == at.x and d.y == at.y) then return false end
    local Screen = require("device").screen
    local ok = pcall(function()
        Screen.bb:blitFrom(self._bg, d.x, d.y, 0, 0, self._bg:getWidth(), self._bg:getHeight())
        self._quick = true
        self:paintTo(Screen.bb, d.x, d.y)
    end)
    self._quick = nil
    if not ok then self:dropBg() return false end
    UIManager:setDirty(nil, "ui", Geom:new{ x = d.x, y = d.y, w = self._bg:getWidth(), h = self._bg:getHeight() })
    return true
end

function StatusBar:paintTo(bb, x, y)
    -- a chip's text changed width (9:59 → 10:00, 100% → 99%): lay out again
    local sig = self:signature()
    if sig ~= self._sig then
        if self._sig then
            local h = self.height
            self:layout()
            self.height = h
        end
        self._sig = sig
    end
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    if self.keep_bg and not self._quick then self:keepBg(bb, x, y) end
    for r, row in ipairs(self.rows) do
        -- spacers share the free room; without one the row sits on the right
        -- and a field takes the free room first: all of it (shared between
        -- fields, if there are several), so it's as wide as its row allows
        -- wherever it stands among the chips
        local spacers, fields = 0, 0
        for _i, it in ipairs(row.items) do
            if it.c.spacer then spacers = spacers + 1 elseif it.c.field then fields = fields + 1 end
        end
        local free = math.max(0, self.width - row.w)
        local grow = fields > 0 and math.floor(free / fields) or 0
        if fields > 0 then free = 0 end
        local cx = x + ((spacers == 0 and fields == 0) and free or 0)
        local cy = y + (r - 1) * (self.chip_h + self.row_gap)
        local first = true
        for _i, it in ipairs(row.items) do
            if it.c.spacer then
                -- a spacer: pinstripes across its room
                local room = math.floor(free / spacers)
                local Retro = require("bos_retro")
                Retro.stripes(bb, cx + S(10), cy + math.floor((self.chip_h - S(14)) / 2), room - S(20), S(14))
                cx = cx + room
            else
                if not first then cx = cx + self.gap end
                if it.c.field then
                    self:paintField(bb, it.c, cx, cy, it.w + grow)
                    cx = cx + it.w + grow
                else
                    self:paintChip(bb, it.c, cx, cy, it.w)
                    cx = cx + it.w
                end
                first = false
            end
        end
    end
end

--- Only while the shelf is on top (a toast may be): a repaint must never draw
--- the bar over a window opened above it (Settings, a plugin's dialog…).
function StatusBar:onTop()
    local stack = UIManager._window_stack or {}
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if type(w) == "table" then
            if w._launchReader then return true end
            local is_toast = w.toast or (package.loaded["ui/widget/notification"]
                and getmetatable(w) == package.loaded["ui/widget/notification"])
            if not is_toast then return false end
        end
    end
    return false
end

function StatusBar:repaint(kind)
    if not (self.dimen and self.dimen.x) then return end
    if not self:onTop() then return end
    UIManager:widgetRepaint(self, self.dimen.x, self.dimen.y)
    UIManager:setDirty(nil, kind or "ui", self.dimen)
end

function StatusBar:chipAt(pos)
    for _i, c in ipairs(self.chips) do
        if not c.spacer and c._rect and inside(pos, c._rect) then return c end
    end
end

--- Flash a chip, as a button press.
function StatusBar:flash(c)
    self.pressed = c
    self:repaint("fast")
    UIManager:forceRePaint()
    self.pressed = nil
end

function StatusBar:onTapChip(_, ges)
    local c = self:chipAt(ges.pos)
    if not c then return false end
    if c.home.menu then
        self.pressed = c
        self:repaint("fast")
        local bar = self
        UI.openChipMenu(c.home.menu, c._rect, { on_close = function()
            bar.pressed = nil
            -- (KOReader says a window is closing while it's still on top:
            -- the bar is drawn again once it's gone, with what the device
            -- says now, not the pressed look or what it showed before)
            UIManager:nextTick(function()
                if c.id == "wifi" then pcall(function() require("bos_status").invalidate() end) end
                bar:repaint()
                pcall(function() require("bos_home").poke() end)
                -- closed while Wi-Fi is still turning on or joining: the chip
                -- follows it until it settles
                if c.id == "wifi" then
                    pcall(function()
                        local Status = require("bos_status")
                        if Status.wifiBusy() then Status.watchWifi(function() bar:repaint() end) end
                    end)
                end
            end)
        end })
        return true
    end
    self:flash(c)
    UIManager:nextTick(function()
        Controls.tap("home", c, { anchor = c._rect })
        self:afterAction(c)
    end)
    return true
end

--- After a chip's action: the chip lifts again (one repaint; a chip that
--- shows a state, as Wi-Fi does, looks once more when the state has settled).
function StatusBar:afterAction(c)
    self:repaint()
    if c.slow and c.active then UIManager:scheduleIn(2, function() self:repaint() end) end
end

function StatusBar:onHoldChip(_, ges)
    local c = self:chipAt(ges.pos)
    if not c then return false end
    self:flash(c)
    UIManager:nextTick(function()
        Controls.hold("home", c, { anchor = c._rect })
        self:afterAction(c)
    end)
    return true
end

-- ---------------------------------------------------------------- in a book

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local Reader = {}
Reader.__index = Reader
StatusBar.Reader = Reader

local READOUTS = { "chapter", "chapter_pages", "book", "book_pages", "page", "none" }
local INK = Blitbuffer.Color8(0x40)
local function face(size) return Font:getFace("cfont", size or 13) end

--- The height of a line's band: the text, with room above and below.
local function band()
    local tw = TextWidget:new{ text = "Ag", face = face() }
    local h = tw:getSize().h
    tw:free()
    return h + 2 * S(8), h
end

function Reader.enabled(ui)
    return Store.get("reader_status") ~= false and not (ui and ui.bookends)
end

--- KOReader's footer hidden while ours shows, and back when ours is off.
function Reader:sync()
    self:margins()
    local footer = self.ui.view.footer
    if not footer or not footer.mode_list then return end
    if Reader.enabled(self.ui) then
        if footer.mode ~= footer.mode_list.off then
            footer:applyFooterMode(footer.mode_list.off)
            footer:onUpdateFooter(true)
        end
    elseif footer.mode == footer.mode_list.off then
        local was = G_reader_settings:readSetting("reader_footer_mode")
        if was and was ~= footer.mode_list.off then
            footer:applyFooterMode(was)
            footer:onUpdateFooter(true)
        end
    end
end

--- The page's margins made at least a band deep at the top and foot, so the
--- lines never sit on the text (the margins you set are kept when deeper).
function Reader:margins()
    local ui, doc = self.ui, self.ui.document
    if not doc._stui_margins then
        local orig = doc.setPageMargins
        doc._stui_margins = true
        doc.setPageMargins = function(d, l, t, r, b)
            if Reader.enabled(ui) then
                local need = band()
                if Store.get("reader_status_head") ~= false or Store.get("reader_status_clock") ~= false then t = math.max(t, need) end
                b = math.max(b, need)
            end
            return orig(d, l, t, r, b)
        end
    end
    if ui.typeset and ui.typeset.unscaled_margins then
        pcall(function() ui.typeset:onSetPageMargins(ui.typeset.unscaled_margins) end)
    end
end

local function minutes(sec)
    local m = math.max(1, math.ceil(sec / 60))
    if m < 60 then return T(m == 1 and _("%1 min") or _("%1 mins"), m) end
    local h, r = math.floor(m / 60), m % 60
    local hs = T(h == 1 and _("%1 hr") or _("%1 hrs"), h)
    return r == 0 and hs or hs .. " " .. T(r == 1 and _("%1 min") or _("%1 mins"), r)
end

function Reader:readout(page, total)
    local which = Store.get("reader_status_readout") or "chapter"
    if which == "none" then return nil end
    if which == "page" then return T(_("Page %1 of %2"), page, total) end
    local doc, st = self.ui.document, self.ui.statistics
    local function pages(n) return T(n == 1 and _("%1 page left") or _("%1 pages left"), n) end
    if which == "book_pages" then return T(_("%1 in book"), pages(doc:getTotalPagesLeft(page))) end
    if which == "chapter_pages" then
        local left = self.ui.toc and self.ui.toc:getChapterPagesLeft(page, true) or doc:getTotalPagesLeft(page)
        return T(_("%1 in chapter"), pages((left or 0) + 1))
    end
    local avg = st and st.settings and st.settings.is_enabled and st.avg_time
    if not avg or avg ~= avg or avg <= 0 then return _("Learning reading speed") end
    if which == "book" then
        return T(_("%1 left in book"), minutes(avg * doc:getTotalPagesLeft(page)))
    end
    local left = self.ui.toc and self.ui.toc:getChapterPagesLeft(page, true) or doc:getTotalPagesLeft(page)
    return T(_("%1 left in chapter"), minutes(avg * (left + 1)))
end

--- The book and its author, and the chapter.
function Reader:head(page)
    local props = self.ui.doc_props or {}
    local title = props.display_title or props.title or ""
    local author = (props.authors or ""):gsub("\n.*", "")
    -- (the author on odd pages, the book on even ones, as a printed book does)
    -- (no chapters of its own, its contents one line or none: the author alone)
    local toc = self.ui.toc
    local n = toc and toc.toc and #toc.toc or 0
    if toc and toc.fillToc and n == 0 then pcall(toc.fillToc, toc) n = toc.toc and #toc.toc or 0 end
    if n <= 1 then return author ~= "" and author or title, "" end
    local book = (page % 2 == 1 and author ~= "") and author or (title ~= "" and title or author)
    return book, toc:getTocTitleByPage(page) or ""
end

function Reader:paintTo(bb, x, y)
    local ui = self.ui
    if not Reader.enabled(ui) or not ui.document then return end
    local doc = ui.document
    local page, total = doc:getCurrentPage(), doc:getPageCount()
    if not page or not total or total < 1 then return end
    local W, H = Screen:getWidth(), Screen:getHeight()
    local c = doc.configurable or {}
    local hm = c.h_page_margins or { 15, 15 }
    local ml = math.max(S(16), Screen:scaleBySize(hm[1] or 15))
    local mr = math.max(S(16), Screen:scaleBySize(hm[2] or 15))
    local need, lh = band()
    local off = math.floor((need - lh) / 2)
    -- (a name too long for its room: a size or three smaller, then cut short)
    local function put(text, side, top, maxw, fit)
        if not text or text == "" then return 0 end
        local tw
        for size = 13, fit and 10 or 13, -1 do
            if tw then tw:free() end
            tw = TextWidget:new{ text = text, face = face(size), fgcolor = INK }
            if tw:getSize().w <= maxw then break end
        end
        if tw:getSize().w > maxw then
            local size = fit and 10 or 13
            tw:free()
            tw = TextWidget:new{ text = text, face = face(size), fgcolor = INK, max_width = maxw, truncate_with_ellipsis = true }
        end
        local sz = tw:getSize()
        -- (smaller text: on the same line as the rest)
        local yo = off + math.floor((lh - sz.h) / 2)
        local ty = top and y + yo or y + H - need + yo
        local tx = side == "left" and x + ml or side == "right" and x + W - mr - sz.w or x + math.floor((W - sz.w) / 2)
        tw:paintTo(bb, tx, ty)
        tw:free()
        return sz.w
    end
    local room = W - ml - mr
    -- the top: the author or the book, the time, the chapter
    local clock = Store.get("reader_status_clock") ~= false
        and require("datetime").secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock")) or nil
    local cw = clock and put(clock, "centre", true, room) or 0
    if Store.get("reader_status_head") ~= false then
        local book, chapter = self:head(page)
        local side = math.floor((room - cw) / 2) - S(20)
        -- (no chapter, no clock: the name may have the whole line)
        put(book, "left", true, chapter == "" and (clock and side or room) or side, true)
        put(chapter, "right", true, side, true)
    end
    -- the foot: how far, and how much is left
    local pct = math.floor(100 * page / total)
    local pw = put(pct .. "%", "right", false, room)
    put(self:readout(page, total), "left", false, room - pw - S(24))
end

function Reader:refresh()
    UIManager:setDirty(self.ui, "ui")
end

function Reader:cycle()
    local cur = Store.get("reader_status_readout") or "chapter"
    local nxt = READOUTS[1]
    for i, k in ipairs(READOUTS) do if k == cur then nxt = READOUTS[i % #READOUTS + 1] end end
    Store.set("reader_status_readout", nxt ~= "chapter" and nxt or nil)
    self:refresh()
end

function Reader:menu(ges)
    local cur = Store.get("reader_status_readout") or "chapter"
    local names = { chapter = _("Time left in chapter"), chapter_pages = _("Pages left in chapter"),
        book = _("Time left in book"), book_pages = _("Pages left in book"), page = _("Page"), none = _("Nothing") }
    local items = {}
    for _i, k in ipairs(READOUTS) do
        items[#items + 1] = { text = (k == cur and "\u{2713}  " or "     ") .. names[k], callback = function()
            Store.set("reader_status_readout", k ~= "chapter" and k or nil)
            self:refresh()
        end }
    end
    local function flag(key, label)
        local on = Store.get(key) ~= false
        items[#items + 1] = { text = (on and "\u{2713}  " or "     ") .. label, callback = function()
            Store.set(key, not on and nil or false)
            self:margins()
            self:refresh()
        end }
    end
    flag("reader_status_clock", _("Clock at the top"))
    flag("reader_status_head", _("Book and chapter at the top"))
    local p = ges and ges.pos
    UI.openList(items, p and require("ui/geometry"):new{ x = p.x, y = p.y, w = 1, h = 1 } or nil)
end

-- the clock changes once a minute
function Reader:tick()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    if not (ReaderUI and ReaderUI.instance == self.ui and self.ui.document) then self.ticking = false return end
    if Reader.enabled(self.ui) and Store.get("reader_status_clock") ~= false
        and UIManager:getTopmostVisibleWidget() == self.ui then
        self:refresh()
    end
    UIManager:scheduleIn(61 - os.time() % 60, function() self:tick() end)
end

--- A reader's status lines (once per book; nothing in a PDF or comic).
function Reader.install(ui)
    if not (ui and ui.document and ui.view and ui.rolling) or ui.view.view_modules.stui_status then return end
    local r = setmetatable({ ui = ui }, Reader)
    ui.view:registerViewModule("stui_status", r)
    -- (the foot's own touch zone, the band the line sits in: a tap there
    -- changes what it says, before a page turn or KOReader's footer gets it)
    if ui.registerTouchZones then
        local function zone()
            local h = math.max(band(), math.floor(Screen:getHeight() / 16)) / Screen:getHeight()
            return { ratio_x = 0, ratio_y = 1 - h, ratio_w = 1, ratio_h = h }
        end
        ui:registerTouchZones({
            { id = "stui_status_tap", ges = "tap", screen_zone = zone(),
              handler = function(ges)
                  local mine = ui.view.view_modules.stui_status
                  if mine and Reader.enabled(ui) and not ui.view.flipping_visible then mine:cycle() return true end
              end,
              overrides = { "readerfooter_tap", "readerconfigmenu_ext_tap", "readerconfigmenu_tap", "tap_forward",
                  "tap_backward", "tap_top_left_corner", "tap_top_right_corner", "tap_left_bottom_corner",
                  "tap_right_bottom_corner" } },
            { id = "stui_status_hold", ges = "hold", screen_zone = zone(),
              handler = function(ges)
                  local mine = ui.view.view_modules.stui_status
                  if mine and Reader.enabled(ui) then mine:menu(ges) return true end
              end,
              overrides = { "readerfooter_hold", "readerhighlight_hold" } },
        })
    end
    r:sync()
    r.ticking = true
    UIManager:scheduleIn(61 - os.time() % 60, function() r:tick() end)
end

return StatusBar
