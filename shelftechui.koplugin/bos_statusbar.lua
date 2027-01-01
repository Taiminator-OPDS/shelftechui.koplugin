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
on a Kindle, in place of KOReader's own status bars:

    Author (Book)          12:53          Chapter · 45 / 320 · ▭ 80%
    12 mins left in chapter                   43%

The top line IS KOReader's alt status bar, drawn here: it shows when the
Alt Status Bar is on (the book's "status_line", 0 = on), with the items its
menu has ticked (cre_header_*: title and author on the left, in turn when
both are on; the clock in the middle; page number and count, percentage
and battery after the chapter), and its auto refresh moves the clock.
Crengine's own header is never drawn while this one is. The chapter's name
is ShelfTechUI's own item ("reader_status_chapter"), KOReader having none.
(A book with no chapters of its own: no chapter.) The names shrink a little
to fit their half of the line, then are cut short.

A tap on the foot (its own touch zone, before page turns) changes what its
left side says: time left in the chapter, pages left in it, time left in
the book, pages left in it, the page, nothing; a hold has those choices on
a ribbon card. A hold on the top line has its own card: what it shows, and
Hide (KOReader's Alt Status Bar toggle, in the bottom menu, brings it back).
The lines sit in the page's top and bottom margins. Only in books that flow (EPUB and the
like): a PDF or comic page is left clear. Off (Settings → Reading → Kindle
status bars), or while the Bookends plugin is there: KOReader's own.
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

--- The top line on: KOReader's Alt Status Bar, for this book.
function Reader:topOn()
    local c = self.ui.document and self.ui.document.configurable
    return c and c.status_line == 0
end

--- One of KOReader's alt status bar items (cre_header_*) ticked.
local function cre(key, default)
    return G_reader_settings:readSetting("cre_header_" .. key, default) == 1
end

--- KOReader's footer hidden while ours shows, and back when ours is off;
--- crengine's own header the same.
function Reader:sync()
    self:margins()
    local doc = self.ui.document
    if doc.setStatusLineProp and doc.configurable then doc:setStatusLineProp(doc.configurable.status_line) end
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
                if self:topOn() then t = math.max(t, need) end
                b = math.max(b, need)
            end
            return orig(d, l, t, r, b)
        end
        -- (crengine's header kept off while ours draws the top line; its
        -- on/off switched: the margins follow)
        local orig_line = doc.setStatusLineProp
        if orig_line then
            doc.setStatusLineProp = function(d, prop)
                orig_line(d, Reader.enabled(ui) and 1 or prop)
                if not self._in_margins then
                    self._in_margins = true
                    UIManager:nextTick(function() self._in_margins = nil self:margins() self:refresh() end)
                end
            end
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

--- The left of the top line (the book, its author: as KOReader's alt
--- status bar has them ticked) and the chapter (ShelfTechUI's own item).
function Reader:head(page)
    local props = self.ui.doc_props or {}
    local title = cre("title", 1) and (props.display_title or props.title or "") or ""
    local author = cre("author", 1) and (props.authors or ""):gsub("\n.*", "") or ""
    -- (both: the author on odd pages, the book on even ones, as a printed
    -- book does)
    local book = (page % 2 == 1 and author ~= "") and author or (title ~= "" and title or author)
    if Store.get("reader_status_chapter") == false then return book, "" end
    local toc = self.ui.toc
    local n = toc and toc.toc and #toc.toc or 0
    if toc and toc.fillToc and n == 0 then pcall(toc.fillToc, toc) n = toc.toc and #toc.toc or 0 end
    if n <= 1 then return book, "" end
    return book, toc:getTocTitleByPage(page) or ""
end

--- The right of the top line after the chapter: page, count, percentage,
--- battery, as KOReader's alt status bar has them ticked.
function Reader:extras(page, total)
    local t = {}
    if cre("page_number", 1) and cre("page_count", 1) then t[#t + 1] = page .. " / " .. total
    elseif cre("page_number", 1) then t[#t + 1] = tostring(page)
    elseif cre("page_count", 1) then t[#t + 1] = tostring(total) end
    if cre("reading_percent", 0) then t[#t + 1] = math.floor(100 * page / total) .. "%" end
    local batt
    if cre("battery", 1) then
        local pd = Device.getPowerDevice and Device:getPowerDevice()
        local ok, lvl = pcall(function() return pd and pd:getCapacity() end)
        if ok and lvl then batt = lvl end
    end
    return table.concat(t, " \u{00B7} "), batt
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
    -- the top (KOReader's alt status bar, on): the author or the book, the
    -- time, the chapter and the rest
    if self:topOn() then
        local clock = cre("clock", 1)
            and require("datetime").secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock")) or nil
        local cw = clock and put(clock, "centre", true, room) or 0
        local book, chapter = self:head(page)
        local more, batt = self:extras(page, total)
        local side = math.floor((room - cw) / 2) - S(20)
        -- the battery: a small cell at the far right, its charge filled,
        -- the percentage beside it when KOReader's says so
        local bw = 0
        if batt then
            local pct = cre("battery_percent", 0) and (batt .. "%") or nil
            local pw = pct and put(pct, "right", true, side) or 0
            local cellw, cellh = S(26), S(13)
            local bx = x + W - mr - pw - (pw > 0 and S(6) or 0) - cellw
            local by = y + off + math.floor((lh - cellh) / 2)
            bb:paintBorder(bx, by, cellw - S(3), cellh, math.max(1, S(1.5)), INK)
            bb:paintRect(bx + cellw - S(3), by + math.floor(cellh / 3), S(3), math.ceil(cellh / 3), INK)
            local fillw = math.floor((cellw - S(3) - 2 * S(3)) * batt / 100)
            if fillw > 0 then bb:paintRect(bx + S(3), by + S(3), fillw, cellh - 2 * S(3), INK) end
            bw = pw + (pw > 0 and S(6) or 0) + cellw + S(12)
        end
        local right = chapter
        if more ~= "" then right = right ~= "" and (right .. " \u{00B7} " .. more) or more end
        -- (nothing on one side: the other may have the line)
        local lroom = (right == "" and bw == 0) and (clock and side or room) or side
        local rroom = (book == "" and not clock) and (room - bw) or (side - bw)
        if book ~= "" then put(book, "left", true, lroom, true) end
        if right ~= "" then
            local tw = TextWidget:new{ text = right, face = face(13), fgcolor = INK, max_width = rroom, truncate_with_ellipsis = true }
            local sz = tw:getSize()
            tw:paintTo(bb, x + W - mr - bw - sz.w, y + off + math.floor((lh - sz.h) / 2))
            tw:free()
        end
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

--- The hold on the foot: a ribbon card with what its left side says.
function Reader:menu(ges)
    local cur = Store.get("reader_status_readout") or "chapter"
    local names = { chapter = _("Time left in chapter"), chapter_pages = _("Pages left in chapter"),
        book = _("Time left in book"), book_pages = _("Pages left in book"), page = _("Page"), none = _("Nothing") }
    local rows = {}
    for _i, k in ipairs(READOUTS) do
        rows[#rows + 1] = { text = names[k], kind = "radio", on = k == cur, callback = function()
            Store.set("reader_status_readout", k ~= "chapter" and k or nil)
            self:refresh()
        end }
    end
    local p = ges and ges.pos
    UI.ribbonMenu{ title = _("Bottom line"), rows = rows, anchor = p and Geom:new{ x = p.x, y = p.y, w = 1, h = 1 } or nil }
end

--- KOReader's Alt Status Bar switched for this book, as its own toggle does.
function Reader:setTop(on)
    local ui = self.ui
    ui.document.configurable.status_line = on and 0 or 1
    ui:handleEvent(require("ui/event"):new("SetStatusLine", on and 0 or 1))
end

--- The hold on the top line: what it shows -- KOReader's alt status bar
--- items (through its own module, so its menu and crengine agree), and the
--- chapter -- and Hide.
function Reader:topMenu(ges)
    local L = self.ui.crelistener
    local items = {
        { _("Book title"), "title", "window.status.title" },
        { _("Author"), "author", "window.status.author" },
        { _("Clock"), "clock", "window.status.clock" },
        { _("Page number"), "page_number", "window.status.pos.page.number" },
        { _("Page count"), "page_count", "window.status.pos.page.count" },
        { _("Reading percentage"), "reading_percent", "window.status.pos.percent" },
        { _("Battery"), "battery", "window.status.battery" },
        { _("Battery percentage"), "battery_percent", "window.status.battery.percent" },
    }
    local rows = {}
    for i, it in ipairs(items) do
        rows[#rows + 1] = { text = it[1], kind = "check", on = function() return L and L[it[2]] == 1 end,
            callback = function()
                if not L then return end
                L[it[2]] = L[it[2]] == 1 and 0 or 1
                L:setAndSave("cre_header_" .. it[2], it[3], L[it[2]])
                self:refresh()
            end }
        if i == 2 then
            rows[#rows + 1] = { text = _("Chapter"), kind = "check", on = function() return Store.get("reader_status_chapter") ~= false end,
                callback = function()
                    Store.set("reader_status_chapter", Store.get("reader_status_chapter") == false and nil or false)
                    self:refresh()
                end }
        end
    end
    rows[#rows + 1] = { text = _("Hide the top line"), kind = "action", callback = function() self:setTop(false) end }
    local p = ges and ges.pos
    UI.ribbonMenu{ title = _("Top line"), rows = rows, anchor = p and Geom:new{ x = p.x, y = p.y, w = 1, h = 1 } or nil }
end

-- the clock changes once a minute
function Reader:tick()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    if not (ReaderUI and ReaderUI.instance == self.ui and self.ui.document) then self.ticking = false return end
    if Reader.enabled(self.ui) and self:topOn() and cre("clock", 1) and cre("auto_refresh", 1)
        and UIManager:getTopmostVisibleWidget() == self.ui then
        self:refresh()
    end
    UIManager:scheduleIn(61 - os.time() % 60, function() self:tick() end)
end

--- KOReader's "Status bar" menu, while ours stand in for its footer: only
--- what still does something -- the Alt status bar (our top line) -- and a
--- word on where the bottom line's choices are. Its footer settings would
--- change a bar that isn't shown.
local function trimFooterMenu()
    local RF = require("apps/reader/modules/readerfooter")
    if RF._stui_menu then return end
    RF._stui_menu = true
    local orig = RF.addToMainMenu
    RF.addToMainMenu = function(self, menu_items)
        orig(self, menu_items)
        if not (Reader.enabled(self.ui) and self.ui.rolling and menu_items.status_bar) then return end
        local keep = {}
        if self.ui.crelistener then keep[1] = menu_items.status_bar.sub_item_table[1] end
        keep[#keep + 1] = { text = _("Bottom line"), keep_menu_open = true, callback = function()
            UIManager:show(require("ui/widget/infomessage"):new{ text =
                _("ShelfTechUI's bottom line stands in for this status bar: hold it to choose what it says, and hold the top line for what that shows. Settings → Reading → Kindle status bars turns them off.") })
        end }
        menu_items.status_bar.sub_item_table = keep
    end
end

--- A reader's status lines (once per book; nothing in a PDF or comic).
function Reader.install(ui)
    trimFooterMenu()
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
        -- (the top line's band: a hold there, while it shows, has its card)
        local function topzone()
            local h = band() / Screen:getHeight()
            return { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = h }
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
            { id = "stui_topline_hold", ges = "hold", screen_zone = topzone(),
              handler = function(ges)
                  local mine = ui.view.view_modules.stui_status
                  if mine and Reader.enabled(ui) and mine:topOn() then mine:topMenu(ges) return true end
              end,
              overrides = { "readerhighlight_hold" } },
        })
    end
    -- (once: the top line as it was, before it followed KOReader's alt
    -- status bar -- shown unless both its switches were off; then the same
    -- for each book the first time it's opened)
    if Store.get("reader_topline_was") == nil then
        local was = not (Store.get("reader_status_head") == false and Store.get("reader_status_clock") == false)
        if Store.get("reader_status_head") == false then Store.set("reader_status_chapter", false) end
        Store.set("reader_topline_was", was)
        Store.set("reader_status_head", nil)
        Store.set("reader_status_clock", nil)
        G_reader_settings:saveSetting("copt_status_line", was and 0 or 1)
    end
    local ds = ui.doc_settings
    if ds and not ds:isTrue("stui_topline_set") then
        r:setTop(Store.get("reader_topline_was") and true or false)
        ds:saveSetting("stui_topline_set", true)
    end
    r:sync()
    r.ticking = true
    UIManager:scheduleIn(61 - os.time() % 60, function() r:tick() end)
end

return StatusBar
