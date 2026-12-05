--[[
Wrapped's sharing: your year on a phone, by a QR code.

  M.link(r)    a link to the project's Wrapped page with your year packed
               into it (after the #): the phone draws every card itself,
               covers too (looked up by ISBN, else title and author) --
               to save or share them -- with no Wi-Fi on this device and
               nothing sent from it
  M.text(r)    the year as a few lines of text (the Text QR)
  M.payload(r) the year as the link carries it; M.toR(payload, name, r)
               back to a year the cards draw (the device's too)
  M.decode(link) a link back to its payload
--]]

local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

local function hours(secs)
    local h = (secs or 0) / 3600
    if h >= 10 then return tostring(math.floor(h + 0.5)) end
    return string.format("%.1f", h)
end

function M.text(r)
    local lines = { T(_("My %1 in books"), r.year), "" }
    table.insert(lines, T(_("%1 hours of reading"), hours(r.secs or 0)))
    local n = r.finished_n or #r.finished
    table.insert(lines, T(n == 1 and _("%1 book finished") or _("%1 books finished"), n))
    if r.top and r.top.title then
        table.insert(lines, r.top.author and T(_("Book of the year: %1, by %2"), r.top.title, r.top.author)
            or T(_("Book of the year: %1"), r.top.title))
    end
    if r.authors and r.authors[1] then table.insert(lines, T(_("Top author: %1"), r.authors[1].name)) end
    if r.streak and r.streak.n > 1 then table.insert(lines, T(_("Longest streak: %1 days"), r.streak.n)) end
    if r.long_haul and r.long_haul[1] then
        local b = r.long_haul[1]
        table.insert(lines, T(_("The long haul: %1, %2 days"), b.title, b.days))
    end
    if r.persona then table.insert(lines, T(_("I'm %1."), r.persona.name)) end
    table.insert(lines, "")
    table.insert(lines, _("Wrapped with ShelfTechUI for KOReader"))
    return table.concat(lines, "\n")
end

-- ---------------------------------------------------------------- the year, in a link

--- Where the phone draws the cards: a page of this project's (on GitHub
--- Pages), which reads the year from the link's #part. A #part never leaves
--- the phone -- browsers don't send it to the server -- so the page sees the
--- numbers only on the phone that opened it.
M.PAGE = "https://taiminator-opds.github.io/shelftechui.koplugin/wrapped/"

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local function base64url(data)
    local out, n = {}, #data
    for i = 1, n, 3 do
        local a, b, c = data:byte(i, i + 2)
        local v = a * 65536 + (b or 0) * 256 + (c or 0)
        local k = { math.floor(v / 262144) % 64, math.floor(v / 4096) % 64, math.floor(v / 64) % 64, v % 64 }
        out[#out + 1] = B64:sub(k[1] + 1, k[1] + 1) .. B64:sub(k[2] + 1, k[2] + 1)
            .. (b and B64:sub(k[3] + 1, k[3] + 1) or "") .. (c and B64:sub(k[4] + 1, k[4] + 1) or "")
    end
    return table.concat(out)
end

local function cut(t, n)
    if t == nil then return nil end
    t = tostring(t)
    if #t <= n then return t end
    return t:sub(1, n):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "…"
end

--- The year, small: everything the cards show, short keys. The device
--- draws its cards from this too (M.toR(M.payload(r))), so the phone's and
--- the device's are the same cards with the same numbers. Dates: YYYYMMDD.
-- (a JSON array can't hold a hole: a missing value goes as null)
local function A(...)
    local t, null = { ... }, require("rapidjson").null
    for i = 1, select("#", ...) do if t[i] == nil then t[i] = null end end
    return t
end
local function ymd(t) return t and tonumber(os.date("%Y%m%d", t)) or nil end
local function hrs(secs) return math.floor((secs or 0) / 360 + 0.5) / 10 end

function M.payload(r)
    local d = { v = 2, y = r.year, di = r.days_in_year, h = hrs(r.secs), dr = r.days_read, f = r.finished_n or #(r.finished or {}),
        p = r.pages, hi = r.highlights, no = r.notes, wo = r.words, ab = r.abandoned }
    if r.streak and r.streak.n then d.st = A(r.streak.n, ymd(r.streak.from), ymd(r.streak.to)) end
    d.m, d.hr = {}, {}
    for i = 1, 12 do d.m[i] = hrs(r.months and r.months[i]) end
    for i = 1, 24 do d.hr[i] = hrs(r.hours and r.hours[i]) end
    d.ph = r.peak_hour
    if r.busiest_day then d.bd = A(r.busiest_day.wday, math.floor((r.busiest_day.avg or 0) / 60 + 0.5)) end
    if r.longest and r.longest.title then d.lg = A(cut(r.longest.title, 60), r.longest.pages) end
    d.lh = {}
    for i = 1, math.min(3, #(r.long_haul or {})) do
        local b = r.long_haul[i]
        d.lh[i] = A(cut(b.title, 50), cut(b.author, 30), ymd(b.started), ymd(b.finished), b.days, b.isbn)
    end
    local t = r.top
    if t and t.title then
        d.t = A(cut(t.title, 70), cut(t.author, 40), hrs(t.secs), t.rating, t.days, t.isbn,
            t.sitting and t.sitting.secs and math.floor(t.sitting.secs / 60 + 0.5), t.sitting and ymd(t.sitting.at))
    end
    d.a, d.g = {}, {}
    for i = 1, math.min(5, #(r.authors or {})) do local a = r.authors[i] d.a[i] = A(cut(a.name, 40), a.books, a.secs and hrs(a.secs)) end
    for i = 1, math.min(4, #(r.genres or {})) do d.g[i] = A(cut(r.genres[i].name, 30), r.genres[i].pct) end
    if r.quote and r.quote.text then d.q = A(cut(r.quote.text, 160), cut(r.quote.title, 40), cut(r.quote.author, 30)) end
    if r.most_marked and r.most_marked.n then d.mm = A(cut(r.most_marked.title, 50), r.most_marked.n) end
    if r.persona then
        d.pe = { r.persona.name or "", {} }
        for i, f in ipairs(r.persona.facts or {}) do d.pe[2][i] = A(cut(f[1], 20), cut(f[2], 70)) end
    end
    -- the latest six finished, the latest first (the wall, and the cover's
    -- three): title, author and ISBN are how the phone finds each cover
    d.b = {}
    local fin = r.finished or {}
    for i = 1, math.min(6, #fin) do
        local b = fin[#fin - i + 1]
        d.b[i] = A(cut(b.title, 40), cut(b.author, 24), b.isbn)
    end
    return d
end

local B64I = {}
for i = 1, #B64 do B64I[B64:byte(i)] = i - 1 end
local function unbase64url(s)
    local out, acc, bits = {}, 0, 0
    for i = 1, #s do
        local v = B64I[s:byte(i)]
        if v then
            acc, bits = acc * 64 + v, bits + 6
            if bits >= 8 then
                bits = bits - 8
                local b = math.floor(acc / 2 ^ bits) % 256
                out[#out + 1] = string.char(b)
                acc = acc % 2 ^ bits
            end
        end
    end
    return table.concat(out)
end

--- A Wrapped link (a friend's, from Hardcover) back to its year; nil if
--- it isn't one.
function M.decode(link)
    local kind, body = tostring(link or ""):match("/wrapped/#([zj])([%w%-_]+)")
    if not kind then return nil end
    local ok, d = pcall(function()
        local raw = unbase64url(body)
        if kind == "z" then raw = require("ffi/zlib").zlib_uncompress(raw, 65536) end
        return require("rapidjson").decode(raw)
    end)
    return ok and type(d) == "table" and d.y and d or nil
end

--- A decoded year, as the cards draw it (what the link doesn't carry --
--- every finished book, the long haul's dates -- is left out).
local function clean(v, null)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do if x ~= null then out[k] = clean(x, null) end end
    return out
end

function M.toR(d, name, src)
    d = clean(d, require("rapidjson").null)
    local function secs(h) return (tonumber(h) or 0) * 3600 end
    local function t(n)
        n = tonumber(n)
        if not n then return nil end
        return os.time({ year = math.floor(n / 10000), month = math.floor(n / 100) % 100, day = n % 100, hour = 12 })
    end
    -- (the device's own covers: the files, by title)
    local fps = {}
    if src then
        for _i, b in ipairs(src.finished or {}) do if b.title then fps[b.title] = b.fp end end
        if src.top and src.top.title then fps[src.top.title] = src.top.fp end
        for _i, b in ipairs(src.long_haul or {}) do if b.title then fps[b.title] = b.fp end end
    end
    local function fpOf(title)
        if not title then return nil end
        if fps[title] then return fps[title] end
        local short = title:gsub("…$", "")
        for full, f in pairs(fps) do if full:sub(1, #short) == short then return f end end
    end
    local r = { year = d.y, friend = name, days_in_year = d.di or 365, secs = secs(d.h), days_read = d.dr or 0,
        pages = d.p or 0, highlights = d.hi or 0, notes = d.no or 0, words = d.wo or 0, abandoned = d.ab or 0,
        finished_n = d.f or 0, peak_hour = d.ph, months = {}, hours = {}, finished = {}, long_haul = {},
        authors = {}, genres = {} }
    local st = type(d.st) == "table" and d.st or { d.st }
    r.streak = { n = tonumber(st[1]) or 0, from = t(st[2]), to = t(st[3]) }
    for i = 1, 12 do r.months[i] = secs(d.m and d.m[i]) end
    for i = 1, 24 do r.hours[i] = secs(d.hr and d.hr[i]) end
    if type(d.bd) == "table" then r.busiest_day = { wday = d.bd[1], avg = (d.bd[2] or 0) * 60 } end
    if d.lg then r.longest = { title = d.lg[1], pages = d.lg[2] } end
    for i, b in ipairs(d.lh or {}) do
        r.long_haul[i] = { title = b[1], author = b[2], started = t(b[3]), finished = t(b[4]), days = b[5], isbn = b[6], fp = fpOf(b[1]) }
    end
    if d.t then
        r.top = { title = d.t[1], author = d.t[2], secs = secs(d.t[3]), rating = d.t[4], days = d.t[5], isbn = d.t[6],
            fp = fpOf(d.t[1]), sitting = d.t[7] and { secs = d.t[7] * 60, at = t(d.t[8]) } or nil }
    end
    for i, a in ipairs(d.a or {}) do r.authors[i] = { name = a[1], books = a[2], secs = a[3] and secs(a[3]) or nil } end
    for i, g in ipairs(d.g or {}) do r.genres[i] = { name = g[1], pct = g[2] } end
    -- (the finished books, oldest first, as the device keeps them)
    local b = d.b or {}
    for i = #b, 1, -1 do r.finished[#r.finished + 1] = { title = b[i][1], author = b[i][2], isbn = b[i][3], fp = fpOf(b[i][1]) } end
    if d.q then r.quote = { text = d.q[1], title = d.q[2], author = d.q[3] } end
    if d.mm then r.most_marked = { title = d.mm[1], n = d.mm[2] } end
    if d.pe then
        r.persona = { name = d.pe[1], facts = {} }
        for i, f in ipairs(d.pe[2] or {}) do
            r.persona.facts[i] = type(f) == "table" and { f[1], f[2] } or { "", tostring(f) }
        end
    end
    return r
end

--- The link the QR holds: the page, and the year after its # (zlib, then
--- base64url: "z…"; "j…" when it couldn't be squeezed).
function M.link(r)
    local json = require("rapidjson").encode(M.payload(r))
    local ok, z = pcall(function() return require("ffi/zlib").zlib_compress(json) end)
    if ok and type(z) == "string" and #z < #json then return M.PAGE .. "#z" .. base64url(z) end
    return M.PAGE .. "#j" .. base64url(json)
end

return M
