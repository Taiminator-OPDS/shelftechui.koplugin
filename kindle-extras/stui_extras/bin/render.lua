--[[
ShelfTechUI Kindle extras: the pictures, made on the Kindle at its own size.

Run by extras.sh with KOReader's LuaJIT from KOReader's folder (its image
tools: MuPDF to read and scale, lodepng to write):

  cd /mnt/us/koreader && ./luajit .../bin/render.lua <job> <args...>

  fit    MASTER REF OUT     MASTER scaled to REF's size (kept in proportion,
                            centred on paper): a picture of ours in place of
                            one of Amazon's, the same size as Amazon's
  over   LAYER BASE OUT     LAYER (grey + alpha) scaled to BASE's size and
                            painted over BASE: the graffiti on this Kindle's
                            own power-off picture (only the paint ships;
                            Amazon's message under the logo goes)
  anim   ART REF OUTDIR     the boot animation for REF's size: its strips
                            (ART/anim, listed in anim.txt) and loading lines
                            scaled, anim.txt with the new places, and geom
                            (the loading line's place, a pixel to watch)

The art is drawn for a 1236 x 1648 screen (Kindle Paperwhite 5). Exit 0 when
done, 1 with a message on failure.
]]

require("setupkoenv")
local Blitbuffer = require("ffi/blitbuffer")
local mupdf = require("ffi/mupdf")

local MW, MH = 1236, 1648

local function die(msg) io.stderr:write("render: ", msg, "\n") os.exit(1) end

-- a picture, read (nil when it can't be)
local function load(path, w, h)
    local ok, bb = pcall(mupdf.renderImageFile, path, w, h)
    if not ok or not bb then return nil end
    return bb
end

local function size(path)
    local bb = load(path) or die("can't read " .. path)
    local w, h = bb:getWidth(), bb:getHeight()
    bb:free()
    return w, h
end

-- grey, 8 bits: what eips shows best
local function save(bb, path)
    local g = Blitbuffer.new(bb:getWidth(), bb:getHeight(), Blitbuffer.TYPE_BB8)
    g:blitFrom(bb, 0, 0, 0, 0, bb:getWidth(), bb:getHeight())
    g:writePNG(path)
    g:free()
end

-- the factor and offsets that fit the art's screen into w x h
local function fitting(w, h)
    local s = math.min(w / MW, h / MH)
    return s, math.floor((w - MW * s) / 2 + 0.5), math.floor((h - MH * s) / 2 + 0.5)
end
local function r(v) return math.floor(v + 0.5) end

local job = arg[1]
if job == "fit" then
    local master, ref, out = arg[2], arg[3], arg[4]
    local w, h = size(ref)
    local mw, mh = size(master)
    -- (a full-screen master to a full-screen picture by the screen's factor;
    -- anything else by its own)
    local s = math.min(w / mw, h / mh)
    local sw, sh = math.max(1, r(mw * s)), math.max(1, r(mh * s))
    local pic = load(master, sw, sh) or die("can't read " .. master)
    local page = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    page:fill(Blitbuffer.COLOR_WHITE)
    page:blitFrom(pic, r((w - sw) / 2), r((h - sh) / 2), 0, 0, sw, sh)
    save(page, out)
elseif job == "over" then
    local layer, base, out = arg[2], arg[3], arg[4]
    local w, h = size(base)
    local s, ox, oy = fitting(w, h)
    local page = load(base) or die("can't read " .. base)
    local paint = load(layer, r(MW * s), r(MH * s)) or die("can't read " .. layer)
    if paint:getType() ~= Blitbuffer.TYPE_BB8A and paint:getType() ~= Blitbuffer.TYPE_BBRGB32 then
        die("the layer has no transparency")
    end
    local dst = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
    dst:blitFrom(page, 0, 0, 0, 0, w, h)
    -- (Amazon's message, between the logo above and the tree below, is
    -- painted out: the band it sits in on every Kindle's picture)
    dst:paintRect(0, math.floor(h * 0.26), w, math.floor(h * 0.18), Blitbuffer.COLOR_WHITE)
    dst:alphablitFrom(paint, ox, oy, 0, 0, paint:getWidth(), paint:getHeight())
    save(dst, out)
elseif job == "anim" then
    local art, ref, outdir = arg[2], arg[3], arg[4]
    local w, h = size(ref)
    local s, ox, oy = fitting(w, h)
    -- (each strip's edges are scaled, not its size, so strips that touch
    -- still touch)
    local function place(x, y, sw, sh)
        local x0, y0 = ox + r(x * s), oy + r(y * s)
        return x0, y0, math.max(1, ox + r((x + sw) * s) - x0), math.max(1, oy + r((y + sh) * s) - y0)
    end
    local probe
    local list = io.open(art .. "/anim/anim.txt") or die("no anim.txt")
    local out = io.open(outdir .. "/anim/anim.txt", "w") or die("can't write " .. outdir)
    for line in list:lines() do
        local file, x, y, wave = line:match("^(%S+)%s+(%d+)%s+(%d+)%s*(%S*)")
        if file then
            local mw, mh = size(art .. "/anim/" .. file)
            local nx, ny, nw, nh = place(tonumber(x), tonumber(y), mw, mh)
            local bb = load(art .. "/anim/" .. file, nw, nh) or die("can't read " .. file)
            save(bb, outdir .. "/anim/" .. file)
            if not probe then
                -- (a black pixel of the first strip, nearest its middle)
                local g = Blitbuffer.new(nw, nh, Blitbuffer.TYPE_BB8)
                g:blitFrom(bb, 0, 0, 0, 0, nw, nh)
                local best
                for py = 0, nh - 1 do
                    for px = 0, nw - 1 do
                        if g:getPixel(px, py):getColor8().a < 48 then
                            local d = math.abs(px - nw / 2) + math.abs(py - nh / 2) * 4
                            if not best or d < best[3] then best = { px, py, d } end
                        end
                    end
                end
                g:free()
                probe = best and { nx + best[1], ny + best[2] } or { nx, ny }
            end
            bb:free()
            out:write(string.format("%s %d %d %s\n", file, nx, ny, wave ~= "" and wave or "du"))
        end
    end
    list:close()
    out:close()
    -- the loading lines (drawn at 60, 1470 on the art's screen)
    local lx, ly
    for i = 0, 99 do
        local name = string.format("line%02d.png", i)
        local f = io.open(art .. "/" .. name)
        if not f then break end
        f:close()
        local mw, mh = size(art .. "/" .. name)
        local nx, ny, nw, nh = place(60, 1470, mw, mh)
        lx, ly = nx, ny
        local bb = load(art .. "/" .. name, nw, nh)
        save(bb, outdir .. "/" .. name)
        bb:free()
    end
    -- (the pixel watched to know the skull is still there: black once the
    -- first strip is drawn)
    local g = io.open(outdir .. "/geom", "w")
    g:write(string.format("LINE_X=%d\nLINE_Y=%d\nPROBE_X=%d\nPROBE_Y=%d\n",
        lx or 0, ly or 0, probe and probe[1] or 0, probe and probe[2] or 0))
    g:close()
else
    die("job: fit, over or anim")
end
os.exit(0)
