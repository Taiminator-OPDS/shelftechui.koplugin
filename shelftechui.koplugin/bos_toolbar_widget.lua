--[[--
The reading toolbar overlay: the nav row of every screen at the top, the
book's card at the foot (as the book cards: bos_bookdetail).

  top     [⌂]  ‹ The War of the Worlds                 [🔖] [⌕]
          ─────────────────────────────────────────────
                       (the page shows through)
  card    ┌────┐  The War of the Worlds
          │    │  H. G. Wells
          │    │  XII · Weybridge and Shepperton
          └────┘  Finish Thu · 2h 10m left
          p. 65  [■■■■|■■■□|□□□□|□□□]  34%      (chapter ticks, drag to skim)
          [Contents] [Notebook] [Pages] [X-Ray]
          Glimpse · 3 of 12    Pin · 2 pinned    Stats · 5-day streak

Each of the last line's words has a figure of its own (bos_rowdata); Stats
shows a different one each time the toolbar opens. A tap on the page
(outside the panels) closes it; the crumb opens the book's details.
--]]

local Device = require("device")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local datetime = require("datetime")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("gettext")
local N_ = _.ngettext
local Stats = require("bos_stats")
local St = require("bos_toolbar_style")
local Look = require("bos_look")
local Glyphs = require("bos_glyphs")
local Cover = require("bos_cover")
local Reading = require("bos_reading")
local Screen = Device.screen

local BLACK, WHITE = St.BLACK, St.WHITE
local S = St.S

local PLUGIN_DIR = (debug.getinfo(1, "S").source:match("^@(.*/)[^/]*$") or "./")
local function iconFile(name)
    if name:sub(1, 1) == "/" then return name end
    if not name:match("%.svg$") and not name:match("%.png$") then return name end -- a KOReader icon
    return PLUGIN_DIR .. "icons/" .. name
end

local function paintIcon(bb, name, x, y, size, white, dim)
    St.paintIcon(bb, iconFile(name), x, y, size, white, dim)
end

local drawText = St.drawText
local textWidth = St.textWidth

local function inside(pos, r)
    return pos and r and pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h
end

local ReadingToolbar = InputContainer:extend{
    name = "bookshelfos_toolbar",
    ui = nil,
    plugin = nil,
}

function ReadingToolbar:init()
    self.screen_w = Screen:getWidth()
    self.screen_h = Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.screen_w, h = self.screen_h }
    self.ges_events = {}
    for _i, g in ipairs{ "tap", "touch", "pan", "hold", "hold_pan", "pan_release", "hold_release", "swipe", "double_tap" } do
        self.ges_events["Hud_" .. g] = { GestureRange:new{ ges = g, range = self.dimen }, event = "HudGesture" }
    end
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end
    self.page_count = self.ui.document:getPageCount()
    self.file = self.ui.document.file

    local W = self.screen_w
    self.shadow = Look.SHADOW
    self.key_shadow = Look.SHADOW_SMALL

    -- top: the nav row (bos_page.navBar) on paper, a rule under it
    local Page = require("bos_page")
    self.panel_top_h = Page.navHeight() + S(8)
    self.top_h = self.panel_top_h + self.shadow

    -- the card at the foot: the book, the track, four keys, a line of words
    self.f_title = Look.serif(17, true)
    self.title_line_h = S(25)
    self.cover_w = math.min(math.floor(W * 0.13), S(76))
    self.cover_h = math.floor(self.cover_w * 1.5)
    self.card_m = S(18)
    self.card_pad = S(20)
    self.track_h = S(38)
    self.tab_h = S(64)
    self.row_h = S(30)
    self.card_h = self.card_pad + self.cover_h + S(16) + self.track_h + S(12) + self.tab_h + self.key_shadow
        + S(14) + self.row_h + self.card_pad - S(6)
    self.bottom_h = self.card_h + self.card_m
    local by = self.screen_h - self.bottom_h
    self.top_dimen = Geom:new{ x = 0, y = 0, w = W, h = self.top_h }
    self.bottom_dimen = Geom:new{ x = 0, y = by - S(4), w = W, h = self.bottom_h + S(4) }
    -- the reading-stats panel hangs under the top panel
    self.stats_dimen = Geom:new{ x = 0, y = self.panel_top_h, w = W, h = Stats.height() + S(30) + self.shadow }
    self.rects = {}
    -- STATS: the next figure, this time
    pcall(function() require("bos_rowdata").advance() end)
