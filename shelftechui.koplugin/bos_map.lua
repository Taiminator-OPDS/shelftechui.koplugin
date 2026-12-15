--[[
The places of an X-Ray on an offline world map.

The map is the one the Whereabouts plugin uses (places: GeoNames, CC BY 4.0;
map: Natural Earth, public domain): one download of 61 MB, kept in
<data>/stui_map, or an existing <data>/whereabouts_pack is used as it is. Each X-Ray place
is looked up there by its name (real places only: a made-up one isn't on it, and is
listed as not found); the lookup is kept in the X-Ray file. Nothing is sent
anywhere, and no book text leaves the device.

    M.open(ui, X, data, focus)   the map page (X = bos_xray; focus = one place to open on)
    M.remove()                   deletes our copy of the map

Page for the map: drag to move, pinch or + / - to zoom, a tap on a pin names it.
--]]

local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template
local lfs = require("libs/libkoreader-lfs")

local Look = require("bos_look")
local Page = require("bos_page")
local Screen = Device.screen
local S = Look.S
local WHITE, BLACK = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK

local M = {}

M.MAP = {
    version = "2026.12.2",
    url = "https://github.com/kar1walsh/whereabouts-map/releases/download/2026.12.2/whereabouts_pack_2026.12.2.zip",
    bytes = 61383114, unpacked = 121439609,
}
local FILES = { ["pack.lua"] = true, ["fold_table.lua"] = true, ["places.sqlite"] = true, ["tiles.mbtiles"] = true }
local FOLD_RULE = "nfkd-strip-extramap-lower-alnum-v1"
local TILE = 256

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function size_of(p) return lfs.attributes(p, "size") end
local function ownDir() return DataStorage:getDataDir() .. "/stui_map" end

-- ---------------------------------------------------------------- the pack

local pack -- the open map: { dir, manifest, fold, places, tiles }

