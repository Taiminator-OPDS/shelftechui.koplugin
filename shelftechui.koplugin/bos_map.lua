--[[
The places of an X-Ray on maps: the world's (offline), and the book's own.

The map is the one the Whereabouts plugin uses (places: GeoNames, CC BY 4.0;
map: Natural Earth, public domain): one download of 61 MB, kept in
<data>/stui_map, or an existing <data>/whereabouts_pack is used as it is. Each X-Ray place
is looked up there by its name (real places only: a made-up one isn't on it, and is
listed as not found); the lookup is kept in the X-Ray file. Nothing is sent
anywhere, and no book text leaves the device.

The book's own maps are the pictures Glimpse finds in it that are maps (by file
name or caption; any other picture can be chosen in ⋯), and the fan wiki's
interactive maps (Fandom's Map: pages, asked for in ⋯), which mark where places
are. On a book's map a place is placed by hand: tap its name, then the spot. Where
it is is kept in the X-Ray file as a fraction of the picture (e.spot[map]).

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
        for _j, v in ipairs(e.geo_off and {} or variants(e)) do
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


-- ---------------------------------------------------------------- the book's own maps, and the fan wiki's

local function clean(s)
    s = tostring(s or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return s
end

--- The maps printed in the book, as Glimpse finds its pictures (a file name or caption
--- that says map), and the ones chosen by hand (data.maps_extra): { { key, name, im } }.
local function bookMaps(ui, data)
    local g = ui.glimpse
    if not (g and g._getScan) then return {}, {} end
    local ok, scan = pcall(g._getScan, g, false)
    local out, all = {}, {}
    local extra = {}
    for _i, p in ipairs(data.maps_extra or {}) do extra[p] = true end
    for _i, im in ipairs(ok and type(scan) == "table" and scan.images or {}) do
        if not im.is_cover then
            all[#all + 1] = im
            local s = (clean(im.caption) .. " " .. (im.path:match("[^/]+$") or "")):lower()
            if extra[im.path] or s:find("%f[%a]maps?%f[%A]") or s:find("%f[%a]cartes?%f[%A]") or s:find("%f[%a]karte%f[%A]") then
                local cap = clean(im.caption)
                out[#out + 1] = { key = im.path, im = im,
                    name = (cap ~= "" and #cap <= 40) and cap or T(_("Map %1"), #out + 1) }
            end
        end
    end
    if #out == 1 and out[1].name == T(_("Map %1"), 1) then out[1].name = _("The book's map") end
    return out, all
end

--- Background: the fan wiki's interactive maps (Fandom's Map: pages) on which two
--- of the book's places or more are marked. names[i] = the names of place i.
--- { { name, file, spots = { [i] = { fx, fy } } } }, at most 3, the pictures saved in dir.
function M.fetchFanMaps(X, fandom, names, dir)
    if not (fandom and fandom:match("^[%w%-%.]+$")) then return {} end
    local rapidjson = require("rapidjson")
    local get, enc = X._getJSON, X._urlencode
    local base = string.format(X.endpoints().fandom, fandom) .. "/api.php"
    local function norm(s)
        return (tostring(s or ""):lower():gsub("%b()", ""):gsub("_", " "):gsub("^%s*the%s+", ""):gsub("[^%w]+", " "):gsub("^ ", ""):gsub(" $", ""))
    end
    local index = {}
    for i, list in ipairs(names) do
        for _j, n in ipairs(list) do local k = norm(n) if k ~= "" and not index[k] then index[k] = i end end
    end
    local si = get(base .. "?action=query&meta=siteinfo&siprop=namespaces&format=json&formatversion=2")
    local ns
    for id, n in pairs(si and si.query and si.query.namespaces or {}) do
        if type(n) == "table" and (n.canonical == "Map" or n.name == "Map") then ns = n.id or tonumber(id) end
    end
    if not ns then return {} end
    local ap = get(base .. "?action=query&list=allpages&aplimit=25&format=json&formatversion=2&apnamespace=" .. ns)
    local found = {}
    for _i, pg in ipairs(ap and ap.query and ap.query.allpages or {}) do
        local rv = get(base .. "?action=query&prop=revisions&rvprop=content&rvslots=main&format=json&formatversion=2&titles=" .. enc(pg.title))
        local page = rv and rv.query and rv.query.pages and rv.query.pages[1]
        local rev = page and page.revisions and page.revisions[1]
        local content = rev and (rev.slots and rev.slots.main and rev.slots.main.content or rev.content)
        local ok, m = pcall(rapidjson.decode, content or "")
        local b = ok and type(m) == "table" and m.mapBounds
        if type(b) == "table" and type(m.mapImage) == "string" and type(m.markers) == "table" and not m.mapImage:lower():match("%.svg$")
            and type(b[1]) == "table" and type(b[2]) == "table" and b[2][1] ~= b[1][1] and b[2][2] ~= b[1][2] then
            local spots, n = {}, 0
            for _j, mk in ipairs(m.markers) do
                local pop, p = type(mk.popup) == "table" and mk.popup or {}, mk.position
                local i = index[norm(pop.title)] or (type(pop.link) == "table" and index[norm(pop.link.url)])
                if i and not spots[i] and type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) then
                    local a, c = p[1], p[2]
                    if m.coordinateOrder == "yx" then a, c = c, a end
                    local fx, fy = (a - b[1][1]) / (b[2][1] - b[1][1]), (c - b[1][2]) / (b[2][2] - b[1][2])
                    if m.origin ~= "top-left" then fy = 1 - fy end
                    if fx >= 0 and fx <= 1 and fy >= 0 and fy <= 1 then spots[i] = { fx, fy } n = n + 1 end
                end
            end
            if n >= 2 then found[#found + 1] = { name = (pg.title:gsub("^[^:]*:", "")), image = m.mapImage, spots = spots, n = n } end
        end
    end
    table.sort(found, function(a, c) return a.n > c.n end)
    local out = {}
    for k = 1, math.min(3, #found) do
        local f = found[k]
        local ii = get(base .. "?action=query&prop=imageinfo&iiprop=url&iiurlwidth=1800&format=json&formatversion=2&titles=" .. enc(f.image))
        local pg = ii and ii.query and ii.query.pages and ii.query.pages[1]
        local info = pg and pg.imageinfo and pg.imageinfo[1]
        local url = info and (info.thumburl or info.url)
        local ext = (f.image:match("%.(%w+)$") or "jpg"):lower()
        local file = dir .. "/stui_xray_map" .. k .. "." .. (ext == "jpeg" and "jpg" or ext)
        if url and X._download(url, file) then out[#out + 1] = { name = f.name, file = file, spots = f.spots } end
    end
    return out
end

--- Looks for the fan wiki's maps in the background; done(how many) afterwards.
function M.fanMaps(ui, X, data, done)
    if not data.fandom or M._fan then return done and done(0) end
    local dir = X.savePath(ui):gsub("/[^/]*$", "")
    local names = {}
    for i, e in ipairs(data.places) do
        local list = { e.name }
        for _j, n in ipairs(e.names or {}) do list[#list + 1] = n end
        names[i] = list
    end
    M._fan = true
    require("bos_store").Async.run(function() return M.fetchFanMaps(X, data.fandom, names, dir) end, function(ok, maps)
        M._fan = nil
        if not ok or type(maps) ~= "table" then return done and done(0) end
        data.fanmaps = {}
        for _i, e in ipairs(data.places) do
            for k, sp in pairs(e.spot or {}) do if sp.fan then e.spot[k] = nil end end
        end
        for k, f in ipairs(maps) do
            local key = "fan" .. k
            data.fanmaps[k] = { key = key, name = f.name, file = f.file }
            for i, sp in pairs(f.spots) do
                local e = data.places[i]
                if e then
                    e.spot = e.spot or {}
                    if not e.spot[key] then e.spot[key] = { sp[1], sp[2], fan = true } end
                end
            end
        end
        pcall(function() X.saveTo(X.savePath(ui), data) end)
        if done then done(#maps) end
    end, 120)
end

-- ---------------------------------------------------------------- the page

--- A picture as a greyscale buffer (the book's, through Glimpse, or a saved file).
local function loadPicture(ui, view)
    local bb
    pcall(function()
        if view.file then
            bb = require("ui/renderimage"):renderImageFile(view.file, false)
        else
            local g = ui.glimpse
            local read, close = g:_makeReader()
            bb = g:_render(read, view.im)
            close()
        end
    end)
    if not bb then return nil end
    local w, h = bb:getWidth(), bb:getHeight()
    local g8 = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    g8:fill(WHITE)
    g8:blitFrom(bb, 0, 0, 0, 0, w, h)
    bb:free()
    return g8
end

--- The map: the world (the places that are real) and the book's own maps (the
--- ones pinned by hand or by the fan wiki); `focus`, a place to open on.
function M.open(ui, X, data, focus)
    local P = M.pack()
    local maps = bookMaps(ui, data)
    for _i, f in ipairs(data.fanmaps or {}) do
        if lfs.attributes(f.file, "mode") == "file" then maps[#maps + 1] = { key = f.key, name = T(_("Fan · %1"), f.name), file = f.file, fan = true } end
    end
    if not P and #maps == 0 and not data.fandom then return M.offer(function() M.open(ui, X, data, focus) end) end
    if P then
        local geo_v = P.manifest.version .. "/1" -- (the map, and how places are looked up in it)
        if data.geo_v ~= geo_v then
            if not pcall(M.geocode, data.places) then return notify(_("The map couldn't be read.")) end
            data.geo_v = geo_v
            pcall(function() X.saveTo(X.savePath(ui), data) end)
        end
    end
    local function save() pcall(function() X.saveTo(X.savePath(ui), data) end) end

    local page
    local o = { sel = focus }
    local views = {}
    local function seen(e)
        local n = #X.visibleHits(ui, e)
        if X.spoilerFree() then return n > 0 and n or nil end
        return e.count or 0
    end
    -- the pins of a view: { e, n } with the most mentioned last (drawn on top)
    local function pinsOf(view)
        local pins = {}
        for _i, e in ipairs(data.places) do
            local here = view.key == "world" and e.geo or (e.spot and e.spot[view.key])
            local n = here and seen(e)
            if n then pins[#pins + 1] = { e = e, n = n } end
        end
        table.sort(pins, function(a, b) return a.n < b.n end)
        return pins
    end
    local function buildViews()
        views = {}
        if P then
            local any = false
            for _i, e in ipairs(data.places) do if e.geo then any = true break end end
            if any or #maps == 0 then views[1] = { key = "world", name = _("World") } end
        elseif #maps == 0 or not focus or not focus.spot then
            views[1] = { key = "world", name = _("World"), missing = true }
        end
        for _i, m in ipairs(maps) do views[#views + 1] = m end
    end
    buildViews()
    if #views == 0 then return notify(_("This book has no map, and none of its places are on the real map.")) end
    -- (the view to open: where the focus is pinned, else the world, else the first map)
    o.view = views[1]
    if focus then
        if not (focus.geo and views[1].key == "world") then
            for _i, v in ipairs(views) do if focus.spot and focus.spot[v.key] then o.view = v break end end
        end
    end

    local tiles = P and newTiles()
    if X.mapPage then pcall(function() X.mapPage:onClose() end) end

    -- ------------------------------------------------ moving about
    local function maxZ() return P.manifest.max_zoom + 2 end
    local function constrain()
        local v = o.view
        if v.key == "world" then
            local wz = world(o.z)
            o.cx = o.cx % wz
            if o.mh >= wz then o.cy = wz / 2 else o.cy = math.max(o.mh / 2, math.min(wz - o.mh / 2, o.cy)) end
        elseif o.img then
            local iw, ih = o.img:getWidth(), o.img:getHeight()
            o.s = o.s0 * 2 ^ o.k
            local hw, hh = o.mw / (2 * o.s), o.mh / (2 * o.s)
            o.ix = iw <= 2 * hw and iw / 2 or math.max(hw, math.min(iw - hw, o.ix))
            o.iy = ih <= 2 * hh and ih / 2 or math.max(hh, math.min(ih - hh, o.iy))
        end
    end
    local function fitAll()
        local v = o.view
        if v.key == "world" then
            local pts = {}
            for _i, p in ipairs(pinsOf(v)) do pts[#pts + 1] = { lon = p.e.geo.lon, lat = p.e.geo.lat } end
            local lon, lat, z = 0, 20, 2
            if #pts > 0 then lon, lat, z = fit(pts, o.mw, o.mh, 2, P.manifest.max_zoom, S(56)) end
            o.z = z
            o.cx, o.cy = project(lon, lat, z)
        elseif o.img then
            o.k = 0
            o.ix, o.iy = o.img:getWidth() / 2, o.img:getHeight() / 2
        end
        constrain()
        o.dirty = true
    end
    local function goTo(e)
        local v = o.view
        if v.key == "world" and e.geo then
            o.z = math.max(o.z or 0, 5)
            o.cx, o.cy = project(e.geo.lon, e.geo.lat, o.z)
        elseif o.img and e.spot and e.spot[v.key] then
            o.k = math.max(o.k, 1)
            o.ix, o.iy = e.spot[v.key][1] * o.img:getWidth(), e.spot[v.key][2] * o.img:getHeight()
        end
        constrain()
        o.dirty = true
    end
    local function zoom(dz)
        if o.view.key == "world" then
            if not o.z then return end
            local z = math.max(2, math.min(maxZ(), o.z + dz))
            if z == o.z then return end
            local f = 2 ^ (z - o.z)
            o.cx, o.cy, o.z = o.cx * f, o.cy * f, z
        elseif o.img then
            local k = math.max(0, math.min(3, o.k + dz))
            if k == o.k then return end
            o.k = k
        else
            return
        end
        constrain()
        o.dirty = true
        page:refresh("ui")
    end
    local function show(v)
        if v.missing then return M.offer(function() P = M.pack() if P then page:onClose() M.open(ui, X, data, focus) end end) end
        if o.img then o.img:free() o.img = nil end
        o.view, o.placing, o.started = v, nil, false
        if v.key ~= "world" then
            o.img = loadPicture(ui, v)
            if not o.img then notify(_("The map picture couldn't be opened.")) end
        end
        o.dirty = true
        page:refresh("ui")
    end

    -- ------------------------------------------------ drawing
    local function paintGround()
        local bb = o.mapbb
        bb:fill(Blitbuffer.Color8(0xD8)) -- (the sea; the world has no tiles beyond the poles)
        if o.view.key == "world" then
            local n = 2 ^ o.z
            local left, top = math.floor(o.cx - o.mw / 2), math.floor(o.cy - o.mh / 2)
            for ty = math.floor(top / TILE), math.floor((top + o.mh - 1) / TILE) do
                if ty >= 0 and ty < n then
                    for tx = math.floor(left / TILE), math.floor((left + o.mw - 1) / TILE) do
                        local t = tiles:get(o.z, tx % n, ty)
                        if t then bb:blitFrom(t, tx * TILE - left, ty * TILE - top) end
                    end
                end
            end
        elseif o.img then
            bb:fill(WHITE)
            local img = o.img
            local iw, ih = img:getWidth(), img:getHeight()
            local left, top = o.ix - o.mw / (2 * o.s), o.iy - o.mh / (2 * o.s)
            local sx, sy = math.max(0, math.floor(left)), math.max(0, math.floor(top))
            local ex, ey = math.min(iw, math.ceil(left + o.mw / o.s)), math.min(ih, math.ceil(top + o.mh / o.s))
            if ex > sx and ey > sy then
                local crop = Blitbuffer.new(ex - sx, ey - sy, Blitbuffer.TYPE_BB8)
                crop:blitFrom(img, 0, 0, sx, sy, ex - sx, ey - sy)
                local dw, dh = math.max(1, math.floor((ex - sx) * o.s + 0.5)), math.max(1, math.floor((ey - sy) * o.s + 0.5))
                local scaled = require("ui/renderimage"):scaleBlitBuffer(crop, dw, dh)
                bb:blitFrom(scaled, math.floor((sx - left) * o.s), math.floor((sy - top) * o.s), 0, 0, math.min(dw, o.mw), math.min(dh, o.mh))
                scaled:free()
            end
        end
        o.dirty = false
    end

    --- Where pins go on the screen, every copy in view: { { p, x, y } }.
    local function placed(pins, x, y)
        local out, r = {}, S(10)
        if o.view.key == "world" then
            local wz = world(o.z)
            local left, top = o.cx - o.mw / 2, o.cy - o.mh / 2
            for _i, p in ipairs(pins) do
                local px, py = project(p.e.geo.lon, p.e.geo.lat, o.z)
                local sx, sy = (px - left) % wz, py - top
                for _k, ox in ipairs({ sx, sx - wz }) do
                    if ox > -r and ox < o.mw + r and sy > -r and sy < o.mh + r then
                        out[#out + 1] = { p = p, x = x + math.floor(ox), y = y + math.floor(sy) }
                    end
                end
            end
        elseif o.img then
            local iw, ih = o.img:getWidth(), o.img:getHeight()
            local left, top = o.ix - o.mw / (2 * o.s), o.iy - o.mh / (2 * o.s)
            for _i, p in ipairs(pins) do
                local sp = p.e.spot[o.view.key]
                local sx, sy = (sp[1] * iw - left) * o.s, (sp[2] * ih - top) * o.s
                if sx > -r and sx < o.mw + r and sy > -r and sy < o.mh + r then
                    out[#out + 1] = { p = p, x = x + math.floor(sx), y = y + math.floor(sy) }
                end
            end
        end
        return out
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
        if o.dirty then paintGround() end
        bb:blitFrom(o.mapbb, x, y)
        bb:paintBorder(x, y, o.mw, o.mh, Look.LINE, BLACK)
        -- (a tap on the map itself: where a place goes, while placing one)
        self:hit(Geom:new{ x = x, y = y, w = o.mw, h = o.mh }, function(p)
            local at = p.tap_pos
            if not (o.placing and at and o.img) then return end
            local iw, ih = o.img:getWidth(), o.img:getHeight()
            local fx = (o.ix - o.mw / (2 * o.s) + (at.x - x) / o.s) / iw
            local fy = (o.iy - o.mh / (2 * o.s) + (at.y - y) / o.s) / ih
            if fx < 0 or fx > 1 or fy < 0 or fy > 1 then return end
            local e = o.placing
            e.spot = e.spot or {}
            e.spot[o.view.key] = { fx, fy }
            o.placing, o.sel = nil, e
            save()
            p:refresh("ui")
        end)
        local r, ring = S(7), S(3)
        local shown = placed(pinsOf(o.view), x, y)
        -- (the chosen one first for a label, then by mentions)
        table.sort(shown, function(a, b)
            if (a.p.e == o.sel) ~= (b.p.e == o.sel) then return a.p.e == o.sel end
            return a.p.n > b.p.n
        end)
        local boxes = {}
        for i, s in ipairs(shown) do boxes[i] = { x = s.x - r - ring, y = s.y - r - ring, w = 2 * (r + ring), h = 2 * (r + ring) } end
        local nlab = 0
        for i, s in ipairs(shown) do
            local sel = s.p.e == o.sel
            local rr = sel and r + S(3) or r
            bb:paintCircle(s.x, s.y, rr + ring, WHITE)
            bb:paintCircle(s.x, s.y, rr, BLACK)
            if sel then bb:paintCircle(s.x, s.y, S(3), WHITE) end
            -- (a book's map has its own lettering: only the chosen place is named)
            if sel or (nlab < 24 and o.view.key == "world") then
                local lw = lettering(s.p.e.name, 12, sel)
                local tw, th = lw:getSize().w + S(6), lw:getSize().h
                local spots = { { s.x + rr + ring + S(2), s.y - th / 2 }, { s.x - rr - ring - S(2) - tw, s.y - th / 2 },
                    { s.x - tw / 2, s.y - rr - ring - th }, { s.x - tw / 2, s.y + rr + ring } }
                local done = false
                for _k, at in ipairs(spots) do
                    local try = { x = math.floor(at[1]), y = math.floor(at[2]), w = tw, h = th }
                    local free = try.x >= x and try.x + tw <= x + o.mw and try.y >= y and try.y + th <= y + o.mh
                    for j, b in ipairs(boxes) do
                        if not free then break end
                        if j ~= i then free = not overlap(try, b) end
                    end
                    if free then
                        outlined(bb, lw, try.x + S(3), try.y)
                        boxes[#boxes + 1] = try
                        nlab, done = nlab + 1, true
                        break
                    end
                end
                if not done then lw:free() end
            end
            if not o.placing then
                self:hit(Geom:new{ x = s.x - S(24), y = s.y - S(24), w = S(48), h = S(48) }, function(p) o.sel = s.p.e p:refresh("ui") end)
            end
        end
        local credit = o.view.key == "world" and "GeoNames · Natural Earth" or o.view.fan and T(_("%1 fan wiki"), data.fandom) or nil
        if credit then outlined(bb, lettering(credit, 8), x + S(6), y + o.mh - S(18)) end
        -- zoom and fit, at the top right
        local k, kx = S(46), x + o.mw - S(46) - S(8) - Look.SHADOW_SMALL
        for i, key in ipairs({ { "+", function() zoom(1) end }, { "\u{2212}", function() zoom(-1) end },
            { "\u{25CE}", function(p) fitAll() p:refresh("ui") end } }) do
            self:hit(Look.button(bb, kx, y + S(8) + (i - 1) * (k + S(8)), k, k, key[1], { size = 16, keep_case = true }), key[2])
        end
    end

    -- ------------------------------------------------ the strip under the map
    local function strip(self, bb, x, y, w)
        local v = o.view
        local kw = S(160)
        local function key(i, text, fn, on)
            local r = Look.button(bb, x + w - kw - Look.SHADOW_SMALL, y + S(2) + (i - 1) * S(52), kw, S(44), text, { size = 11, on = on })
            self:hit(r, fn)
        end
        if o.placing then
            Page.wrap(bb, T(_("Tap where %1 is on the map."), o.placing.name), Look.serif(17, true), x, y, w - kw - S(12), 2, S(26))
            Page.wrap(bb, _("Drag and zoom first if it helps."), Look.serif(13, false, true), x, y + S(58), w - kw - S(12), 1, S(20), Look.GRAY)
            key(1, _("Cancel"), function(p) o.placing = nil p:refresh("ui") end)
            return
        end
        local e = o.sel
        local here = e and (v.key == "world" and e.geo or e.spot and e.spot[v.key])
        if e then
            local n = #X.visibleHits(ui, e)
            local tw = w - kw - S(12)
            local ty = y + Page.wrap(bb, e.name, Look.serif(20, true), x, y, tw, 1, S(28))
            local sub = {}
            if v.key == "world" and e.geo then sub[1] = e.geo.where
            elseif not here then sub[1] = _("Not on this map yet")
            elseif here.fan then sub[1] = T(_("Marked by the %1 fan wiki"), data.fandom) end
            sub[#sub + 1] = T(n == 1 and _("%1 mention") or _("%1 mentions"), X.spoilerFree() and n or (e.count or 0))
            Page.wrap(bb, table.concat(sub, "  ·  "), Look.serif(13, false, true), x, ty, tw, 2, S(20), Look.GRAY)
            key(1, _("Passages"), function() X.openEntry(ui, e, "places") end, true)
            if v.key == "world" then
                key(2, _("Not this place"), function(p)
                    e.geo, e.geo_off, o.sel = false, true, nil
                    save()
                    p:refresh("ui")
                end)
            else
                key(2, here and _("Move it") or _("Place it"), function(p) o.placing = e p:refresh("ui") end)
            end
            return
        end
        local pins = pinsOf(v)
        if v.key == "world" then
            local lost = {}
            for _i, p in ipairs(data.places) do if not p.geo and seen(p) then lost[#lost + 1] = p.name end end
            Page.wrap(bb, T(_("%1 of the places are on the map. Tap a pin."), #pins), Look.serif(14), x, y, w, 1, S(22))
            if #lost > 0 then
                Page.wrap(bb, T(_("Not on it (made up, or too small): %1"), table.concat(lost, ", ")),
                    Look.serif(12, false, true), x, y + S(28), w, 3, S(19), Look.GRAY)
            end
            return
        end
        -- a book's map: the places not on it yet, to place
        local todo = {}
        for _i, p in ipairs(data.places) do
            if seen(p) and not (p.spot and p.spot[v.key]) then todo[#todo + 1] = p end
        end
        Page.wrap(bb, #todo == 0 and _("Every place is on this map. Tap a pin.")
            or T(_("%1 placed. Tap a name, then where it is:"), #pins), Look.serif(14), x, y, w, 1, S(22))
        local items = {}
        for i, p in ipairs(todo) do items[i] = { text = p.name } end
        local rects = Page.chips(bb, items, x, y + S(30), w, 10)
        for i, r in ipairs(rects or {}) do
            if r.y + r.h <= y + o.info then self:hit(r, function(p) o.placing = todo[i] p:refresh("ui") end) end
        end
    end

    page = Page:new{ caption = _("Map"), cover = ui.document and ui.document.file,
        draw = function(self, bb, y, w)
            local W, H = Screen:getWidth(), Screen:getHeight()
            if #views > 1 then
                local cells = {}
                for i, v in ipairs(views) do cells[i] = { key = i, text = v.name } end
                local cur
                for i, v in ipairs(views) do if v == o.view then cur = i end end
                local rects = Page.tabs(bb, self.pad, y - S(4), w, S(36), cells, cur, 11)
                for i, r in pairs(rects) do self:hit(r, function() if views[i] ~= o.view then show(views[i]) end end) end
                y = y + S(40)
            end
            o.info = S(150)
            o.mw, o.mh = W, H - y - o.info
            if not o.started then
                o.started = true
                if o.view.key ~= "world" and not o.img then o.img = loadPicture(ui, o.view) end
                if o.img then o.s0 = math.min(o.mw / o.img:getWidth(), o.mh / o.img:getHeight()) o.k = 0 end
                fitAll()
                if o.sel then goTo(o.sel) end
            end
            if o.img then o.s0 = math.min(o.mw / o.img:getWidth(), o.mh / o.img:getHeight()) end
            constrain()
            o.y = y
            drawMap(self, bb, 0, y)
            strip(self, bb, self.pad, y + o.mh + S(12), w)
        end,
        on_swipe = function(self, dir, ges)
            local inMap = ges and ges.pos and o.y and ges.pos.y >= o.y and ges.pos.y < o.y + o.mh
            if not inMap then
                if dir == "east" then self:onClose() end
                return
            end
            local e = ges.end_pos or ges.pos
            local dx, dy = e.x - ges.pos.x, e.y - ges.pos.y
            if o.view.key == "world" then o.cx, o.cy = o.cx - dx, o.cy - dy
            elseif o.img then o.ix, o.iy = o.ix - dx / o.s, o.iy - dy / o.s end
            constrain()
            o.dirty = true
            self:refresh("ui")
        end,
        on_zoom = function(_p, dz) zoom(dz) end,
        on_more = function(self, rect)
            local items = {
                { text = X.spoilerFree() and _("Spoiler-free: on (only what you've read)") or _("Spoiler-free: off (the whole book)"),
                  callback = function()
                      require("bos_settings_store").set("xray_spoiler_free", not X.spoilerFree())
                      self:refresh("ui")
                  end },
            }
            if data.fandom then
                items[#items + 1] = { text = T(_("Maps from the %1 fan wiki (may spoil)"), data.fandom), callback = function()
                    require("ui/network/manager"):runWhenOnline(function()
                        notify(_("Looking for the fan wiki's maps…"))
                        M.fanMaps(ui, X, data, function(n)
                            notify(n > 0 and T(n == 1 and _("%1 map found") or _("%1 maps found"), n) or _("The fan wiki has no map of this book's places."))
                            if n > 0 and not self.closed then self:onClose() M.open(ui, X, data, o.sel) end
                        end)
                    end)
                end }
            end
            local _maps, all = bookMaps(ui, data)
            if #all > 0 then
                items[#items + 1] = { text = _("Use a picture of the book as a map…"), callback = function()
                    local list = {}
                    for _i, im in ipairs(all) do
                        local cap = clean(im.caption)
                        list[#list + 1] = { text = cap ~= "" and cap or (im.path:match("[^/]+$") or im.path), callback = function()
                            data.maps_extra = data.maps_extra or {}
                            table.insert(data.maps_extra, im.path)
                            save()
                            self:onClose()
                            M.open(ui, X, data)
                        end }
                    end
                    require("bos_ui").openList(list, rect)
                end }
            end
            if P and P.dir == ownDir() then
                items[#items + 1] = { text = _("Delete the world map (frees 120 MB)"), callback = function()
                    self:onClose()
                    M.remove()
                    notify(_("Map deleted"))
                end }
            end
            require("bos_ui").openList(items, rect)
        end,
        on_close = function()
            X.mapPage = nil
            if tiles then tiles:clear() end
            if o.mapbb then o.mapbb:free() o.mapbb = nil end
            if o.img then o.img:free() o.img = nil end
        end,
    }
    X.mapPage = page
    page:show()
    return page
end

return M