end

function ReadingToolbar:getSize()
    return self.dimen
end

-- ------------------------------------------------------------ page maths

function ReadingToolbar:pctForPage(page)
    if self.page_count <= 1 then return 0 end
    return (page - 1) / (self.page_count - 1)
end

function ReadingToolbar:pageForPct(pct)
    local p = 1 + math.floor(pct * (self.page_count - 1) + 0.5)
    return math.max(1, math.min(self.page_count, p))
end

function ReadingToolbar:currentPage()
    return self.ui:getCurrentPage()
end

function ReadingToolbar:shownPage()
    return self.preview_page or self:currentPage()
end

-- ------------------------------------------------------------ painting

--- Something failed: say so on screen (with the reason, for a report)
--- instead of taking KOReader down with it.
function ReadingToolbar:failed(what, err)
    logger.warn("ShelfTechUI: toolbar " .. what .. " failed:", err)
    if self._reported then return end
    self._reported = true
    UIManager:nextTick(function()
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{ text = T(_("The reading toolbar hit a problem and closed. Please send this to the developer:\n\n%1"),
            tostring(err):sub(1, 300)) })
        if not self.closed then UIManager:close(self) end
    end)
end

function ReadingToolbar:paintTo(bb, x, y)
    local ok, err = pcall(self.paintAll, self, bb)
    if not ok then
        self:failed("drawing", err)
        bb:paintRect(0, 0, self.screen_w, self.panel_top_h or S(60), WHITE)
    end
end

function ReadingToolbar:paintAll(bb)
    self.rects = {}
    self:paintTop(bb)
    if self.stats_open then
        local ok, res = pcall(Stats.paint, bb, self.ui, self:currentPage(), self.panel_top_h, self:statsView(), true)
        if ok then
            self.stats_rects = res
        else
            logger.warn("ShelfTechUI: stats panel failed:", res)
            self.stats_rects = {}
        end
        return
    end
    self:paintBottom(bb)
    self:paintPill(bb)
end

local function wrapLines(text, face, max_w, max_lines)
    local lines, line = {}, ""
    for word in tostring(text):gmatch("%S+") do
        local try = line == "" and word or (line .. " " .. word)
        if textWidth(try, face) <= max_w or line == "" then
            line = try
        else
            table.insert(lines, line)
            line = word
            if #lines == max_lines then break end
        end
    end
    if #lines < max_lines and line ~= "" then table.insert(lines, line)
    elseif line ~= "" then lines[max_lines] = lines[max_lines] .. "…" end
    return lines
end