local function rows(db, sql, ...)
    local ffi = require("ffi")
    local stmt = db:prepare(sql)
    local ok, out = pcall(function(...)
        stmt:bind(...)
        local res, header = {}, {}
        while true do
            local row = stmt:step({}, header)
            if not row then break end
            local rec = {}
            for i = 1, #header do
                local v = row[i]
                if type(v) == "cdata" then v = tonumber(v)
                elseif type(v) == "table" then v = ffi.string(v[1], v[2]) end -- (a blob: valid until the next step)
                rec[header[i]] = v
            end
            res[#res + 1] = rec
        end
        return res
    end, ...)
    stmt:close()
    if not ok then error(out, 0) end
    return out
end

--- The name as the pack keys it: lower case, plain letters and digits, single spaces.
local function folder(tbl)
    return function(s)
        local out = {}
        for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            local b = ch:byte()
            if b < 128 then out[#out + 1] = ch:lower()
            else
                local cp = b < 0xE0 and (b - 0xC0) * 64 + ch:byte(2) - 0x80
                    or b < 0xF0 and (b - 0xE0) * 4096 + (ch:byte(2) - 0x80) * 64 + ch:byte(3) - 0x80
                    or ((b - 0xF0) * 262144 + (ch:byte(2) - 0x80) * 4096 + (ch:byte(3) - 0x80) * 64 + ch:byte(4) - 0x80)
                out[#out + 1] = tbl[cp] or " "
            end
        end
        local f = table.concat(out):gsub("[^a-z0-9]+", " ")
        return (f:gsub("^ ", ""):gsub(" $", ""))
    end
end

local function inSandbox(path)
    local chunk = loadfile(path)
    if not chunk then return nil end
    setfenv(chunk, {})
    local ok, v = pcall(chunk)
    return ok and type(v) == "table" and v or nil
end

--- The map on the device, opened (ours, else Whereabouts'), or nil.
function M.pack()
    if pack then return pack end
    for _i, dir in ipairs({ ownDir(), DataStorage:getDataDir() .. "/whereabouts_pack" }) do
        local manifest = inSandbox(dir .. "/pack.lua")
        local tbl = manifest and inSandbox(dir .. "/fold_table.lua")
        if manifest and tbl and manifest.format == 2 and manifest.fold_rule == FOLD_RULE
            and size_of(dir .. "/places.sqlite") and size_of(dir .. "/tiles.mbtiles") then
            local SQ3 = require("lua-ljsqlite3/init")
            local okP, places = pcall(SQ3.open, dir .. "/places.sqlite", "ro")
            local okT, tiles = pcall(SQ3.open, dir .. "/tiles.mbtiles", "ro")
            if okP and okT then
                pack = { dir = dir, manifest = manifest, fold = folder(tbl), places = places, tiles = tiles }
                return pack
            end
            if okP then places:close() end
            if okT then tiles:close() end
        end
    end
end

local function closePack()
    if not pack then return end
    pcall(function() pack.places:close() end)
    pcall(function() pack.tiles:close() end)
    pack = nil
end

--- Deletes our copy of the map (never Whereabouts').
function M.remove()
    if pack and pack.dir == ownDir() then closePack() end
    os.execute("rm -rf " .. quote(ownDir()))
end

-- ---------------------------------------------------------------- looking places up

local ROW = "SELECT p.id AS id, p.name AS name, p.lat AS lat, p.lon AS lon, p.country AS country, "
    .. "p.country_name AS country_name, p.admin1 AS admin1, p.fcode AS fcode, p.kind AS kind, "
    .. "p.population AS population, n.is_primary AS is_primary "
    .. "FROM names n JOIN places_v p ON p.id = n.place_id WHERE n.norm = ?"
local BIG = { PCLI = true, ADM1 = true, PPLC = true, PPLA = true }
local FEATURE = { river = true, lake = true, mountain = true, island = true, region = true,
    historic = true, fort = true, battlefield = true, pass = true }

-- Real enough to pin: a country, a state or capital, a town of 15,000, or a
-- natural place under its own name. (GeoNames has a hamlet for most made-up names.)
local function worthy(p)
    if BIG[p.fcode] or (p.population or 0) >= 15000 then return true end
    return p.is_primary == 1 and FEATURE[p.kind] == true
end

local function score(p)
    local s = math.log((p.population or 0) + 1) / math.log(10)
    if p.is_primary == 1 then s = s + 1 end
    if p.fcode == "PCLI" then s = s + 2 elseif p.fcode == "PPLC" or p.fcode == "ADM1" then s = s + 1 end
    return s
end

local function km(a, b)
    local rad = math.rad
    local dp, dl = rad(b.lat - a.lat), rad(b.lon - a.lon)
    local h = math.sin(dp / 2) ^ 2 + math.cos(rad(a.lat)) * math.cos(rad(b.lat)) * math.sin(dl / 2) ^ 2
    return 12742 * math.asin(math.min(1, math.sqrt(h)))
end

--- The names a place is looked up under: "The Thames (England)" → "thames".
local function variants(e)
    local out, seen = {}, {}
    local function add(n)
        n = tostring(n or ""):gsub("%s*%b()", ""):gsub(",.*$", ""):gsub("^[Tt]he%s+", "")
        local f = pack.fold(n)
        if f ~= "" and not seen[f] then seen[f] = true out[#out + 1] = f end
    end
    for _i, n in ipairs(e.names or { e.name }) do add(n) end
    add(e.name)
    for _i, n in ipairs(e.extra or {}) do add(n) end
    return out
end

--- Sets e.geo = { lon, lat, where } (or false: not on the map) for each place.
--- Places the book's other places make likely come first.
function M.geocode(entries)
    local cands = {}
    for i, e in ipairs(entries) do
        local list, ids = {}, {}
        for _j, v in ipairs(variants(e)) do
            for _k, key in ipairs({ v, "river " .. v }) do
                for _l, p in ipairs(rows(pack.places, ROW, key)) do
                    if worthy(p) and not ids[p.id] then ids[p.id] = true list[#list + 1] = p end
                end
            end
        end
        table.sort(list, function(a, b) return score(a) > score(b) end)
        cands[i] = list
    end
    local picked, around = {}, {}
    for i, list in ipairs(cands) do
        local top, next_ = list[1], list[2]
        if top and (not next_ or score(top) - score(next_) >= 2 or km(top, next_) < 60) then
            picked[i] = top
            around[#around + 1] = top
        end
    end
    for i, list in ipairs(cands) do
        if not picked[i] and list[1] then
            local best, best_s
            for _j, p in ipairs(list) do
                local s = score(p)
                for _k, q in ipairs(around) do s = s + 4 * math.exp(-km(p, q) / 500) / math.max(1, #around) ^ 0.5 end
                if not best_s or s > best_s then best, best_s = p, s end
            end
            picked[i] = best
        end
    end
    for i, e in ipairs(entries) do
        local p = picked[i]
        e.geo = p and { lon = p.lon, lat = p.lat,
            where = (p.admin1 ~= "" and p.admin1 ~= p.name and p.admin1 .. ", " or "") .. (p.country_name ~= p.name and p.country_name or "") } or false
        if p and e.geo.where == "" then e.geo.where = p.name end
    end
end

-- ---------------------------------------------------------------- tiles

local Tiles = {}
Tiles.__index = Tiles

local function newTiles()
    return setmetatable({ db = pack.tiles, max = pack.manifest.max_zoom, cache = {}, n = 0, tick = 0, cap = 64 }, Tiles)
end

function Tiles:get(z, x, y)
    local key = z .. "/" .. x .. "/" .. y
    local hit = self.cache[key]
    self.tick = self.tick + 1
    if hit then hit.tick = self.tick return hit.bb or nil end
    local bb
    local RI = require("ui/renderimage")
    if z <= self.max then
        local ok, got = pcall(rows, self.db, "SELECT tile_data FROM tiles WHERE zoom_level=? AND tile_column=? AND tile_row=?", z, x, 2 ^ z - 1 - y)
        if ok and got[1] then bb = RI:renderImageData(got[1].tile_data, #got[1].tile_data) end
    else
        -- (closer than the map goes: a part of its tile, enlarged)
        local f = 2 ^ (z - self.max)
        local parent = self:get(self.max, math.floor(x / f), math.floor(y / f))
        if parent then
            local sub = TILE / f
            local crop = Blitbuffer.new(sub, sub, parent:getType())
            crop:blitFrom(parent, 0, 0, (x % f) * sub, (y % f) * sub, sub, sub)
            bb = RI:scaleBlitBuffer(crop, TILE, TILE)
        end
    end
    if self.n >= self.cap then
        local old, old_t
        for k, v in pairs(self.cache) do if not old_t or v.tick < old_t then old, old_t = k, v.tick end end
        if self.cache[old].bb then self.cache[old].bb:free() end
        self.cache[old] = nil
        self.n = self.n - 1
    end
    self.cache[key] = { bb = bb or false, tick = self.tick }
    self.n = self.n + 1
    return bb
end

function Tiles:clear()
    for _k, v in pairs(self.cache) do if v.bb then v.bb:free() end end
    self.cache, self.n = {}, 0
end

-- ---------------------------------------------------------------- Web Mercator

local function world(z) return TILE * 2 ^ z end

local function project(lon, lat, z)
    lat = math.max(-85.0511, math.min(85.0511, lat))
    local s = math.sin(math.rad(lat))
    return (lon + 180) / 360 * world(z), (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * world(z)
end

local function unproject(py, z)
    local t = math.pi * (1 - 2 * py / world(z))
    return math.deg(math.atan((math.exp(t) - math.exp(-t)) / 2))
end

--- Where to look to see all of the points: lon, lat, zoom (the shortest way round the world).
local function fit(points, w, h, min_z, max_z, pad)
    local lons, lo, hi = {}, 90, -90
    for i, p in ipairs(points) do
        lons[i] = ((p.lon + 180) % 360) - 180
        lo, hi = math.min(lo, p.lat), math.max(hi, p.lat)
    end
    table.sort(lons)
    local n = #lons
    local gap, at = lons[1] + 360 - lons[n], n
    for i = 1, n - 1 do if lons[i + 1] - lons[i] > gap then gap, at = lons[i + 1] - lons[i], i end end
    local span = 360 - gap
    local lon = lons[at % n + 1] + span / 2
    if lon > 180 then lon = lon - 360 end
    if n == 1 then return lons[1], lo, math.min(6, max_z) end
    local z = min_z
    for c = max_z, min_z, -1 do
        local _x, top = project(0, hi, c)
        local _y, bot = project(0, lo, c)
        if span / 360 * world(c) <= w - 2 * pad and bot - top <= h - 2 * pad then z = c break end
    end
    local _x, top = project(0, hi, z)
    local _y, bot = project(0, lo, z)
    return lon, unproject((top + bot) / 2, z), z
end

-- ---------------------------------------------------------------- the download

M._dl = nil

local function statusFile() return DataStorage:getDataDir() .. "/cache/stui_map.status" end

--- In the child process: curl (it carries on where it was), then unpack the four files.
local function fetch(home)
    local cache = DataStorage:getDataDir() .. "/cache"
    os.execute("mkdir -p " .. quote(cache))
    local part = cache .. "/stui_map.zip"
    local function say(s)
        local f = io.open(statusFile(), "w")
        if f then f:write(s) f:close() end
    end
    local ok = os.execute("curl --disable --silent --fail --location --ipv4 --connect-timeout 20 --speed-limit 500 --speed-time 60"
        .. " --continue-at - -o " .. quote(part) .. " " .. quote(M.MAP.url))
    if not (ok == 0 or ok == true) then return say("offline") end
    if size_of(part) ~= M.MAP.bytes then os.remove(part) return say("damaged") end
    local fresh = home .. ".new"
    os.execute("rm -rf " .. quote(fresh) .. " && mkdir -p " .. quote(fresh))
    local Archiver = require("ffi/archiver")
    local arc = Archiver.Reader:new()
    if not arc:open(part) then return say("damaged") end
    local found, err = 0, nil
    for entry in arc:iterate() do
        local name = entry.path and entry.path:match("[^/]+$")
        if name and FILES[name] and (entry.mode == nil or entry.mode == "file") then
            if arc:extractToPath(entry.path, fresh .. "/" .. name) then found = found + 1 else err = arc.err or "full" end
        end
    end
    arc:close()
    if err or found < 4 then os.execute("rm -rf " .. quote(fresh)) return say(err and "full" or "damaged") end
    os.execute("rm -rf " .. quote(home))
    if not os.rename(fresh, home) then return say("full") end
    os.remove(part)
    say("ok")
end

local function notify(text)
    pcall(function()
        local N = require("ui/widget/notification")
        N:notify(text, N.SOURCE_ALWAYS_SHOW)
    end)
end

--- Downloads the map in the background (you keep reading); done() when it's there.
function M.download(done)
    if M._dl then return notify(_("The map is still downloading.")) end
    local okU, util = pcall(require, "util")
    local free = okU and util.diskUsage and util.diskUsage(DataStorage:getDataDir())
    local need = M.MAP.unpacked + M.MAP.bytes + 20 * 1024 * 1024
    if free and free.available and free.available < need then
        return notify(T(_("The map needs %1 MB free on the device."), math.ceil(need / 1048576)))
    end
    require("ui/network/manager"):runWhenOnline(function()
        os.remove(statusFile())
        local ffiutil = require("ffi/util")
        local ok, pid = pcall(ffiutil.runInSubProcess, function() pcall(fetch, ownDir()) end)
        if not (ok and pid) then return notify(_("The map couldn't be downloaded.")) end
        M._dl = pid
        notify(_("Downloading the map. You can keep reading."))
        local shown = 0
        local function poll()
            local part = DataStorage:getDataDir() .. "/cache/stui_map.zip"
            if not ffiutil.isSubProcessDone(pid) then
                local pct = math.floor(100 * (size_of(part) or 0) / M.MAP.bytes / 25) * 25
                if pct > shown and pct < 100 then shown = pct notify(T(_("Map download: %1%"), pct)) end
                return UIManager:scheduleIn(3, poll)
            end
            M._dl = nil
            local f = io.open(statusFile(), "r")
            local why = f and f:read("*a") or "lost"
            if f then f:close() end
            os.remove(statusFile())
            if why == "ok" then
                notify(_("The map is ready."))
                if done then done() end
            else
                notify(why == "full" and _("There isn't room for the map.")
                    or why == "offline" and _("The map download stopped. Try again with Wi-Fi: it carries on.")
                    or _("The map download failed."))
            end
        end
        UIManager:scheduleIn(3, poll)
    end)
end

--- Asks before downloading it.
function M.offer(done)
    Page.ask{ caption = _("Map"),
        text = T(_("X-Ray's places need the world map: a one-time download of %1 MB over Wi-Fi, about %2 MB on the device. You keep reading while it downloads, and nothing about your book is sent."),
            math.floor(M.MAP.bytes / 1e6 + 0.5), math.floor(M.MAP.unpacked / 1e6 + 0.5)),
        ok_text = _("Download"), ok = function() M.download(done) end }
end

-- ---------------------------------------------------------------- the page

local function pinsOf(ui, X, data)
    local pins = {}
    for _i, e in ipairs(data.places) do
        if e.geo then
            local n = #X.visibleHits(ui, e)
            if n > 0 or not X.spoilerFree() then pins[#pins + 1] = { e = e, n = X.spoilerFree() and n or (e.count or 0) } end
        end
    end
    table.sort(pins, function(a, b) return a.n < b.n end) -- (the most mentioned last: on top, first in line for a tap)
    return pins
end

--- The map: every place of the book that is on it, or `focus` and the places around.
function M.open(ui, X, data, focus)
    if not M.pack() then return M.offer(function() M.open(ui, X, data, focus) end) end
    local geo_v = pack.manifest.version .. "/1" -- (the map, and how places are looked up in it)
    if data.geo_v ~= geo_v then
        local ok, err = pcall(M.geocode, data.places)
        if not ok then return notify(_("The map couldn't be read.")) end
        data.geo_v = geo_v
        pcall(function() X.saveTo(X.savePath(ui), data) end)
    end
    local pins = pinsOf(ui, X, data)
    local lost = {}
    for _i, e in ipairs(data.places) do if not e.geo then lost[#lost + 1] = e.name end end
    if #pins == 0 then
        return notify(X.spoilerFree() and #lost < #data.places and _("None of the places on the map are in what you've read yet.")
            or _("None of this book's places are on the real map."))
    end

    local tiles = newTiles()
    local o = { sel = focus, mapbb = nil }
    local page
    if X.mapPage then pcall(function() X.mapPage:onClose() end) end

    local function setView(lon, lat, z)
        o.z = math.max(2, math.min(pack.manifest.max_zoom + 2, z))
        o.cx, o.cy = project(lon, lat, o.z)
    end
    local function constrain()
        local wz = world(o.z)
        o.cx = o.cx % wz
        if o.mh >= wz then o.cy = wz / 2 else o.cy = math.max(o.mh / 2, math.min(wz - o.mh / 2, o.cy)) end
    end
    local function fitAll(only)
        local pts = {}
        for _i, p in ipairs(only or pins) do pts[#pts + 1] = { lon = p.e.geo.lon, lat = p.e.geo.lat } end
        local lon, lat, z = fit(pts, o.mw, o.mh, 2, pack.manifest.max_zoom, S(56))
        setView(lon, lat, z)
        constrain()
    end
    local function zoom(dz)
        local z = math.max(2, math.min(pack.manifest.max_zoom + 2, o.z + dz))
        if z == o.z then return end
        local f = 2 ^ (z - o.z)
        o.cx, o.cy, o.z = o.cx * f, o.cy * f, z
        constrain()
        o.dirty = true
        page:refresh("ui")
    end
    local function select(p)
        o.sel = p and p.e
        page:refresh("ui")
    end

    local function paintTiles()
        o.mapbb:fill(Blitbuffer.Color8(0xD8)) -- (the sea; the map has no tiles beyond the poles)
        local n = 2 ^ o.z
        local left, top = math.floor(o.cx - o.mw / 2), math.floor(o.cy - o.mh / 2)
        for ty = math.floor(top / TILE), math.floor((top + o.mh - 1) / TILE) do
            if ty >= 0 and ty < n then
                for tx = math.floor(left / TILE), math.floor((left + o.mw - 1) / TILE) do
                    local t = tiles:get(o.z, tx % n, ty)
                    if t then o.mapbb:blitFrom(t, tx * TILE - left, ty * TILE - top) end
                end
            end
        end
        o.dirty = false
    end

    -- Text with a white edge, as on a printed map: it reads on any ground.
    local function lettering(text, size, bold)
        return require("ui/widget/textwidget"):new{ text = text, face = Look.serif(size, bold), fgcolor = BLACK,
            max_width = math.floor(o.mw / 3), truncate_with_ellipsis = true }
    end
    local function outlined(bb, tw, x, y)
        local d = S(2)
        tw.fgcolor = WHITE
        for dx = -d, d, d do
            for dy = -d, d, d do
                if dx ~= 0 or dy ~= 0 then tw:paintTo(bb, x + dx, y + dy) end
            end
        end
        tw.fgcolor = BLACK
        tw:paintTo(bb, x, y)
        tw:free()
    end

    local function overlap(a, b) return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h end

    local function drawMap(self, bb, x, y)
        if not o.mapbb or o.mapbb:getWidth() ~= o.mw or o.mapbb:getHeight() ~= o.mh then
            if o.mapbb then o.mapbb:free() end
            o.mapbb = Blitbuffer.new(o.mw, o.mh, Blitbuffer.TYPE_BB8)
            o.dirty = true
        end
        if o.dirty then paintTiles() end
        bb:blitFrom(o.mapbb, x, y)
        bb:paintBorder(x, y, o.mw, o.mh, Look.LINE, BLACK)
        local wz = world(o.z)
        local left, top = o.cx - o.mw / 2, o.cy - o.mh / 2
        local r, ring = S(7), S(3)
        -- every pin, in view (the world repeats when it's small)
        local shown, boxes = {}, {}
        for i = #pins, 1, -1 do
            local p = pins[i]
            local px, py = project(p.e.geo.lon, p.e.geo.lat, o.z)
            local sx, sy = ((px - left) % wz), py - top
            for _k, ox in ipairs({ sx, sx - wz }) do
                if ox > -r and ox < o.mw + r and sy > -r and sy < o.mh + r then
                    shown[#shown + 1] = { p = p, x = x + math.floor(ox), y = y + math.floor(sy) }
                end
            end
        end
        -- (the chosen one first for a label, then by mentions)
        table.sort(shown, function(a, b)
            if (a.p.e == o.sel) ~= (b.p.e == o.sel) then return a.p.e == o.sel end
            return a.p.n > b.p.n
        end)
        for _i, s in ipairs(shown) do boxes[#boxes + 1] = { x = s.x - r - ring, y = s.y - r - ring, w = 2 * (r + ring), h = 2 * (r + ring) } end
        local area = { x = x, y = y, w = o.mw, h = o.mh }
        local nlab = 0
        for _i, s in ipairs(shown) do
            local sel = s.p.e == o.sel
            local rr = sel and r + S(3) or r
            bb:paintCircle(s.x, s.y, rr + ring, WHITE)
            bb:paintCircle(s.x, s.y, rr, BLACK)
            if sel then bb:paintCircle(s.x, s.y, S(3), WHITE) end
            if nlab < 24 or sel then
                local lw = lettering(s.p.e.name, 12, sel)
                local tw, th = lw:getSize().w + S(6), lw:getSize().h
                local placed = false
                local spots = { { s.x + rr + ring + S(2), s.y - th / 2 }, { s.x - rr - ring - S(2) - tw, s.y - th / 2 },
                    { s.x - tw / 2, s.y - rr - ring - th }, { s.x - tw / 2, s.y + rr + ring } }
                for _k, at in ipairs(spots) do
                    local try = { x = math.floor(at[1]), y = math.floor(at[2]), w = tw, h = th }
                    local free = try.x >= area.x and try.x + tw <= area.x + area.w and try.y >= area.y and try.y + th <= area.y + area.h
                    for _j, b in ipairs(boxes) do
                        if not free then break end
                        if b ~= boxes[_i] then free = not overlap(try, b) end
                    end
                    if free then
                        outlined(bb, lw, try.x + S(3), try.y)
                        placed = true
                        boxes[#boxes + 1] = try
                        nlab = nlab + 1
                        break
                    end
                end
                if not placed then lw:free() end
            end
            self:hit(Geom:new{ x = s.x - S(24), y = s.y - S(24), w = S(48), h = S(48) }, function() select(s.p) end)
        end
        outlined(bb, lettering("GeoNames · Natural Earth", 8), x + S(6), y + o.mh - S(18))
        -- zoom and fit, at the top right
        local k, kx = S(46), x + o.mw - S(46) - S(8) - Look.SHADOW_SMALL
        local ky = y + S(8)
        for i, key in ipairs({ { "+", function() zoom(1) end }, { "\u{2212}", function() zoom(-1) end },
            { "\u{25CE}", function() fitAll() o.dirty = true page:refresh("ui") end } }) do
            local rc = Look.button(bb, kx, ky + (i - 1) * (k + S(8)), k, k, key[1], { size = 16, keep_case = true })
            self:hit(rc, key[2])
        end
    end

    page = Page:new{ caption = _("Map"), cover = ui.document and ui.document.file,
        draw = function(self, bb, y, w)
            local W, H = Screen:getWidth(), Screen:getHeight()
            local info = S(120)
            local first = not o.mw
            o.mw, o.mh = W, H - y - info
            if first then
                if focus and focus.geo then
                    setView(focus.geo.lon, focus.geo.lat, 6)
                else
                    fitAll()
                end
            end
            constrain()
            o.x, o.y = 0, y
            drawMap(self, bb, 0, y)
            -- the strip below: the chosen place, or what is on the map
            local x, iy = self.pad, y + o.mh + S(12)
            if o.sel then
                local e = o.sel
                local n = #X.visibleHits(ui, e)
                local kw = S(150)
                iy = iy + Page.wrap(bb, e.name, Look.serif(20, true), x, iy, w - kw - S(12), 1, S(28))
                local sub = { e.geo and e.geo.where or nil,
                    T(n == 1 and _("%1 mention") or _("%1 mentions"), X.spoilerFree() and n or (e.count or 0)) }
                Page.wrap(bb, table.concat(sub, "  ·  "), Look.serif(13, false, true), x, iy, w - kw - S(12), 2, S(20), Look.GRAY)
                local rk = Look.button(bb, x + w - kw - Look.SHADOW_SMALL, y + o.mh + S(14), kw, S(44), _("Passages"), { size = 11, on = true })
                self:hit(rk, function() X.openEntry(ui, e, "places") end)
            else
                Page.wrap(bb, T(_("%1 of %2 places are on the map. Tap a pin."), #pins, #data.places), Look.serif(14), x, iy, w, 1, S(22))
                if #lost > 0 then
                    Page.wrap(bb, T(_("Not found (made up, or too small): %1"), table.concat(lost, ", ")),
                        Look.serif(12, false, true), x, iy + S(28), w, 2, S(19), Look.GRAY)
                end
            end
        end,
        on_swipe = function(self, dir, ges)
            local inMap = ges and ges.pos and o.y and ges.pos.y >= o.y and ges.pos.y < o.y + o.mh
            if not inMap then
                if dir == "east" then self:onClose() end
                return
            end
            local e = ges.end_pos or ges.pos
            o.cx, o.cy = o.cx - (e.x - ges.pos.x), o.cy - (e.y - ges.pos.y)
            constrain()
            o.dirty = true
            self:refresh("ui")
        end,
        on_zoom = function(_p, dz) zoom(dz) end,
        on_more = function(self, rect)
            require("bos_ui").openList({
                { text = X.spoilerFree() and _("Spoiler-free: on (only what you've read)") or _("Spoiler-free: off (the whole book)"),
                  callback = function()
                      require("bos_settings_store").set("xray_spoiler_free", not X.spoilerFree())
                      pins = pinsOf(ui, X, data)
                      self:refresh("ui")
                  end },
                { text = pack.dir == ownDir() and _("Delete the map (frees 120 MB)") or _("The map is Whereabouts'"),
                  callback = function()
                      if pack.dir ~= ownDir() then return end
                      self:onClose()
                      M.remove()
                      notify(_("Map deleted"))
                  end },
            }, rect)
        end,
        on_close = function()
            X.mapPage = nil
            tiles:clear()
            if o.mapbb then o.mapbb:free() o.mapbb = nil end
        end,
    }
    X.mapPage = page
    page:show()
    return page
end

return M
