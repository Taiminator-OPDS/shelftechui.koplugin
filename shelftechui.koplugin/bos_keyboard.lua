--[[
ShelfTechUI's keyboard.

KOReader's keyboard object stays what text boxes talk to: its layout files
(every language, the shift / symbol / accent layers, the globe key, and the
input methods that wrap the text box), showing and hiding, setLayer,
setKeyboardLayout, addChar and the cursor moves. What it shows and how its
keys behave is ours: one surface (Board) draws all the keys and finds the key
under a finger; a key shows pressed the moment the finger lands, in its own
shape; it types on the tap, its accents come up on a hold (Popup) and
swipes type them as KOReader's do.

The look is a Kindle's: white rounded keys for letters, numbers and the space
bar, grey ones for shift, backspace, return and the like, on a light grey
panel. With KOReader's "Key border" off (Keyboard → Keyboard appearance):
one white board, the keys touching. With its "Compact" on: lower rows,
labels in proportion, no long-press hints in the corners. KOReader's "Flash
keyboard" decides whether keys show being pressed; "Keyboard swipes" whether
swipes type.

While the keyboard is up, the text being typed is drawn in the screen's fast
mode, tidied with one normal redraw when typing pauses.

On as ShelfTechUI comes. Off (Settings → Developer settings → ShelfTechUI
keyboard), and on devices without a touchscreen: KOReader's keyboard as it
comes.

  M.install()   once, at start
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")

local Screen = Device.screen
local M = {}

function M.enabled() return require("bos_settings_store").get("keyboard_look") ~= "koreader" end

local function S(v) return Screen:scaleBySize(v) end

-- the greys
local PANEL = Blitbuffer.Color8(0xD8)     -- behind the keys
local KEY = Blitbuffer.COLOR_WHITE        -- a letter, a number, the space bar
local FUNC = Blitbuffer.Color8(0xB0)      -- shift, backspace, return, SYM…
local ACTIVE = Blitbuffer.Color8(0x80)    -- shift or caps on
local PRESSED = Blitbuffer.Color8(0x50)   -- under the finger
local HINT = Blitbuffer.Color8(0x70)      -- the long-press hint in a corner
-- borderless: one white board; keys that don't type a light grey
local FLAT_FUNC = Blitbuffer.Color8(0xE0)
local FLAT_ACTIVE = Blitbuffer.Color8(0xB0)
local FLAT_PRESSED = Blitbuffer.Color8(0x90)
-- rows (KOReader: 64, compact 48) and labels (KOReader's default 22)
local ROW, COMPACT_ROW, COMPACT_LABEL = 64, 42, 18

local function bordered() return G_reader_settings:nilOrTrue("keyboard_key_border") end
local function compact() return G_reader_settings:isTrue("keyboard_key_compact") end

-- KOReader's icon characters for shift, caps lock and backspace
local SHIFT, CAPS, BKSP = "\u{ED35}", "\u{ED31}", "\u{E76D}"

-- keys that do something rather than type, by label
local FUNC_LABELS = { ["\u{2190}"] = true, ["\u{2192}"] = true, ["\u{2191}"] = true, ["\u{2193}"] = true,
    ["\u{2BA0}"] = true, ["\u{1F310}"] = true, ["\u{2325}"] = true, ["\u{21E7}"] = true, ["\u{232B}"] = true }

local function firstCodepoint(s)
    local b = s:byte(1)
    if not b then return nil end
    if b < 0x80 then return b end
    if b >= 0xF0 then return ((b % 8) * 262144) + ((s:byte(2) % 64) * 4096) + ((s:byte(3) % 64) * 64) + (s:byte(4) % 64) end
    if b >= 0xE0 then return ((b % 16) * 4096) + ((s:byte(2) % 64) * 64) + (s:byte(3) % 64) end
    return ((b % 32) * 64) + (s:byte(2) % 64)
end

local function isFunctionLabel(label, alt_label, icon)
    if icon then return true end
    if type(label) ~= "string" or label == "" then return true end
    if FUNC_LABELS[label] or alt_label == "SYM" then return true end
    local cp = firstCodepoint(label)
    -- (the icon glyphs, shift, backspace…, are in the private-use area)
    if cp and ((cp >= 0xE000 and cp <= 0xF8FF) or cp >= 0xF0000) then return true end
    -- a word on a key ("ABC", "123") rather than a character
    return select(2, label:gsub("[^\128-\191]", "")) > 1
end

local function onScreen(w)
    for _i, e in ipairs(UIManager._window_stack or {}) do
        if e.widget == w then return true end
    end
    return false
end

local function haptic(kind) pcall(Device.performHapticFeedback, Device, kind) end

-- ---------------------------------------------------------------- drawing

local function labelSize(kb)
    local size = G_reader_settings:readSetting("keyboard_key_font_size", 22)
    if kb._stui_compact then size = math.min(size, COMPACT_LABEL) end
    return size
end

--- One key on bb at its rect: its fill (pressed, active, function or
--- plain), its label (shrunk to fit), its hint.
local function paintKey(kb, bb, k, pressed)
    local r = k.rect
    local look = kb._stui_bordered
    local fill
    if pressed then fill = look and PRESSED or FLAT_PRESSED
    elseif k.active then fill = look and ACTIVE or FLAT_ACTIVE
    elseif k.func then fill = look and FUNC or FLAT_FUNC
    else fill = KEY end
    if look then
        -- (the panel behind first: the corners outside the curve)
        bb:paintRect(r.x, r.y, r.w, r.h, PANEL)
        bb:paintRoundedRect(r.x, r.y, r.w, r.h, fill, kb._stui_radius)
    else
        bb:paintRect(r.x, r.y, r.w, r.h, fill)
    end
    local ink = pressed and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    if k.icon then
        local ImageWidget = require("ui/widget/imagewidget")
        local h = math.ceil(Font:getFace("cfont", labelSize(kb)).size * 1.5)
        local img = ImageWidget:new{ file = k.icon, scale_factor = 0, height = h, width = r.w - S(4) }
        local isz = img:getSize()
        img:paintTo(bb, r.x + math.floor((r.w - isz.w) / 2), r.y + math.floor((r.h - isz.h) / 2))
        img:free()
    elseif k.label and k.label ~= "" then
        local size = labelSize(kb)
        local tw
        repeat
            if tw then tw:free() end
            tw = TextWidget:new{ text = k.label, face = Font:getFace("cfont", size), bold = k.bold or false, fgcolor = ink }
            size = size - 1
        until tw:getWidth() <= r.w - 2 * Size.padding.small or size < 8
        local sz = tw:getSize()
        tw:paintTo(bb, r.x + math.floor((r.w - sz.w) / 2), r.y + math.floor((r.h - sz.h) / 2))
        tw:free()
    end
    if k.alt_label and not kb._stui_compact then
        local hint = TextWidget:new{ text = k.alt_label, face = Font:getFace("cfont", math.max(8, labelSize(kb) - 8)),
            fgcolor = pressed and Blitbuffer.COLOR_WHITE or HINT, padding = 0 }
        local hs = hint:getSize()
        hint:paintTo(bb, r.x + r.w - hs.w - S(5), r.y + S(2))
        hint:free()
    end
end

-- ---------------------------------------------------------------- the popup

--- A key's other characters, round where it was held: north, north-east…
--- above, west and east beside the key's own, south below, any extra ones
--- in a row on top. A finger lifted on one types it (or runs its function);
--- a tap on one does too; a tap elsewhere closes it.
local Popup = InputContainer:extend{
    modal = true,
    disable_double_tap = true,
}

function Popup:init()
    local kb, k = self.keyboard, self.key
    local kc = k.key_chars
    local w, h = k.rect.w, k.rect.h
    local gap = kb._stui_gap
    local rows = {
        { kc[2], kc[3], kc[4], f = { kc[5], kc[6], kc[7] } },
        { kc.northwest, kc.north, kc.northeast, f = { kc.northwest_func, kc.north_func, kc.northeast_func } },
        { kc.west, kc[1], kc.east, f = { kc.west_func, false, kc.east_func }, home = true },
        { kc.southwest, kc.south, kc.southeast, f = { kc.southwest_func, kc.south_func, kc.southeast_func } },
    }
    -- (the columns any row uses; rows with nothing left out, but the key's own)
    local used = {}
    for _i, row in ipairs(rows) do
        for c = 1, 3 do if row[c] then used[c] = true end end
    end
    local cols = {}
    for c = 1, 3 do if used[c] then cols[#cols + 1] = c end end
    local keep = {}
    for _i, row in ipairs(rows) do
        if row.home or row[1] or row[2] or row[3] then keep[#keep + 1] = row end
    end
    local home_row, home_col
    for ri, row in ipairs(keep) do if row.home then home_row = ri end end
    for ci, c in ipairs(cols) do if c == 2 then home_col = ci end end
    home_col = home_col or 1
    local pw = #cols * w + (#cols + 1) * gap
    local ph = #keep * h + (#keep + 1) * gap
    -- placed so its key's own cell sits over the key held
    local x = k.rect.x - gap - (home_col - 1) * (w + gap)
    local y = k.rect.y - gap - (home_row - 1) * (h + gap)
    x = math.max(0, math.min(Screen:getWidth() - pw, x))
    y = math.max(0, math.min(Screen:getHeight() - ph, y))
    self.dimen = Geom:new{ x = x, y = y, w = pw, h = ph }
    self.cells = {}
    for ri, row in ipairs(keep) do
        for ci, c in ipairs(cols) do
            local v = row[c]
            if row.home and c == 2 then v = kc[1] end
            if v then
                local ch = type(v) == "table" and v.key or v
                local fn = row.f[c] or (row.home and c == 2 and nil)
                self.cells[#self.cells + 1] = {
                    rect = Geom:new{ x = x + gap + (ci - 1) * (w + gap), y = y + gap + (ri - 1) * (h + gap), w = w, h = h },
                    label = type(v) == "table" and v.label or ch, icon = type(v) == "table" and v.icon or nil,
                    bold = type(v) == "table" and v.bold or nil,
                    char = ch, fn = fn,
                }
            end
        end
    end
    local range = function() return Screen:getSize() end
    self.ges_events = {
        PTap = { GestureRange:new{ ges = "tap", range = range } },
        PRelease = { GestureRange:new{ ges = "hold_release", range = range } },
        PPanRelease = { GestureRange:new{ ges = "pan_release", range = range } },
        PPan = { GestureRange:new{ ges = "pan", range = range } },
        PSwipe = { GestureRange:new{ ges = "swipe", range = range } },
    }
end

function Popup:cellAt(pos)
    if not pos then return nil end
    for _i, c in ipairs(self.cells) do
        if pos.x >= c.rect.x and pos.x < c.rect.x + c.rect.w and pos.y >= c.rect.y and pos.y < c.rect.y + c.rect.h then return c end
    end
end

function Popup:paintTo(bb)
    local kb = self.keyboard
    local d = self.dimen
    bb:paintRect(d.x, d.y, d.w, d.h, kb._stui_bordered and PANEL or KEY)
    bb:paintBorder(d.x, d.y, d.w, d.h, Size.border.default, Blitbuffer.COLOR_DARK_GRAY)
    for _i, c in ipairs(self.cells) do paintKey(kb, bb, c, c == self.over) end
end

function Popup:choose(cell)
    self.keyboard._stui_ignore_release = nil
    UIManager:close(self)
    if not cell or not (cell.fn or cell.char) then return end
    haptic("KEYBOARD_TAP")
    if cell.fn then cell.fn()
    else
        local kb = self.keyboard
        kb:addChar(cell.char)
        kb:stuiAfterChar()
    end
end

function Popup:onPTap(_, ges) self:choose(self:cellAt(ges.pos)) return true end
function Popup:onPSwipe(_, ges) self:choose(self:cellAt(ges.pos)) return true end
function Popup:onPRelease(_, ges)
    -- (the release of the hold that opened it, where nothing moved: the
    -- popup stays up to tap)
    if not self.moved then self.keyboard._stui_ignore_release = nil return true end
    self:choose(self:cellAt(ges.pos))
    return true
end
Popup.onPPanRelease = function(self, _, ges)
    self:choose(self:cellAt(ges.pos))
    return true
end
function Popup:onPPan(_, ges)
    self.moved = true
    local c = self:cellAt(ges.pos)
    if c ~= self.over then
        self.over = c
        UIManager:widgetRepaint(self, self.dimen.x, self.dimen.y)
        UIManager:setDirty(nil, "fast", self.dimen)
    end
    return true
end
function Popup:onCloseWidget()
    UIManager:setDirty(nil, "ui", self.dimen)
end

-- ---------------------------------------------------------------- the board

--- The keys of the layer showing, drawn and touched as one.
local Board = InputContainer:extend{}

function Board:init()
    local d = self.dimen
    local range = function() return self.dimen end
    self.ges_events = {
        BTouch = { GestureRange:new{ ges = "touch", range = range } },
        BTap = { GestureRange:new{ ges = "tap", range = range } },
        BHold = { GestureRange:new{ ges = "hold", range = range } },
        BHoldRelease = { GestureRange:new{ ges = "hold_release", range = range } },
        BPanRelease = { GestureRange:new{ ges = "pan_release", range = range } },
        BSwipe = { GestureRange:new{ ges = "swipe", range = range } },
    }
    self.dimen = Geom:new{ x = 0, y = 0, w = d.w, h = d.h }
end

function Board:getSize() return Geom:new{ w = self.dimen.w, h = self.dimen.h } end

function Board:paintTo(bb, x, y)
    -- (key rects are kept on screen: moved with the board when it moves;
    -- where it was is its own, as the keyboard's paint resets dimen's)
    local dx, dy = x - (self._px or 0), y - (self._py or 0)
    if dx ~= 0 or dy ~= 0 then
        for _i, k in ipairs(self.keys) do k.rect.x, k.rect.y = k.rect.x + dx, k.rect.y + dy end
    end
    self._px, self._py = x, y
    self.dimen.x, self.dimen.y = x, y
    local kb = self.keyboard
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, kb._stui_bordered and PANEL or KEY)
    if not kb._stui_bordered then bb:paintRect(x, y, self.dimen.w, Size.border.default, Blitbuffer.COLOR_DARK_GRAY) end
    for _i, k in ipairs(self.keys) do paintKey(kb, bb, k, k == self.down) end
end

--- The key under a point: the one whose rect (with half the gap round it)
--- holds it, else the nearest in that row.
function Board:keyAt(pos)
    if not pos then return nil end
    local half = math.ceil(self.keyboard._stui_gap / 2) + 1
    local best, bd
    for _i, k in ipairs(self.keys) do
        local r = k.rect
        if pos.x >= r.x - half and pos.x < r.x + r.w + half and pos.y >= r.y - half and pos.y < r.y + r.h + half then return k end
        if pos.y >= r.y - half and pos.y < r.y + r.h + half then
            local dd = math.min(math.abs(pos.x - r.x), math.abs(pos.x - (r.x + r.w)))
            if not bd or dd < bd then best, bd = k, dd end
        end
    end
    return best
end

--- A key drawn again on the screen, alone, and shown in the fast mode.
function Board:redrawKey(k, pressed)
    if not (k and onScreen(self.keyboard)) then return end
    paintKey(self.keyboard, Screen.bb, k, pressed)
    UIManager:setDirty(nil, "fast", k.rect)
end

function Board:press(k)
    if not k or not self.keyboard._stui_flash then return end
    self.down = k
    pcall(function()
        self:redrawKey(k, true)
        UIManager:forceRePaint()
    end)
    -- (a touch that turns into nothing: let go of it anyway)
    if self._release then UIManager:unschedule(self._release) end
    self._release = function() self:release() end
    UIManager:scheduleIn(1.5, self._release)
end

function Board:release()
    local k = self.down
    if not k then return end
    self.down = nil
    if self._release then UIManager:unschedule(self._release) self._release = nil end
    self:redrawKey(k, false)
    -- (the grey keys drawn properly once typing pauses)
    local kb = self.keyboard
    if kb._stui_clean then UIManager:unschedule(kb._stui_clean) end
    kb._stui_clean = function()
        if onScreen(kb) and kb.dimen then UIManager:setDirty(kb, "ui", kb.dimen) end
    end
    UIManager:scheduleIn(0.9, kb._stui_clean)
end

function Board:onBTouch(_, ges)
    self:press(self:keyAt(ges.pos))
    return false
end

function Board:onBTap(_, ges)
    local k = self.down or self:keyAt(ges.pos)
    self.keyboard.ignore_first_hold_release = false
    haptic("KEYBOARD_TAP")
    -- (the key back before what it does: a layer change draws anew anyway)
    self:release()
    if k then self.keyboard:stuiTap(k) end
    return true
end

function Board:onBHold(_, ges)
    local k = self.down or self:keyAt(ges.pos)
    self:release()
    if not k then return true end
    haptic("LONG_PRESS")
    self.held = k
    self.keyboard:stuiHold(k)
    return true
end

function Board:onBHoldRelease(_, ges)
    local k = self.held
    self.held = nil
    local kb = self.keyboard
    if kb._stui_ignore_release then kb._stui_ignore_release = nil return true end
    if kb.ignore_first_hold_release then kb.ignore_first_hold_release = false return true end
    -- (a hold on a key with nothing for a hold: it types, on letting go)
    k = k or self:keyAt(ges.pos)
    if k then kb:stuiTap(k) end
    return true
end

function Board:onBPanRelease(_, ges)
    self:release()
    local kb = self.keyboard
    if kb._stui_ignore_release then kb._stui_ignore_release = nil return true end
    if kb.ignore_first_hold_release then kb.ignore_first_hold_release = false return true end
    local k = self:keyAt(ges.pos)
    if k then kb:stuiTap(k) end
    return true
end

function Board:onBSwipe(_, ges)
    local k = self.down or self:keyAt(ges.pos)
    self:release()
    if not k then return true end
    haptic("KEYBOARD_TAP")
    local kb = self.keyboard
    if G_reader_settings:isFalse("keyboard_swipes_enabled") then kb:stuiTap(k) return true end
    kb:stuiSwipe(k, ges.direction)
    return true
end

-- ---------------------------------------------------------------- keys

--- What a key does, from its layer's entry in the layout (KOReader's rules).
local function makeKey(kb, def, kc_raw, width)
    local key, label, alt_label, key_chars, wf
    if type(kc_raw) == "table" then
        key, label, alt_label, wf = kc_raw[1], kc_raw.label, kc_raw.alt_label, kc_raw.width
        key_chars = kc_raw
    else
        key = kc_raw
    end
    label = label or def.label or key
    local k = { def = def, key = key, label = label, alt_label = alt_label or def.alt_label, key_chars = key_chars,
        icon = def.icon, bold = def.bold, width = wf or def.width or width }
    local L = label
    if kb.symbolmode_keys[L] ~= nil then k.kind = "sym"
    elseif kb.shiftmode_keys[L] ~= nil or kb.shiftmode_keys[key] ~= nil then
        k.kind = "shift"
        k.releasable = (key or L) == SHIFT -- (shift for one letter, not caps lock)
    elseif kb.utf8mode_keys[L] ~= nil then k.kind = "globe"
    elseif kb.umlautmode_keys[L] ~= nil then k.kind = "umlaut"
    elseif L == BKSP then k.kind = "bksp"
    elseif L == "\u{2190}" then k.kind = "left"
    elseif L == "\u{2192}" then k.kind = "right"
    elseif L == "\u{2191}" then k.kind = "up"
    elseif L == "\u{2193}" then k.kind = "down"
    else k.kind = "char" end
    k.func = k.kind ~= "char" or isFunctionLabel(L, k.alt_label, k.icon)
    -- (the space bar types, white and blank, as a Kindle's; return is grey)
    if k.kind == "char" and key == " " then k.func, k.label = false, "" end
    -- the layer keys show when they're on
    if (k.kind == "shift" and kb.shiftmode) or (k.kind == "sym" and kb.symbolmode) or (k.kind == "umlaut" and kb.umlautmode) then
        k.active = true
    end
    return k
end

--- The layer's keys, laid out as KOReader lays them: rows centred, each
--- key its width factor of the first row's key, a gap between.
local function buildKeys(kb)
    local KEYS = kb.KEYS
    local gap, pad = kb._stui_gap, kb.padding or 0
    local W, H = kb.width, kb.height
    local ncols = #KEYS[1]
    local base_w = math.floor((W - (ncols + 1) * gap - 2 * pad) / ncols)
    local base_h = math.floor((H - (#KEYS + 1) * gap - 2 * pad) / #KEYS)
    local keys = {}
    local y = pad + gap
    for i = 1, #KEYS do
        local row = {}
        local row_w = 0
        for j = 1, #KEYS[i] do
            local def = KEYS[i][j]
            local k = makeKey(kb, def, def[kb.keyboard_layer], KEYS[i].width or 1.0)
            -- caps lock showing (KOReader's rule)
            if k.kind == "shift" and k.label == SHIFT and kb.shiftmode and (not kb.release_shift or kb.symbolmode) then
                k.key, k.label = k.label, CAPS
            end
            k.w = math.floor((base_w + gap) * (k.width or 1.0)) - gap
            row_w = row_w + k.w + (j > 1 and gap or 0)
            row[#row + 1] = k
        end
        local x = math.floor((W - row_w) / 2)
        for _j, k in ipairs(row) do
            k.rect = Geom:new{ x = x, y = y, w = k.w, h = base_h }
            x = x + k.w + gap
            keys[#keys + 1] = k
        end
        y = y + base_h + gap
    end
    return keys
end

-- ---------------------------------------------------------------- install

local function installKeyboard(VK)
    local orig_addKeys = VK.addKeys

    -- Showing, hiding or switching layers, KOReader flashes the keyboard's
    -- area white: ours redraws its keys clean, so a plain refresh (a flash
    -- once its refresh reached the keyboard, not the top of the screen)
    local orig_refresh = VK._refresh
    VK._refresh = function(self, want_flash, fullscreen)
        if self._stui_board then want_flash = false end
        return orig_refresh(self, want_flash, fullscreen)
    end

    VK.addKeys = function(self, ...)
        if not M.enabled() or not Device:isTouchDevice() then return orig_addKeys(self, ...) end
        self:free()
        self._stui_bordered = bordered()
        self._stui_compact = compact()
        self._stui_flash = G_reader_settings:nilOrTrue("flash_keyboard")
        self._stui_radius = self._stui_compact and S(7) or S(10)
        self._stui_gap = self._stui_bordered and (self._stui_compact and Size.padding.small or Size.padding.default) or 0
        self.key_padding = self._stui_gap
        self.padding = self._stui_compact and 0 or Size.padding.small
        self.height = S((self._stui_compact and COMPACT_ROW or ROW) * #self.KEYS)
        -- (D-pad focus isn't used on touch: an empty layout)
        self.layout = {}
        local board = Board:new{ keyboard = self, dimen = Geom:new{ w = self.width, h = self.height } }
        board.keys = buildKeys(self)
        local BottomContainer = require("ui/widget/container/bottomcontainer")
        self[1] = BottomContainer:new{ dimen = Screen:getSize(), board }
        self._stui_board = board
        -- (the board's own box, as KOReader points it at its frame: placed
        -- when painted, so the keyboard's refresh is where it's drawn, not
        -- the top of the screen, which left it unseen on e-ink)
        self.dimen = board.dimen
    end

    --- A key tapped: what KOReader's key does on a tap.
    VK.stuiTap = function(self, k)
        local kind = k.kind
        if kind == "char" then
            if not k.key then return end
            self:addChar(k.key)
            self:stuiAfterChar()
        elseif kind == "shift" then
            self.release_shift = k.releasable
            self:setLayer("Shift")
        elseif kind == "sym" then self:setLayer("Sym")
        elseif kind == "umlaut" then self:setLayer("Äéß")
        elseif kind == "globe" then
            self:onSwitchingKeyboardLayout()
            local current = G_reader_settings:readSetting("keyboard_layout")
            local default = G_reader_settings:readSetting("keyboard_layout_default")
            local layouts = G_reader_settings:readSetting("keyboard_layouts", {})
            local idx = util.arrayContains(layouts, current)
            local nxt
            if idx then idx = idx == #layouts and 1 or idx + 1
            elseif default and current ~= default then nxt = default
            else idx = 1 end
            self:setKeyboardLayout(nxt or layouts[idx] or "en")
        elseif kind == "bksp" then self:delChar()
        elseif kind == "left" then self:leftChar()
        elseif kind == "right" then self:rightChar()
        elseif kind == "up" then self:upLine()
        elseif kind == "down" then self:downLine()
        end
    end

    --- After a character: a one-shot shift goes off.
    VK.stuiAfterChar = function(self)
        if self.shiftmode and not self.symbolmode and self.release_shift then self:setLayer("Shift") end
    end

    --- A key held.
    VK.stuiHold = function(self, k)
        local kind = k.kind
        if kind == "char" then
            if k.key_chars then
                self._stui_ignore_release = true
                local p = Popup:new{ keyboard = self, key = k }
                UIManager:show(p)
                UIManager:setDirty(nil, "ui", p.dimen)
            end
            -- (nothing to offer: it types when the finger lifts)
        elseif kind == "shift" then
            self._stui_ignore_release = true
            if k.releasable then self.release_shift = false end
            self:setLayer("Shift")
        elseif kind == "globe" then
            self._stui_ignore_release = true
            self:onSwitchingKeyboardLayout()
            local function dialog()
                local KeyboardLayoutDialog = require("ui/widget/keyboardlayoutdialog")
                local holder = { keyboard = self }
                holder.keyboard_layout_dialog = KeyboardLayoutDialog:new{ parent = holder, keyboard_state = {} }
                UIManager:show(holder.keyboard_layout_dialog)
            end
            -- (two or more layouts on: them round the key, ⋮ for all;
            -- else the list)
            local layouts = G_reader_settings:readSetting("keyboard_layouts", {})
            if #layouts < 2 then return dialog() end
            local kc = { { label = "\u{1F310}" }, east = { label = "\u{22EE}" }, east_func = dialog }
            for i, dir in ipairs({ "northeast", "north", "northwest", "west" }) do
                local lang = layouts[i]
                if lang then
                    kc[dir] = lang:sub(1, 2)
                    kc[dir .. "_func"] = function() self:setKeyboardLayout(lang) end
                end
            end
            local p = Popup:new{ keyboard = self, key = { rect = k.rect, key_chars = kc } }
            UIManager:show(p)
            UIManager:setDirty(nil, "ui", p.dimen)
        elseif kind == "bksp" then
            self._stui_ignore_release = true
            self:delToStartOfLine()
        elseif kind == "left" then self._stui_ignore_release = true self:goToStartOfLine()
        elseif kind == "right" then self._stui_ignore_release = true self:goToEndOfLine()
        elseif kind == "up" then self._stui_ignore_release = true self:scrollUp()
        elseif kind == "down" then self._stui_ignore_release = true self:scrollDown()
        else
            -- (sym, accents: nothing for a hold)
            self._stui_ignore_release = true
        end
    end

    --- A key swiped: its character in that direction (KOReader's rule).
    VK.stuiSwipe = function(self, k, dir)
        if k.kind == "bksp" then
            if dir == "west" then self:delWord(true) elseif dir == "north" then self:delWord() end
            return
        end
        if k.kind ~= "char" or not k.key_chars then return self:stuiTap(k) end
        local fn = k.key_chars[dir .. "_func"]
        if fn then return fn() end
        local s = k.key_chars[dir] or k.key
        if type(s) == "table" and s.key then s = s.key end
        if s then
            self:addChar(s)
            self:stuiAfterChar()
        end
    end
end

-- the text being typed: the fast refresh, then one normal redraw
local function installTyping()
    local okI, InputText = pcall(require, "ui/widget/inputtext")
    if not (okI and type(InputText) == "table") or InputText._stui_quick then return end
    InputText._stui_quick = true
    local orig_init = InputText.initTextBox
    InputText.initTextBox = function(self, ...)
        local typing = M.enabled() and not self.for_measurement_only and self.keyboard
            and self.isKeyboardVisible and self:isKeyboardVisible()
        if not typing then return orig_init(self, ...) end
        local sd = UIManager.setDirty
        UIManager.setDirty = function(um, w, mode, region, ...)
            if mode == "ui" then
                mode = "fast"
            elseif type(mode) == "function" then
                local m = mode
                mode = function()
                    local t, r, d = m()
                    if t == "ui" then t = "fast" end
                    return t, r, d
                end
            end
            return sd(um, w, mode, region, ...)
        end
        local ok, err = pcall(orig_init, self, ...)
        UIManager.setDirty = sd
        if not ok then error(err, 0) end
        if self._stui_clean then UIManager:unschedule(self._stui_clean) end
        self._stui_clean = function()
            if self.dimen and self.dimen.x and self.parent then
                UIManager:setDirty(self.parent, "ui", self.dimen)
            end
        end
        UIManager:scheduleIn(0.9, self._stui_clean)
    end
end

function M.install()
    local okK, VK = pcall(require, "ui/widget/virtualkeyboard")
    if okK and type(VK) == "table" and not VK._stui_keyboard then
        VK._stui_keyboard = true
        installKeyboard(VK)
    end
    installTyping()
    logger.dbg("ShelfTechUI: keyboard installed")
end

M._Board, M._Popup = Board, Popup -- (for tests)

return M
