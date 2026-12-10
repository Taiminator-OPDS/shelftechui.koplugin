--[[
The status bar on Bookshelf home: Kobo-style chips across the top,
right-aligned, just above Bookshelf's own status line.

Which chips, their order and their long-press come from Settings →
ShelfTechUI → Home status bar (bos_controls). By default:

    ☼  Light      a menu under the chip: brightness, warmth, night mode
    ⌔  Wi-Fi      a menu: on/off, status, choose a network   (filled while on)
    ⚙  Settings   the Settings app

A chip stays filled while its menu is open.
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

return StatusBar