function ReadingToolbar:paintTop(bb)
    local W = self.screen_w
    local Page = require("bos_page")
    local UI = require("bos_ui")
    bb:paintRect(0, 0, W, self.panel_top_h, Look.PAPER)
    -- ⌂  ‹ the book           🔖 ⌕   (as on every screen)
    local props = self.ui.doc_props or {}
    local marked = self.ui.bookmark and self.ui.bookmark:isPageBookmarked()
    self.top_hits = {}
    local hits = self.top_hits
    Page.navBar(bb, {
        crumb = props.display_title or "",
        back = function() self:openBookPage() end,
        home = function() local plugin = self.plugin self:closeThen(function() plugin:goBack() end) end,
        keys = {
            { glyph = UI.GLYPH.bookmark, on = marked, fn = function() self:toggleBookmark() end },
            { glyph = UI.GLYPH.search, fn = function()
                local ui = self.ui
                self:closeAnd(function() ui:handleEvent(Event:new("ShowFulltextSearchInput")) end)
            end },
        },
        hit = function(rect, fn) hits[#hits + 1] = { rect = rect, fn = fn } end,
    })
    bb:paintRect(0, self.panel_top_h - Look.LINE, W, Look.LINE, Look.INK)
end

local ROW_BUTTONS = {
    glimpse = { label = _("Glimpse"), glyph = "picture" },
    pin = { label = _("Pin"), glyph = "pin" },
    stats = { label = _("Stats"), glyph = "stats" },
}

local TABS = {
    { key = "contents", label = _("Contents"), glyph = "contents" },
    { key = "notebook", label = _("Notebook"), glyph = "notebook" },
    { key = "pages", label = _("Pages"), glyph = "pages" },
    { key = "xray", label = _("X-Ray"), glyph = "people" },
}

function ReadingToolbar:pageLabel(page)
    local pagemap = self.ui.pagemap
    if self.preview_page == nil and pagemap and pagemap:wantsPageLabels() then
        return pagemap:getCurrentPageLabel(true)
    end
    return tostring(page)
end

function ReadingToolbar:paintBottom(bb)
    local W, H = self.screen_w, self.screen_h
    local m, p = self.card_m, self.card_pad
    local cx, cw = m, W - 2 * m
    local cy = H - self.bottom_h
    -- the card, on the page
    Look.box(bb, cx, cy, cw - Look.SHADOW, self.card_h - Look.SHADOW, { shadow = Look.SHADOW })
    local x, w = cx + p, cw - Look.SHADOW - 2 * p
    local page = self:shownPage()

    -- the book: cover, title, author, chapter, how long
    local props = self.ui.doc_props or {}
    local title = props.display_title or ""
    local y = cy + p
    local cvw, cvh = self.cover_w, self.cover_h
    Cover.paint(bb, self.file, x, y, cvw, cvh, { shadow = self.key_shadow, ui = self.ui, title = title })
    local tx, tw = x + cvw + S(18), w - cvw - S(18)
    local ty = y
    local authors = (props.authors or ""):gsub("\n", ", ")
    local chapter = self.ui.toc and self.ui.toc:getTocTitleByPage(page) or ""
    local fc = Reading.forecast(self.ui, page)
    -- (as much as fits beside the cover: the title one line, the chapter two
    -- if there's room; nothing runs past the cover)
    local function fits(hh) return ty + hh <= y + cvh end
    for _i, line in ipairs(wrapLines(title, self.f_title, tw, 1)) do
        drawText(bb, line, self.f_title, tx, ty, self.title_line_h, BLACK, tw)
        ty = ty + self.title_line_h
    end
    if authors ~= "" and fits(S(22)) then
        Look.label(bb, authors, tx, ty, tw, S(20), 12, { keep_case = true, bold = false, face = Look.serif(13) })
        ty = ty + S(24)
    end
    local foot = fc and S(22) or 0
    if chapter ~= "" then
        local lines = math.max(1, math.min(2, math.floor((y + cvh - foot - ty) / S(21))))
        if fits(S(21)) then
            ty = ty + require("bos_page").wrap(bb, chapter, Look.serif(14, false, true), tx, ty, tw, lines, S(21)) + S(4)
        end
    end
    if fc and fits(S(20)) then
        local left = Reading.chapterPagesLeft(self.ui, page)
        Look.label(bb, fc.short .. "  \u{00B7}  " .. T(N_("1 page left in chapter", "%1 pages left in chapter", left), left),
            tx, y + cvh - S(20), tw, S(20), 12, { keep_case = true, bold = false, face = Look.serif(12, false, true) })
    end
    self.rects.card = Geom:new{ x = x, y = y, w = w, h = cvh }

    -- p. 65  [track with chapter ticks]  34%
    local py = y + cvh + S(16)
    local ph = self.track_h
    local left_text = T(_("p. %1"), self:pageLabel(page))
    local lw = math.max(Look.textWidth("P. 8888", 11), Look.textWidth(require("bos_look").case(left_text), 11))
    Look.label(bb, left_text, x, py, lw, ph, 11)
    local pct = math.floor(self:pctForPage(page) * 100 + 0.5)
    if page >= self.page_count then pct = 100 end
    local rw = Look.textWidth("100%", 11)
    Look.label(bb, pct .. "%", x + w - rw, py, rw, ph, 11, { align = "right" })
    local bx0, bx1 = x + lw + S(14), x + w - rw - S(14)
    local bh = S(12)
    local by = py + math.floor((ph - bh) / 2)
    local frac = self:pctForPage(page)
    local ix, iw = bx0 + Look.LINE, bx1 - bx0 - 2 * Look.LINE
    self.slider = { x0 = ix, x1 = ix + iw, y = py, h = ph, r = S(10) }
    -- the main chapters only, never closer than ~14px
    local ticks = {}
    for _i, t in ipairs(Reading.tickXs(self.ui, ix, iw, S(14))) do table.insert(ticks, t.x) end
    local origin_page = self.plugin:getOriginPage()
    local ox = (origin_page and origin_page ~= page) and self:xForPct(self:pctForPage(origin_page)) or nil
    Look.slimTrack(bb, bx0, by, bx1 - bx0, bh, frac, ticks, self.dragging and true or false, ox)

    -- Contents · Notebook · Pages · X-Ray
    local ky = py + ph + S(12)
    local gap = S(10)
    local kw = math.floor((w - self.key_shadow - (#TABS - 1) * gap) / #TABS)
    self.nav_rects = {}
    for i, t in ipairs(TABS) do
        local kx = x + (i - 1) * (kw + gap)
        local down = self.pressed_nav == t.key
        Look.button(bb, kx, ky, kw, self.tab_h, nil, { down = down, paint = function(b2, bx2, by2, bw2, bh2, ink)
            local gs = S(22)
            Glyphs[t.glyph](b2, bx2 + math.floor((bw2 - gs) / 2), by2 + S(9), gs, ink)
            Look.label(b2, t.label, bx2, by2 + S(9) + gs + S(3), bw2, bh2 - gs - S(16), 11, { align = "center", color = ink })
        end })
        self.nav_rects[t.key] = Geom:new{ x = kx, y = ky, w = kw + self.key_shadow, h = self.tab_h + self.key_shadow }
    end

    -- Glimpse · 3 of 12   Pin · 2 pinned   Stats · …
    self:paintRow(bb, page, x, ky + self.tab_h + self.key_shadow + S(14), w)
end

--- What a key says under its name (nil: nothing to say).
function ReadingToolbar:rowFigure(id, page)
    local Row = require("bos_rowdata")
    if id == "glimpse" then
        local c = Row.glimpse(self.ui)
        if not c then return _("Not scanned") end
        if c.total == 0 then return _("No pictures") end
        return T(_("%1 of %2"), c.seen, c.total)
    elseif id == "pin" then
        local n = Row.pins(self.ui)
        if n == 0 then return _("None yet") end
        return T(N_("1 pinned", "%1 pinned", n), n)
    elseif id == "stats" then
        return Row.stat(self.ui, page)
    end
end

function ReadingToolbar:paintRow(bb, page, x, y, w)
    local cells = {}
    for _i, b in ipairs(self.plugin:getButtons()) do
        if ROW_BUTTONS[b.id] then table.insert(cells, b) end
    end
    self.button_rects = {}
    if #cells == 0 then return end
    self.figures = self.figures or {}
    local cw = math.floor(w / #cells)
    local h = self.row_h
    for i, b in ipairs(cells) do
        local spec = ROW_BUTTONS[b.id]
        if b.id == "pin" then
            local okP, Pins = pcall(require, "bos_pins")
            if okP and Pins.isPinned(self.ui, page) then spec = { label = _("Unpin"), glyph = "pin" } end
        end
        -- the figure is worked out once per opening (and after a tap on Pin)
        local fig = self.figures[b.id]
        if fig == nil then
            local okF, res = pcall(self.rowFigure, self, b.id, page)
            fig = okF and res or false
            self.figures[b.id] = fig
        end
        local cx = x + (i - 1) * cw
        local on = self.open_button == b.id or self.pressed == "row_" .. b.id
        local gs = S(18)
        Glyphs[spec.glyph](bb, cx, y + math.floor((h - gs) / 2), gs, Look.INK)
        local lx = cx + gs + S(8)
        local lw = Look.label(bb, spec.label, lx, y, cw - gs - S(12), h, 11, { bold = true, keep_case = true }) or 0
        if on then bb:paintRect(lx, y + h - S(3), lw, S(3), Look.INK) end
        if fig then
            Look.label(bb, " \u{00B7} " .. fig, lx + lw, y, math.max(0, cw - gs - S(12) - lw), h, 12,
                { keep_case = true, bold = false, face = Look.serif(12, false, true) })
        end
        table.insert(self.button_rects, { rect = Geom:new{ x = cx, y = y - S(8), w = cw, h = h + S(16) }, button = b })
    end
end

function ReadingToolbar:xForPct(pct)
    local s = self.slider
    return math.floor(s.x0 + (s.x1 - s.x0) * math.max(0, math.min(1, pct)) + 0.5)
end

function ReadingToolbar:pctForX(x)
    local s = self.slider
    if not s or s.x1 <= s.x0 then return 0 end
    return math.max(0, math.min(1, (x - s.x0) / (s.x1 - s.x0)))
end

--- "Return to page 336": a chip floating just above the bottom panel, once
--- you have moved away with the track.
function ReadingToolbar:pillRect()
    local origin_page = self.plugin:getOriginPage()
    if not origin_page or origin_page == self:shownPage() then return nil end
    local label = origin_page
    local pagemap = self.ui.pagemap
    if pagemap and pagemap:wantsPageLabels() and self.plugin.origin and self.plugin.origin.label then
        label = self.plugin.origin.label
    end
    local text = require("bos_look").case(T(_("Return to page %1"), label))
    local isz = S(18)
    local h = S(40)
    local w = Look.textWidth(text, 12) + isz + S(32)
    local x = math.floor((self.screen_w - w) / 2)
    local y = self.screen_h - self.bottom_h - h - S(16)
    return Geom:new{ x = x, y = y, w = w, h = h }, text, isz
end

function ReadingToolbar:paintPill(bb)
    local r, text, isz = self:pillRect()
    if r then
        local sh = self.key_shadow
        self.rects.pill = Geom:new{ x = r.x, y = r.y, w = r.w + sh, h = r.h + sh }
        Look.box(bb, r.x, r.y, r.w, r.h, { shadow = sh })
        paintIcon(bb, "return.svg", r.x + S(12), r.y + math.floor((r.h - isz) / 2), isz)
        Look.label(bb, text, r.x + S(12) + isz + S(8), r.y, r.w - isz - S(28), r.h, 12)
    end
end

-- ------------------------------------------------------------ showing / refresh


function ReadingToolbar:onShow()
    UIManager:setDirty(self, function() return "ui", self.top_dimen end)
    UIManager:setDirty(self, function() return "ui", self.bottom_dimen end)
    return true
end

--- Repaint the bottom (page changed, slider moved…). The pill floats over the
--- page, so when it goes away the reader repaints underneath it.
function ReadingToolbar:refresh(refresh_type)
    if self.stats_open then
        UIManager:setDirty(self, refresh_type or "ui", self.stats_dimen)
        return
    end
    local old_pill = self.rects.pill
    local new_pill = self:pillRect()
    if new_pill then new_pill = Geom:new{ x = new_pill.x, y = new_pill.y, w = new_pill.w + S(2), h = new_pill.h + S(2) } end
    local region = self.bottom_dimen
    if old_pill then region = region:combine(old_pill) end
    if new_pill then region = region:combine(new_pill) end
    UIManager:setDirty(old_pill and not new_pill and self.ui or self, refresh_type or "ui", region)
end

function ReadingToolbar:onCloseWidget()
    self.closed = true
    local top, bottom = self.top_dimen, self.bottom_dimen
    local pill = self.rects.pill
    if pill then bottom = bottom:combine(pill) end
    if self.stats_open then top = top:combine(self.stats_dimen) end
    UIManager:setDirty(nil, function() return "ui", top end)
    UIManager:setDirty(nil, function() return "ui", bottom end)
    if self.plugin then self.plugin:onToolbarClosed(self) end
end

function ReadingToolbar:onClose()
    UIManager:close(self)
    return true
end

function ReadingToolbar:closeAnd(fn)
    UIManager:close(self)
    if fn then
        UIManager:nextTick(function()
            local ok, err = pcall(fn)
            if not ok then logger.warn("ShelfTechUI: action failed:", err) end
        end)
    end
end

--- Quick Settings (also what swiping down from the top opens while reading).
function ReadingToolbar:openQuickSettings()
    self:closeThen(function() require("bos_quicksettings").show() end)
end

--- Close the toolbar, let the page underneath finish repainting, then run fn.
--- Bookshelf opens its panels with an e-ink animation that draws straight to
--- the screen; if our pending repaint of the page ran after it, it would paint
--- the page over the freshly opened panel (open, but invisible).
function ReadingToolbar:closeThen(fn)
    UIManager:close(self)
    UIManager:nextTick(function()
        pcall(function() UIManager:forceRePaint() end)
        local ok, err = pcall(fn)
        if not ok then logger.warn("ShelfTechUI: action failed:", err) end
    end)
end

--- ShelfTechUI's own Contents / Notes / Go to page (or KOReader's, if turned off in Settings).
function ReadingToolbar.nav(ui, what)
    if what == "xray" then return require("bos_xray").openFull(ui) end
    local custom = require("bos_settings_store").get("custom_nav") ~= false
    if custom then
        local Nav = require("bos_nav")
        if what == "contents" then Nav.showContents(ui)
        elseif what == "notebook" or what == "bookmarks" or what == "notes" or what == "highlights" then
            Nav.showNotebook(ui, what ~= "notebook" and what or nil)
        elseif what == "map" or what == "pages" then Nav.showPages(ui)
        else Nav.showScrubber(ui) end
        return
    end
    if what == "contents" then ui:handleEvent(Event:new("ShowToc"))
    elseif what == "notebook" or what == "notes" or what == "highlights" or what == "bookmarks" then
        ui:handleEvent(Event:new("ShowBookmark"))
    elseif what == "map" or what == "pages" then ui:handleEvent(Event:new("ShowPageBrowser"))
    else ui:handleEvent(Event:new("ShowGotoDialog")) end
end

--- Same as swiping down from the top while reading: Quick Settings.
function ReadingToolbar:openMenuFromSwipe()
    self:openQuickSettings()
end

-- ------------------------------------------------------------ buttons

function ReadingToolbar:onButton(b, rect)
    local id = b.id
    local ui = self.ui
    if self.stats_open and id ~= "stats" then
        self:showStats(false)
    end
    if id == "glimpse" then
        self:closeAnd(function() ui:handleEvent(Event:new("GlimpseShow")) end)
    elseif id == "pin" then
        local Pins = require("bos_pins")
        local was = Pins.isPinned(ui, self:currentPage())
        Pins.toggle(ui, self:currentPage())
        if self.figures then self.figures.pin = nil end
        pcall(function()
            require("ui/widget/notification"):notify(was and _("Page unpinned") or _("Page pinned"))
        end)
        self:refresh()
    elseif id == "stats" then
        if self.plugin.settings.stats_button == "koreader" then
            self:openKOReaderStats()
        else
            self:showStats(not self.stats_open)
        end
    end
end

--- BOOK and a tap on the card: KOReader's details of this book.
function ReadingToolbar:openBookPage()
    local ui = self.ui
    self:closeThen(function()
        ui:handleEvent(Event:new("ShowBookInfo"))
    end)
end

--- 🔖: bookmark this page, or take its bookmark away.
function ReadingToolbar:toggleBookmark()
    local bm = self.ui.bookmark
    if not bm then return end
    if bm.onToggleBookmark then bm:onToggleBookmark() else self.ui:handleEvent(Event:new("ToggleBookmark")) end
    UIManager:setDirty(self, "ui", self.rects.bookmark or self.top_dimen)
end

--- Briefly shows a key pressed (black), then runs fn.
function ReadingToolbar:press(name, rect, fn)
    self.pressed = name
    UIManager:widgetRepaint(self, 0, 0)
    UIManager:setDirty(nil, "fast", rect)
    UIManager:forceRePaint()
    self.pressed = nil
    fn()
end

function ReadingToolbar:openKOReaderStats()
    self:closeAnd(function() Dispatcher:execute({ book_statistics = true }) end)
end

function ReadingToolbar:statsView()
    local v = self.plugin.settings.stats_view
    for _i, k in ipairs(Stats.VIEWS) do if k == v then return v end end
    return Stats.VIEWS[1]
end

--- Shows / hides the reading-stats panel under the toolbar. While it's shown,
--- the bottom panel is hidden (the page shows there).
function ReadingToolbar:showStats(open)
    if (self.stats_open and true or false) == (open and true or false) then return end
    local bottom = self.bottom_dimen
    if self.rects.pill then bottom = bottom:combine(self.rects.pill) end
    self.stats_open = open and true or nil
    self.open_button = open and "stats" or nil
    self.preview_page = nil
    self.dragging = false
    if open then
        UIManager:setDirty(self.ui, "ui", bottom)
        UIManager:setDirty(self, "ui", self.top_dimen:combine(self.stats_dimen))
    else
        UIManager:setDirty(self.ui, "ui", self.stats_dimen:combine(self.top_dimen))
        UIManager:setDirty(self, "ui", self.top_dimen)
        local new_bottom = self.bottom_dimen
        local pill = self:pillRect()
        if pill then new_bottom = new_bottom:combine(pill) end
        UIManager:setDirty(self, "ui", new_bottom)
    end
end

function ReadingToolbar:cycleStatsView(dir)
    local views = Stats.VIEWS
    local cur = self:statsView()
    local idx = 1
    for i, v in ipairs(views) do if v == cur then idx = i break end end
    idx = (idx - 1 + dir) % #views + 1
    self.plugin.settings.stats_view = views[idx]
    self.plugin:saveSettings()
    UIManager:setDirty(self, "ui", self.stats_dimen)
end

-- ------------------------------------------------------------ navigation

function ReadingToolbar:previewAt(x)
    local page = self:pageForPct(self:pctForX(x))
    if page ~= self.preview_page then
        self.preview_page = page
        self:refresh("fast")
    end
end

function ReadingToolbar:commitAt(x)
    self.dragging = false
    local page = self:pageForPct(self:pctForX(x))
    self.preview_page = nil
    if page ~= self:currentPage() then
        self.plugin:goToPage(page)
    end
    self:refresh()
end

--- The reader's page changed while we're shown.
function ReadingToolbar:onReaderPageUpdate()
    if self.dragging then return end
    self.page_count = self.ui.document:getPageCount()
    self:refresh()
end

-- ------------------------------------------------------------ gestures

function ReadingToolbar:inSlider(pos)
    local s = self.slider
    if not s or not pos or self.stats_open then return false end
    local grow = S(8)
    return pos.x >= s.x0 - s.r - S(6) and pos.x <= s.x1 + s.r + S(6) and pos.y >= s.y - grow and pos.y < s.y + s.h + grow
end

function ReadingToolbar:inPanels(pos)
    if self.stats_open then
        return inside(pos, self.top_dimen) or inside(pos, self.stats_dimen)
    end
    return inside(pos, self.top_dimen) or inside(pos, self.bottom_dimen) or inside(pos, self.rects.pill)
end

function ReadingToolbar:statsButtonAt(pos)
    for _i, br in ipairs(self.button_rects or {}) do
        if br.button.id == "stats" and inside(pos, br.rect) then return true end
    end
end

function ReadingToolbar:onHudGesture(args, ev)
    local ok, err = pcall(self.handleHud, self, args, ev)
    if not ok then self:failed("gesture", err) end
    return true
end

function ReadingToolbar:handleHud(_args, ev)
    local g, pos = ev.ges, ev.pos
    -- Swipe (or slow drag) down from the top edge: KOReader's menu, as when reading.
    if (g == "swipe" or g == "pan") and ev.direction == "south" and not self.dragging then
        local start = g == "pan" and ev.start_pos or pos
        if start and start.y < self.screen_h / 8 then
            self:openMenuFromSwipe(ev)
            return true
        end
    end
    -- long-press on STATS: KOReader's own book statistics
    if g == "hold" and not self.dragging and self:statsButtonAt(pos) then
        self:openKOReaderStats()
        return true
    end
    -- swipe left / right on the stats panel: the other chart
    if g == "swipe" and self.stats_open and inside(pos, self.stats_dimen) then
        if ev.direction == "west" then self:cycleStatsView(1)
        elseif ev.direction == "east" then self:cycleStatsView(-1) end
        return true
    end
    if g == "touch" then
        if self:inSlider(pos) then
            self.dragging = true
            self:previewAt(pos.x)
        end
    elseif g == "pan" or g == "hold_pan" or g == "hold" then
        -- hold on the track (or a drag that started there): skim
        if not self.dragging and ((ev.start_pos and self:inSlider(ev.start_pos)) or (g == "hold" and self:inSlider(pos))) then
            self.dragging = true
        end
        if self.dragging then self:previewAt(pos.x) end
    elseif g == "pan_release" or g == "hold_release" then
        if self.dragging then self:commitAt(pos.x) end
    elseif g == "swipe" then
        if self.dragging or self:inSlider(pos) then
            self:commitAt((ev.end_pos or pos).x)
        elseif not self:inPanels(pos) then
            -- a swipe on the page: close, and let the reader turn the page
            local ui = self.ui
            UIManager:close(self)
            ui:handleEvent(Event:new("Gesture", ev))
        end
    elseif g == "tap" or g == "double_tap" then
        self:onTap(pos)
    end
    return true -- nothing leaks to the page underneath
end

function ReadingToolbar:onTap(pos)
    if self.dragging or self:inSlider(pos) then
        self:commitAt(pos.x)
        return
    end
    local r = self.rects
    if self.stats_open and inside(pos, self.stats_dimen) then
        local sr = self.stats_rects or {}
        if inside(pos, sr.prev) then
            self:cycleStatsView(-1)
        elseif inside(pos, sr.next) or inside(pos, sr.chart) then
            self:cycleStatsView(1)
        end
        return
    end
    if inside(pos, r.pill) then
        self.preview_page = nil
        self.plugin:goToOrigin()
        self:refresh()
        return
    end
    local ui = self.ui
    if inside(pos, self.top_dimen) then
        for _i, hh in ipairs(self.top_hits or {}) do
            if inside(pos, hh.rect) then hh.fn() return end
        end
        return
    end
    if inside(pos, self.bottom_dimen) and not self.stats_open then
        for _i, br in ipairs(self.button_rects or {}) do
            if inside(pos, br.rect) then
                self:onButton(br.button, br.rect)
                return
            end
        end
        if inside(pos, r.card) then self:openBookPage() return end
        self:navAt(pos)
        return
    end
    -- on the page: close
    UIManager:close(self)
end

--- CONTENTS / NOTEBOOK / PAGES: pressed (black) for a moment, then the
--- toolbar closes and that page opens.
function ReadingToolbar:navAt(pos)
    for key, r in pairs(self.nav_rects or {}) do
        if inside(pos, r) then
            local ui = self.ui
            self.pressed_nav = key
            UIManager:widgetRepaint(self, 0, 0)
            UIManager:setDirty(nil, "fast", r)
            UIManager:forceRePaint()
            self.pressed_nav = nil
            self:closeAnd(function() ReadingToolbar.nav(ui, key) end)
            return true
        end
    end
end

ReadingToolbar.paintIcon = paintIcon
ReadingToolbar.iconFile = iconFile

return ReadingToolbar
