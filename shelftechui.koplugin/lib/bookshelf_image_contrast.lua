-- lib/bookshelf_image_contrast.lua
--
-- Image contrast (Settings > Image contrast):
--
--   Contrast boost        covers: deeper shadows and mid-tones, highlights
--                         kept.
--
-- Applied ONCE to a picture the shelf already decodes and keeps (a scaled
-- cover entering ScaledCoverCache), never per paint: blending on a Kindle framebuffer is slow
-- memory (~650 ms full screen on a PW5 against ~23 ms in a copy). The disk
-- copies stay raw, so a change needs no cache rebuild, only the copies in
-- memory dropped (flushForeground).
--
-- All values are day-mode pixels: covers are inverted for night after this.

local M = {}

M.BOOST_KEY = "image_contrast_boost"         -- 0..100, default 0

-- The store is required on use: nothing here may cost a settings read at load.
local function pct(key, lo)
    local ok, S = pcall(require, "lib/bookshelf_settings_store")
    local v = ok and S and S.read and tonumber(S.read(key, 0)) or 0
    return math.max(lo, math.min(100, v)) / 100
end

-- boost() -> 0..1
function M.boost() return pct(M.BOOST_KEY, 0) end

-- ── Curves (pure) ─────────────────────────────────────────────────────────

-- boostLUT(lo, med, hi, s) -> lut[0..255] for a picture whose 1st percentile,
-- median and 99th percentile greys are lo, med, hi, at strength s (0..1).
--
-- Contrast around the picture's own median, which stays where it is, so the
-- picture as a whole is no lighter or darker:
--   below it, a gamma curve (1 + 2s) pinned at black and the median: the
--   shadows and mid-tones go deeper;
--   above it, a lift c * (i - med) * (255 - i) / (255 - med), c = s (at
--   most 0.9), pinned at the median and white: the light parts go lighter.
--   Its slope at white is 1 - c, never flat, so the greys nearest white
--   keep a share of their gaps (white lettering on a pale ground merged
--   under a curve that rolled off into white: PW5 trial).
-- Darks only darken and lights only lighten, on any picture. A dark
-- ornament (median ~13 in the Halloween pack) has little to darken: its
-- contrast comes from the lift. The first curve, an S normalised over
-- 0..255, pulled every median toward mid-grey instead: a dark ornament's
-- greys were lifted (40 > 83 at 35%) and a pale one's crushed (150 > 43).
-- lo and hi are kept for callers; the curve needs only the median.
function M.boostLUT(lo, med, hi, s)
    local lut = {}
    if s <= 0 then
        for i = 0, 255 do lut[i] = i end
        return lut
    end
    s = math.min(1, s)
    local g = 1 + 2 * s
    local c = math.min(0.9, s)
    local m = math.max(1, math.min(254, med or 128))
    for i = 0, 255 do
        local v
        if i < m then
            v = m * (i / m) ^ g
        else
            v = i + c * (i - m) * (255 - i) / (255 - m)
        end
        lut[i] = math.max(0, math.min(255, math.floor(v + 0.5)))
    end
    return lut
end

