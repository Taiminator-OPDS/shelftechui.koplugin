--[[
Paper texture (Settings → Look): a faint scatter of grey dots on the white
of every screen, as on paper. This is Paper dots' "Random" style (the
paperdots plugin), on its own: dots only where a screen is white, so text,
covers and lines are never touched and a repaint never stacks them.

How: every screen refresh paints the dots into the refreshed rectangle of
the screen's buffer just before it goes to the panel. The pattern is one
256×256 tile of dots (1% of pixels, greys 0x60–0xA0), repeated.

  M.install()   once, at start (main.lua)
  M.on()        is it on (setting "paper_dots")
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local ffi = require("ffi")

local Screen = Device.screen

local M = {}

local TILE, SEED = 256, 12345
local DENSITY, DOT_MIN, DOT_MAX = 1, 0x60, 0xA0
local WHITE = 0xF0

function M.on() return require("bos_settings_store").get("paper_dots") == true end

-- the tile: dots sorted by row
local xs, ys, vs, n
local function build()
    n = math.floor(TILE * TILE * DENSITY / 100)
    local seed = SEED
    local function rand()
        seed = (seed * 16807) % 2147483647
        return seed / 2147483647
    end
    local pts = {}
    for i = 1, n do
        pts[i] = { math.floor(rand() * TILE), math.floor(rand() * TILE), math.floor(DOT_MIN + rand() * (DOT_MAX - DOT_MIN)) }
    end
    table.sort(pts, function(a, b) return a[2] < b[2] end)
    xs, ys, vs = {}, {}, {}
    for i = 1, n do xs[i], ys[i], vs[i] = pts[i][1], pts[i][2], pts[i][3] end
end

-- the first dot at or below row `y`
local function from(y)
    local lo, hi = 1, n + 1
    while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        if ys[mid] < y then lo = mid + 1 else hi = mid end
    end
    return lo
end

local function night()
    local ok, v = pcall(function() return G_reader_settings:isTrue("night_mode") end)
    return ok and v
end

--- Dots in x,y,w,h of the screen's buffer.
local function paint(x, y, w, h)
    local bb = Screen.bb
    if not bb then return end
    local bw, bh = bb:getWidth(), bb:getHeight()
    local x1, y1 = math.max(x or 0, 0), math.max(y or 0, 0)
    local x2, y2 = math.min((x or 0) + (w or bw), bw), math.min((y or 0) + (h or bh), bh)
    if x2 <= x1 or y2 <= y1 then return end
    if not xs then build() end
    -- 8-bit grey (a Kindle's): straight into its memory, rotation by hand
    local direct = bb:getType() == Blitbuffer.TYPE_BB8 and bb.data ~= nil
    local data, stride, pw, ph, rot, inv
    if direct then
        data, stride = ffi.cast("uint8_t*", bb.data), tonumber(bb.stride)
        pw, ph, rot, inv = tonumber(bb.w), tonumber(bb.h), bb:getRotation(), bb:getInverse() == 1
    end
    for ty = math.floor(y1 / TILE), math.floor((y2 - 1) / TILE) do
        local oy = ty * TILE
        for tx = math.floor(x1 / TILE), math.floor((x2 - 1) / TILE) do
            local ox = tx * TILE
            for i = from(y1 - oy), n do
                local py = oy + ys[i]
                if py >= y2 then break end
                local px = ox + xs[i]
                if px >= x1 and px < x2 then
                    if direct then
                        local qx, qy = px, py
                        if rot == 1 then qx, qy = pw - py - 1, px
                        elseif rot == 2 then qx, qy = pw - px - 1, ph - py - 1
                        elseif rot == 3 then qx, qy = py, ph - px - 1 end
                        local o = qy * stride + qx
                        local cur = inv and (255 - data[o]) or data[o]
                        if cur >= WHITE then data[o] = inv and (255 - vs[i]) or vs[i] end
                    elseif bb:getPixel(px, py):getColor8().a >= WHITE then
                        bb:setPixel(px, py, Blitbuffer.Color8(vs[i]))
                    end
                end
            end
        end
    end
end

function M.install()
    if Screen._stui_paper then return end
    Screen._stui_paper = true
    local busy = false
    for _i, base in ipairs({ "refreshFull", "refreshPartial", "refreshFlashPartial", "refreshUI",
            "refreshFlashUI", "refreshFast", "refreshA2", "refreshNoMergePartial" }) do
        for _j, name in ipairs({ base, base .. "Imp" }) do
            local orig = Screen[name]
            if type(orig) == "function" then
                Screen[name] = function(self, x, y, w, h, ...)
                    if busy or not M.on() or night() then return orig(self, x, y, w, h, ...) end
                    busy = true
                    pcall(paint, x, y, w, h)
                    local ok, a, b = pcall(orig, self, x, y, w, h, ...)
                    busy = false
                    if not ok then error(a, 0) end
                    return a, b
                end
            end
        end
    end
end

return M
