--[[
KOReader's keyboard, in ShelfTechUI's look.

Everything it does stays KOReader's: its layouts (every language, shift,
symbols, accents, the globe key, input methods), typing on a tap, accents
on a hold, swipes, and its refreshes (it flashes as it comes up and goes, so
the e-ink panel keeps no ghost of it). Only its look changes, and in pure
black and white so the fast refresh mode it shows a press in draws it as it
is: white keys with rounded corners and a black outline on a white board; a
pressed key fills black within its own rounded shape (KOReader's inverts
its square).

While the keyboard is up, the text being typed is drawn in the screen's fast
mode, tidied with one normal redraw when typing pauses.

On as ShelfTechUI comes. Off (Settings → Developer settings → ShelfTechUI
keyboard): KOReader's keyboard as it comes.

  M.install()   once, at start
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Screen = Device.screen
local M = {}
local WHITE, BLACK = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK

function M.enabled() return require("bos_settings_store").get("keyboard_look") ~= "koreader" end

local function S(v) return Screen:scaleBySize(v) end
-- (a colour compared with nil errors: only colours are compared)
local function grey(c) return type(c) == "cdata" and c == Blitbuffer.COLOR_LIGHT_GRAY end
local function on() return M.enabled() and Device:isTouchDevice() end

-- the grey panels behind the keys (the board, an accent pop-up's): white
local function whiten(w, depth)
    if type(w) ~= "table" or depth > 4 then return end
    if w.bordersize ~= nil and not w._stui_key and grey(w.background) then
        w.background = WHITE
    end
    for _i, c in ipairs(w) do whiten(c, depth + 1) end
end

-- a key's rounded corners, painted back to the board's white after its square
-- was turned black
local function corners(bb, x, y, w, h, r)
    for yy = 0, r - 1 do
        local d = r - math.floor(math.sqrt(r * r - (r - yy - 0.5) ^ 2) + 0.5)
        if d > 0 then
            bb:paintRect(x, y + yy, d, 1, WHITE)
            bb:paintRect(x + w - d, y + yy, d, 1, WHITE)
            bb:paintRect(x, y + h - 1 - yy, d, 1, WHITE)
            bb:paintRect(x + w - d, y + h - 1 - yy, d, 1, WHITE)
        end
    end
end

local function installLook(VK)
    local Key = VK.VirtualKey
    if not Key then
        for i = 1, 60 do
            local n, v = debug.getupvalue(VK.addKeys, i)
            if not n then break end
            if n == "VirtualKey" then Key = v break end
        end
    end
    if not Key then logger.warn("ShelfTechUI: no VirtualKey in this KOReader; its keyboard keeps its look") return end

    local orig_init = Key.init
    Key.init = function(self, ...)
        local r = orig_init(self, ...)
        if on() then
            local f = self[1]
            f._stui_key = true
            f.bordersize = math.max(2, S(1.5))
            f.color = BLACK
            f.radius = S(9)
            -- (shift or symbols on: its key grey, as KOReader shows it)
            if not grey(f.background) then f.background = WHITE end
            -- pressed: black within the key's own rounded shape (the frame is
            -- what KOReader redraws for a press)
            local key, frame_paint = self, f.paintTo
            f.paintTo = function(frame, bb, x, y)
                frame_paint(frame, bb, x, y)
                if key._stui_down then
                    local sz = frame:getSize()
                    bb:invertRect(x, y, sz.w, sz.h)
                    corners(bb, x, y, sz.w, sz.h, S(9))
                end
            end
        end
        return r
    end
    local orig_invert = Key.invert
    Key.invert = function(self, invert, hold)
        if not on() then return orig_invert(self, invert, hold) end
        self._stui_down = invert or nil
        self[1].inner_bordersize = 0
        self:update_keyboard(hold, true)
    end

    local orig_addKeys = VK.addKeys
    VK.addKeys = function(self, ...)
        -- (a gap round each key, as a phone keyboard's: the rounded keys
        -- stand apart rather than touch)
        if on() then self.key_padding = S(6) end
        local r = orig_addKeys(self, ...)
        if on() then whiten(self[1], 0) end
        return r
    end
    -- (the accent pop-up: made in the key's init)
    local Popup
    for i = 1, 60 do
        local n, v = debug.getupvalue(orig_init, i)
        if not n then break end
        if n == "VirtualKeyPopup" then Popup = v break end
    end
    if Popup and Popup.init then
        local orig_pinit = Popup.init
        Popup.init = function(self, ...)
            local r = orig_pinit(self, ...)
            if on() then whiten(self, 0) end
            return r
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
        local ok, err = pcall(installLook, VK)
        if not ok then logger.warn("ShelfTechUI: keyboard look:", err) end
    end
    installTyping()
end

return M