-- shiftRGB(r, g, b, lut) -> r, g, b: a colour pixel moved in brightness only.
-- A curve per channel also spreads the channels apart (more saturation) and
-- clips them unevenly (hue shifts): yellows went acid on the colour rig.
local function luma(r, g, b) return math.floor((r * 77 + g * 150 + b * 29) / 256) end
local function clamp(v) return v < 0 and 0 or (v > 255 and 255 or v) end
-- ── Buffers (KOReader's ffi) ──────────────────────────────────────────────

local BPP = { [1] = 1, [2] = 2, [4] = 3, [5] = 4 }   -- BB8, BB8A, RGB24, RGB32
local GREY = { [1] = true, [2] = true }
local function bytes(bb)
    local bpp = BPP[bb:getType()]
    if not bpp then return nil end
    local ffi = require("ffi")
    return ffi.cast("uint8_t *", bb.data), bpp, tonumber(bb.w), tonumber(bb.h), tonumber(bb.stride)
end

-- levels(bb) -> lo, med, hi: the 1st, 50th and 99th percentile greys of a
-- sample, ignoring see-through pixels (an ornament's surround, which is
-- stored black, would read as half the picture).
function M.levels(bb)
    local p, bpp, w, h, stride = bytes(bb)
    if not p then return nil end
    local grey = GREY[bb:getType()]
    local hist, n = {}, 0
    for i = 0, 255 do hist[i] = 0 end
    local step = math.max(1, math.floor(math.sqrt(w * h / 20000)))
    for y = 0, h - 1, step do
        local row = p + y * stride
        for x = 0, w - 1, step do
            local q = row + x * bpp
            if bpp == 1 or bpp == 3 or q[bpp - 1] >= 128 then
                local v = grey and q[0] or luma(q[0], q[1], q[2])
                hist[v] = hist[v] + 1
                n = n + 1
            end
        end
    end
    if n == 0 then return nil end
    local function at(f)
        local target, acc = f * n, 0
        for i = 0, 255 do
            acc = acc + hist[i]
            if acc >= target then return i end
        end
        return 255
    end
    return at(0.01), at(0.5), at(0.99)
end

-- applyLUT(bb, lut): in place; grey values through the table, colour pixels
-- by shiftRGB's rule. Alpha is left alone.
function M.applyLUT(bb, lut)
    local p, bpp, w, h, stride = bytes(bb)
    if not p then return false end
    local L = require("ffi").new("int16_t[256]")
    for i = 0, 255 do L[i] = lut[i] end
    local rshift = require("bit").rshift
    local grey = GREY[bb:getType()]
    for y = 0, h - 1 do
        local row = p + y * stride
        if bpp == 1 then
            for x = 0, w - 1 do row[x] = L[row[x]] end
        elseif grey then
            for x = 0, w - 1 do
                local q = row + x * bpp
                q[0] = L[q[0]]
            end
        else
            for x = 0, w - 1 do
                local q = row + x * bpp
                local r, g, b = q[0], q[1], q[2]
                local y0 = rshift(r * 77 + g * 150 + b * 29, 8)
                local d = L[y0] - y0
                if d ~= 0 then
                    r, g, b = r + d, g + d, b + d
                    q[0] = r < 0 and 0 or (r > 255 and 255 or r)
                    q[1] = g < 0 and 0 or (g > 255 and 255 or g)
                    q[2] = b < 0 and 0 or (b > 255 and 255 or b)
                end
            end
        end
    end
    return true
end

-- ── Foreground ────────────────────────────────────────────────────────────

-- boostImage(bb) -> true when bb was changed. Once per buffer: a cached
-- cover is handed back by put() many times, and is boosted only on the way
-- in. Keyed weakly, so a freed buffer takes its mark with it.
--
-- A COPY of a boosted picture (a cached cover scaled up for a bigger slot, a
-- collage made from cached covers) is boosted already: derive() passes the
-- mark on, so the copy is not boosted a second time, and the cover cache
-- does not write it to disk as if it were raw (isBoosted).
local boosted = setmetatable({}, { __mode = "k" })
function M.isBoosted(bb) return bb ~= nil and boosted[bb] == true end
function M.markBoosted(bb) if bb then boosted[bb] = true end end
function M.derive(src, copy)
    if copy and M.isBoosted(src) then boosted[copy] = true end
    return copy
end
function M.boostImage(bb)
    local s = M.boost()
    if s <= 0 or not bb or boosted[bb] then return false end
    boosted[bb] = true
    local ok, changed = pcall(function()
        local lo, med, hi = M.levels(bb)
        if not lo then return false end
        return M.applyLUT(bb, M.boostLUT(lo, med, hi, s))
    end)
    return ok and changed or false
end

-- spineLook(look, max_luma) -> the spine's fill with the boost applied.
-- Sampled spines sit in a narrow band of dark greys under the ceiling that
-- keeps their light titles legible (about 55..max_luma on real covers), so
-- neighbours look alike on 16 greys. The band is stretched DOWN toward
-- black with the ceiling fixed (spreading it both ways sent the lighter
-- half to the ceiling, all one grey); r, g, b scale together, hue kept.
local spread = setmetatable({}, { __mode = "k" })
-- flushForeground(): drop what holds boosted pictures in memory, so the
-- next paint makes them again at the current strength from the raw disk
-- copies. Called when the boost changes.
function M.flushForeground()
    local ok, C = pcall(require, "lib/bookshelf_scaled_cover_cache")
    if ok and C and C.dropMemory then pcall(C.dropMemory, C) end
    -- Custom cover images are boosted in ImageSource's own cache.
    local ok_i, I = pcall(require, "lib/bookshelf_image_source")
    if ok_i and I and I.invalidateCache then pcall(I.invalidateCache) end
end

return M
