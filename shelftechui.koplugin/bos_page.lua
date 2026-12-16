--[[
A full-screen page: the status line and the nav row every screen shares
([⌂] ‹ Caption … [⋯], Page.navBar), and a body the page draws itself. Drawing registers what can be tapped (Page:hit), so a
page is a draw function and nothing else. The book, series, author and online
pages are built on it.

    local Page = require("bos_page")
    local p = Page:new{ caption = "Book", draw = function(self, bb, y0) ... end,
                        on_more = function(self, rect) ... end, on_swipe = function(self, dir) end }
    p:show()

With `card = { h = <height>, radius = <r>, w = <width>, bottom = <px> }` the page is a large card over what's under it
(Home stays in view around it): a framed panel, its caption at the top left
and × at the right; a tap outside it closes it. The draw function is the
same: self.pad is the body's left edge, and w its width, wherever the card
sits.

Helpers for page bodies: Page.coverRow (a row of covers on a line shelf),
Page.chips (wrapped chips), Page.stars, Page.wrap (text in lines).
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local logger = require("logger")

local Look = require("bos_look")
local Screen = Device.screen
local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local S = Look.S

local Page = InputContainer:extend{
    name = "stui_page",
    covers_fullscreen = true,
    caption = "",
    draw = nil,       -- function(self, bb, y0, w)
    on_more = nil,    -- function(self, rect): the ☰ key (none without)
    on_swipe = nil,   -- function(self, "west"|"east")
    on_close = nil,
    card = nil,       -- { h = height }: a card over the screen, not the whole of it
}

Page.HEADER_H = S(44)

-- ---------------------------------------------------------------- the nav row
-- Every full screen starts the same way, as Settings does: the status line,
-- then the nav row: [⌂] at the top left (home, from anywhere), the breadcrumb
-- beside it ("‹  Settings › Typesetting": where you are; a tap goes back one
-- step), the screen's own keys at the right.
Page.MARGIN = S(18)
Page.KEY = S(40)

--- A key as Settings draws them: a glyph in a box, on its shadow. Returns
--- its rect.
function Page.glyphKey(bb, x, y, glyph, opts)
    opts = opts or {}
    local k = Page.KEY
    return Look.button(bb, x, y, k, k, nil, { on = opts.on, paint = function(b2, bx, by, bw, bh, ink)
        local UI = require("bos_ui")
        local t = require("ui/widget/textwidget"):new{ text = glyph,
            face = UI.symbolFace(UI.ptForPx(math.floor(bh * 0.4))), fgcolor = ink }
        local sz = t:getSize()
        t:paintTo(b2, bx + math.floor((bw - sz.w) / 2), by + math.floor((bh - sz.h) / 2))
        t:free()
    end })
end

--- The status line and the nav row, painted at the top of the screen.
--- opts: crumb (text after ‹), back (a tap on it), keys ({ glyph, fn } at
--- the right, in order), hit(rect, fn), home (a tap on ⌂, default: home),
--- y (default: the top), status (false: none). Returns the y under the nav
--- row.
--- navBar's height, without painting it.
function Page.navHeight()
    local row = require("bos_ui").buildStatusRow(Screen:getWidth() - 2 * Page.MARGIN)
    local h = row and row:getSize().h or S(10)
    if row and row.free then row:free() end
    return S(6) + h + S(10) + Page.KEY + Look.SHADOW_SMALL
end

function Page.navBar(bb, opts)
    local UI = require("bos_ui")
    local W = Screen:getWidth()
    local m = Page.MARGIN
    local y = opts.y or S(6)
    if opts.status ~= false then
        local row = UI.buildStatusRow(W - 2 * m)
        if row then
            row:paintTo(bb, m, y)
            y = y + row:getSize().h
            if row.free then row:free() end
        else
            y = y + S(10)
        end
        y = y + S(10)
    end
    local k = Page.KEY
    local hit = opts.hit or function() end
    local lead = k + Look.SHADOW_SMALL
    if opts.cover then
        -- (a book's own screens: its cover in place of ⌂, back to the page)
        local cw = math.floor(k * 0.72)
        pcall(function() require("bos_cover").paint(bb, opts.cover, m, y - S(4), cw, k + S(8), { shadow = Look.SHADOW_SMALL }) end)
        hit(Geom:new{ x = m - S(6), y = y - S(8), w = cw + S(14), h = k + S(16) }, opts.home)
        lead = cw + Look.SHADOW_SMALL
    else
        local rh = Page.glyphKey(bb, m, y, UI.GLYPH.home)
        hit(rh, opts.home or function() require("bos_shelf").home() end)
    end
    local rx = W - m
    for i = #(opts.keys or {}), 1, -1 do
        local key = opts.keys[i]
        rx = rx - k - Look.SHADOW_SMALL
        local r = Page.glyphKey(bb, rx, y, key.glyph, { on = key.on })
        hit(r, key.fn)
        rx = rx - S(10)
    end
    local cx = m + lead + S(12)
    if opts.right then
        -- (a word at the right, before the keys: how far in)
        local rw = Look.textWidth(opts.right, 12) + S(20)
        rx = rx - rw
        Look.box(bb, rx, y + math.floor((k - S(30)) / 2), rw, S(30), { border = math.max(1, S(1.5)), round = true })
        Look.label(bb, opts.right, rx, y + math.floor((k - S(30)) / 2), rw, S(30), 12, { align = "center", keep_case = true })
        rx = rx - S(10)
    end
    if opts.crumb then
        local t = require("ui/widget/textwidget"):new{ text = "\u{2039}  " .. opts.crumb, face = UI.face(18),
            max_width = math.max(S(40), rx - cx - S(8)), fgcolor = Look.INK }
        local sz = t:getSize()
        t:paintTo(bb, cx, y + math.floor((k - sz.h) / 2))
        t:free()
        if opts.back then hit(Geom:new{ x = cx - S(8), y = y - S(6), w = sz.w + S(24), h = k + S(12) }, opts.back) end
    end
    return y + k + Look.SHADOW_SMALL
end

function Page:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.pad = Page.MARGIN
    if self.card then
        -- centred, a margin all round, as tall as it asks for (at most the
        -- screen less its margins)
        local m = S(24)
        local cw = math.min(W - 2 * m, self.card.w or S(640))
        local ch = math.min(H - 2 * m, self.card.fit or self.card.h or S(700))
        self.covers_fullscreen = false
        -- (card.bottom: standing that far above the screen's foot, as the
        -- start menu over home's bar)
        local cy = self.card.bottom and (H - self.card.bottom - ch - Look.SHADOW) or math.floor((H - ch) / 2)
        self.card_rect = Geom:new{ x = math.floor((W - cw) / 2), y = math.max(m, cy), w = cw, h = ch }
        self.pad = self.card_rect.x + S(20)
    end
    local all = function() return self.dimen end
    self.ges_events = {
        PageTap = { GestureRange:new{ ges = "tap", range = all } },
        PageHold = { GestureRange:new{ ges = "hold", range = all } },
        PageSwipe = { GestureRange:new{ ges = "swipe", range = all } },
        PagePinch = { GestureRange:new{ ges = "pinch", range = all } },
        PageSpread = { GestureRange:new{ ges = "spread", range = all } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
end

function Page:getSize() return self.dimen end

--- Something tappable on the page: `fn(self)` on tap, `hold(self)` on hold.
function Page:hit(rect, fn, hold, key)
    table.insert(self.hits, { rect = rect, fn = fn, hold = hold, key = key })
end

-- The card: a framed panel with a shadow; the caption at its top left, × at
-- its top right, a line under them; the body below.
function Page:paintCard(bb)
    local r = self.card_rect
    self.hits = {}
    -- (a tap anywhere outside the card closes it: first, so the card's own
    -- keys are found before it)
    self:hit(Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }, function(p) p:onClose() end)
    self:hit(r, function() end)
    if self.card.radius and Look.RADIUS > 0 then
        -- rounded (card.radius): a soft grey edge for its shadow, then the
        -- white card with a thin line round it
        local rad = self.card.radius
        bb:paintRoundedRect(r.x + Look.SHADOW, r.y + Look.SHADOW, r.w, r.h, Blitbuffer.COLOR_GRAY_9, rad)
        bb:paintRoundedRect(r.x, r.y, r.w, r.h, WHITE, rad)
        bb:paintBorder(r.x, r.y, r.w, r.h, math.max(1, S(1)), BLACK, rad)
    else
        bb:paintRect(r.x, r.y, r.w + Look.SHADOW, r.h + Look.SHADOW, WHITE)
        Look.box(bb, r.x, r.y, r.w, r.h, { shadow = Look.SHADOW, border = Look.LINE })
    end
    local hh = Page.HEADER_H + S(8)
    local kw = S(44)
    local inner = r.w - Look.LINE * 2
    -- (Retro, a terminal: a prompt before the caption, a block cursor after)
    local term = Look.theme.cursor
    local disp = Look.theme.display
    local tw = Look.label(bb, (term and "> " or "") .. tostring(self.caption or ""), r.x + S(20), r.y + Look.LINE,
        inner - kw - S(40), hh, 15, { bold = not disp, face = disp and Look.display(21), keep_case = disp ~= nil })
    if term and tw then
        bb:paintRect(r.x + S(20) + tw + S(6), r.y + Look.LINE + math.floor((hh - S(20)) / 2), S(11), S(20), BLACK)
    end
    local kx = r.x + r.w - kw - S(10)
    if self.card.no_close then
        -- (no ×: a tap outside closes it)
    elseif self.card.radius and Look.RADIUS > 0 then
        -- (× on a round outlined key, as the rest of a rounded card's keys)
        local d = S(34)
        local bx, by = kx + math.floor((kw - d) / 2), r.y + math.floor((hh - d) / 2)
        bb:paintRoundedRect(bx, by, d, d, WHITE, math.floor(d / 2))
        bb:paintBorder(bx, by, d, d, math.max(1, S(1)), BLACK, math.floor(d / 2))
        -- the × drawn, not a glyph: a font's × sits off its box's centre
        local t, a = math.max(2, S(2.5)), math.floor(d * 0.2)
        local cx, cy = bx + math.floor(d / 2), by + math.floor(d / 2)
        for i = -a, a do
            bb:paintRect(cx + i - math.floor(t / 2), cy + i - math.floor(t / 2), t, t, BLACK)
            bb:paintRect(cx - i - math.floor(t / 2), cy + i - math.floor(t / 2), t, t, BLACK)
        end
    else
        Look.label(bb, "\u{00D7}", kx, r.y + Look.LINE, kw, hh, 22, { align = "center", keep_case = true })
    end
    if not self.card.no_close then
        self:hit(Geom:new{ x = kx - S(8), y = r.y, w = kw + S(14), h = hh }, function(p) p:onClose() end)
    end
    if self.on_more then
        local mx = kx - kw
        Look.label(bb, "\u{22EF}", mx, r.y + Look.LINE, kw, hh, 18, { align = "center" })
        self:hit(Geom:new{ x = mx - S(4), y = r.y, w = kw + S(4), h = hh },
            function(p) p.on_more(p, Geom:new{ x = mx, y = r.y, w = kw, h = hh }) end)
    end
    if not (self.card.radius and Look.RADIUS > 0) then bb:paintRect(r.x + S(12), r.y + hh, r.w - S(24), 1, Look.LIGHT or BLACK) end
    if self.draw then
        local ok, err = pcall(self.draw, self, bb, r.y + hh + S(14), r.w - S(40))
        if not ok then logger.warn("ShelfTechUI: page draw:", err) end
        -- (a card's body says where it ended: taller than the card, as with a
        -- larger interface size or a theme's bigger type, the card grows to
        -- hold it and is painted again at once, so nothing is ever left
        -- hanging past its frame; past the screen, the body is asked to
        -- tighten (card.tight))
        local need = ok and type(err) == "number" and (err + S(20) - r.y)
        if need and need > r.h and not self._refit then
            local max = Screen:getHeight() - 2 * S(24)
            if need > max and not self.card.tight then self.card.tight = true end
            self.card.fit = math.min(need, max)
            self:init()
            self._refit = true
            self:paintCard(bb)
            self._refit = nil
            UIManager:setDirty("all", "ui")
        end
    end
end

function Page:paintTo(bb, x, y)
    if self.card_rect then return self:paintCard(bb) end
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.hits = {}
    bb:paintRect(0, 0, W, H, WHITE)
    -- the nav row: [⌂] ‹  Caption ............ [⋯]
    local keys = {}
    if self.on_more then
        keys[1] = { glyph = "\u{22EF}" }
        keys[1].fn = function(p)
            p.on_more(p, self._more_rect)
        end
    end
    local hh = Page.navBar(bb, { crumb = tostring(self.caption or ""), keys = keys,
        back = function(p) p:onClose() end,
        cover = self.cover, home = self.cover and function(p) p:onClose() end or nil,
        hit = function(r, fn)
            if keys[1] and fn == keys[1].fn then self._more_rect = r end
            self:hit(r, fn)
        end })
    if self.draw then
        local ok, err = pcall(self.draw, self, bb, hh + S(14), W - 2 * self.pad)
        if not ok then logger.warn("ShelfTechUI: page draw:", err) end
    end
end

local function inside(pos, r)
    return pos and r and pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h
end
Page.inside = inside

function Page:onPageTap(_, ges)
    for i = #(self.hits or {}), 1, -1 do
        local h = self.hits[i]
        if h.fn and inside(ges.pos, h.rect) then
            self.tap_pos = ges.pos
            if h.key then
                self.pressed = h.key
                self:refresh("fast", h.rect)
                UIManager:forceRePaint()
                self.pressed = nil
            end
            h.fn(self)
            return true
        end
    end
    return true
end

function Page:onPageHold(_, ges)
    for i = #(self.hits or {}), 1, -1 do
        local h = self.hits[i]
        if h.hold and inside(ges.pos, h.rect) then h.hold(self) return true end
    end
    return true
end

function Page:onPageSwipe(_, ges)
    if self.on_swipe then self.on_swipe(self, ges.direction, ges) return true end
    if self.card_rect then
        -- (a card: swiped down or away, it goes)
        if ges.direction == "south" or ges.direction == "east" then self:onClose() end
        return true
    end
    if ges.direction == "east" then self:onClose() end
    return true
end

-- (a page with on_zoom(self, ±1) takes pinches and spreads)
function Page:onPagePinch() if self.on_zoom then self.on_zoom(self, -1) return true end end
function Page:onPageSpread() if self.on_zoom then self.on_zoom(self, 1) return true end end

function Page:refresh(mode, rect)
    UIManager:setDirty(self, mode or "ui", rect or self.card_rect and Geom:new{
        x = self.card_rect.x, y = self.card_rect.y,
        w = self.card_rect.w + Look.SHADOW, h = self.card_rect.h + Look.SHADOW })
end

function Page:show()
    UIManager:show(self)
    return self
end

function Page:onShow()
    if self.card_rect then self:refresh("ui") return true end
    UIManager:setDirty(self, "full")
    return true
end

function Page:onCloseWidget()
    self.closed = true
    if self.on_close then pcall(self.on_close, self) end
    if self.card_rect then
        -- (what's under the card is drawn again where the card was)
        local r = self.card_rect
        UIManager:setDirty(nil, "ui", Geom:new{ x = r.x, y = r.y, w = r.w + Look.SHADOW, h = r.h + Look.SHADOW })
        return
    end
    UIManager:setDirty(nil, "full")
end

function Page:onClose()
    UIManager:close(self)
    return true
end

-- ---------------------------------------------------------------- body helpers

function Page.serif(size, bold, italic)
    return Look.serif(size, bold, italic)
end

--- Text in up to `max_lines` lines of width w; returns the height used.
function Page.wrap(bb, text, face, x, y, w, max_lines, line_h, color)
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local args = { text = tostring(text or ""), face = face, width = w, fgcolor = color or BLACK, line_height = 0.2 }
    local tb = TextBoxWidget:new(args)
    local h = tb:getSize().h
    if max_lines and line_h and h > max_lines * line_h then
        tb:free()
        args.height = max_lines * line_h
        args.height_overflow_show_ellipsis = true
        tb = TextBoxWidget:new(args)
        h = tb:getSize().h
    end
    if bb then tb:paintTo(bb, x, y) end
    tb:free()
    return h
end

--- Five stars (filled to `rating`, halves too), each in a cell `s` px wide
--- with a gap between; returns their rects (1..5).
function Page.stars(bb, x, y, s, rating)
    local TextWidget = require("ui/widget/textwidget")
    local rects = {}
    -- (a font's size is in points, scaled for the screen again by getFace:
    -- `s` is already pixels, so it's turned back into points first, or the
    -- stars come out bigger than their cells on a sharp screen and overlap)
    local k = Screen:scaleBySize(100) / 100
    local face = Font:getFace("cfont", math.max(6, math.floor(s * 0.82 / k)))
    local gap = math.max(S(4), math.floor(s * 0.25))
    local function glyph(ch)
        local tw = TextWidget:new{ text = ch, face = face, fgcolor = BLACK }
        return tw, tw:getSize()
    end
    for i = 1, 5 do
        local sx = x + (i - 1) * (s + gap)
        local fill = 0
        if rating then
            if i <= rating then fill = 1 elseif i - 0.5 <= rating then fill = 0.5 end
        end
        if bb then
            local tw, sz = glyph(fill == 1 and "\u{2605}" or "\u{2606}")
            local gx, gy = sx + math.floor((s - sz.w) / 2), y + math.floor((s - sz.h) / 2)
            tw:paintTo(bb, gx, gy)
            tw:free()
            if fill == 0.5 then
                -- the left half filled: a filled star drawn aside, half of it copied
                local full, fsz = glyph("\u{2605}")
                local tmp = Blitbuffer.new(fsz.w, fsz.h, bb:getType())
                tmp:fill(WHITE)
                full:paintTo(tmp, 0, 0)
                full:free()
                bb:blitFrom(tmp, gx, gy, 0, 0, math.floor(fsz.w / 2), fsz.h)
                tmp:free()
            end
        end
        rects[i] = Geom:new{ x = sx - math.floor(gap / 2), y = y - S(6), w = s + gap, h = s + S(12) }
    end
    return rects, 5 * s + 4 * gap
end

--- Chips, wrapped onto lines; `on` marks selected keys. Returns the rects by
--- index and the height used.
function Page.chips(bb, items, x, y, w, size, on)
    local h = S(26)
    local gap = S(6)
    local cx, cy = x, y
    local rects = {}
    for i, it in ipairs(items) do
        local text = require("bos_look").case(tostring(it.text or it))
        local cw = Look.textWidth(text, size or 10) + S(14)
        if cx > x and cx + cw > x + w then
            cx = x
            cy = cy + h + gap
        end
        local sel = on and on[it.key or i]
        if bb then
            Look.box(bb, cx, cy, cw, h, { fill = sel and BLACK or WHITE })
            Look.label(bb, text, cx, cy, cw, h, size or 10, { align = "center", color = sel and WHITE or BLACK })
        end
        rects[i] = Geom:new{ x = cx, y = cy, w = cw, h = h }
        cx = cx + cw + gap
    end
    return rects, (cy - y) + h
end

--- A row of covers on a line shelf. books: { filepath | cover_path, title, dashed }.
--- Returns rects per book and the height used.
function Page.coverRow(bb, books, x, y, w, cw, opts)
    opts = opts or {}
    local ch = math.floor(cw * 1.5)
    local gap = opts.gap or S(14)
    local Cover = require("bos_cover")
    local rects = {}
    local cx = x + S(4)
    for i, b in ipairs(books) do
        if cx + cw > x + w then break end
        if bb then
            if b.dashed then
                -- not on the device: a dashed outline
                local d = math.max(2, S(2))
                bb:paintRect(cx, y, cw, ch, WHITE)
                for k = 0, cw, S(8) do
                    bb:paintRect(cx + k, y, math.min(S(4), cw - k), d, BLACK)
                    bb:paintRect(cx + k, y + ch - d, math.min(S(4), cw - k), d, BLACK)
                end
                for k = 0, ch, S(8) do
                    bb:paintRect(cx, y + k, d, math.min(S(4), ch - k), BLACK)
                    bb:paintRect(cx + cw - d, y + k, d, math.min(S(4), ch - k), BLACK)
                end
                if b.cover_path then
                    local okI, bbi = pcall(function()
                        local RenderImage = require("ui/renderimage")
                        return RenderImage:renderImageFile(b.cover_path, false, cw - 4 * d, ch - 4 * d)
                    end)
                    if okI and bbi then
                        bb:blitFrom(bbi, cx + 2 * d + math.floor((cw - 4 * d - bbi:getWidth()) / 2),
                            y + 2 * d + math.floor((ch - 4 * d - bbi:getHeight()) / 2), 0, 0, bbi:getWidth(), bbi:getHeight())
                        bbi:free()
                    end
                else
                    Page.wrap(bb, b.title or "", require("bos_look").mono(9), cx + S(6), y + S(8), cw - S(12), 5, S(14))
                end
            else
                Cover.paint(bb, b.filepath, cx, y, cw, ch, { shadow = S(3), title = b.title })
            end
            -- a recommendation that's on the device already
            if b.owned then pcall(function() require("bos_online").paintBadge(bb, cx, y, cw, ch) end) end
            if b.badge then
                local bw = Look.textWidth(b.badge, 9) + S(10)
                Look.box(bb, cx + cw - bw + S(6), y - S(6), bw, S(18), { fill = BLACK })
                Look.label(bb, b.badge, cx + cw - bw + S(6), y - S(6), bw, S(18), 9, { align = "center", color = WHITE })
            end
        end
        rects[i] = Geom:new{ x = cx, y = y, w = cw + S(3), h = ch + S(3) }
        cx = cx + cw + gap
    end
    local sy = y + ch + S(8)
    if bb and not opts.no_shelf then
        Look.stripes(bb, x, sy, w, S(8))
        bb:paintRect(x, sy + S(8), w, math.max(2, S(3)), BLACK)
    end
    return rects, ch + S(8) + (opts.no_shelf and 0 or S(12))
end

--- Tabs as words (the book cards' About · Reviews · Quotes, the reader's
--- Contents · Notebook · Pages · X-Ray): the chosen one bold and
--- underlined; they share the width, a long one cut short. cells:
--- { { key, text } … }. Returns { key = rect }.
function Page.tabs(bb, x, y, w, h, cells, selected, size)
    local rects = {}
    -- (every word whole: the type and the gaps come down until they fit;
    -- only past the smallest size is a word cut short)
    size = size or 12
    local gap = S(22)
    local function total(sz, g)
        local t = g * (#cells - 1)
        for _i, c in ipairs(cells) do t = t + Look.textWidth(Look.case(tostring(c.text)), sz, true) end
        return t
    end
    while total(size, gap) > w and (size > 9 or gap > S(10)) do
        if gap > S(12) then gap = gap - S(4) else size = size - 1 end
        if size <= 9 and gap <= S(10) then break end
    end
    -- (room to spare: the words spread out, up to twice the gap)
    if #cells > 1 then
        local spare = w - total(size, gap)
        if spare > 0 then gap = gap + math.min(gap, math.floor(spare / (#cells - 1))) end
    end
    local cx = x
    for _i, c in ipairs(cells) do
        local sel = c.key == selected
        local nat = Look.textWidth(Look.case(tostring(c.text)), size, true)
        local each = math.max(S(20), math.min(nat + S(2), x + w - cx))
        local lw = Look.label(bb, tostring(c.text), cx, y, each, h - S(4), size,
            { bold = sel, color = sel and Look.INK or Look.GRAY }) or S(40)
        if sel then bb:paintRect(cx, y + h - S(5), lw, S(3), Look.INK) end
        rects[c.key] = Geom:new{ x = cx - S(8), y = y, w = lw + S(16), h = h }
        cx = cx + lw + gap
    end
    return rects
end

--- A question in a card, as every window here: the words, then Cancel and
--- the answer at the foot. spec: caption, text, ok_text, ok, cancel_text.
function Page.ask(spec)
    local page
    local W = Screen:getWidth()
    local tw = math.min(W - 2 * S(24), S(640)) - 2 * S(20)
    local th = Page.wrap(nil, spec.text, Page.serif(15), 0, 0, tw, 14, S(23))
    page = Page:new{
        caption = spec.caption or "",
        card = { w = S(640), h = Page.HEADER_H + S(8) + S(20) + th + S(24) + S(50) + S(30) },
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            Page.wrap(bb, spec.text, Page.serif(15), x, y, w, 14, S(23))
            local ky = r.y + r.h - S(16) - S(50)
            local gap = S(12)
            local kw = math.floor((w - gap - Look.SHADOW_SMALL) / 2)
            local rc = Look.button(bb, x, ky, kw, S(46), spec.cancel_text or _("Cancel"), { size = 12, keep_case = true })
            self:hit(rc, function(p) p:onClose() end)
            local ro = Look.button(bb, x + kw + gap, ky, kw, S(46), spec.ok_text or _("OK"), { size = 12, on = true, keep_case = true })
            self:hit(ro, function(p) p:onClose() if spec.ok then UIManager:nextTick(spec.ok) end end)
            return r.y + r.h - S(20)
        end,
    }
    page:show()
    return page
end

--- A small section title, grey caps with a dotted leader; `right` on the right.
function Page.heading(bb, text, x, y, w, right)
    Look.heading(bb, text, x, y, w, S(22), right)
    return S(22)
end

return Page
