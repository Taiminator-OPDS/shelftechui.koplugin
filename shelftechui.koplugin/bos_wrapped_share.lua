--[[
Wrapped's sharing: your year on a phone, by a QR code.

  M.link(r)    a link to the project's Wrapped page with your year packed
               into it (after the #): the phone draws every card itself,
               covers too (looked up by title and author from the phone) --
               to save or share them -- with no Wi-Fi on this device and
               nothing sent from it
  M.text(r)    the year as a few lines of text (the Text QR)
--]]

local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

local function hours(secs)
    local h = secs / 3600
    if h >= 10 then return tostring(math.floor(h + 0.5)) end
    return string.format("%.1f", h)
end

function M.text(r)
    local lines = { T(_("My %1 in books"), r.year), "" }
    table.insert(lines, T(_("%1 hours of reading"), hours(r.secs or 0)))
    table.insert(lines, T(#r.finished == 1 and _("%1 book finished") or _("%1 books finished"), #r.finished))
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
    t = tostring(t or "")
    if #t <= n then return t end
    return t:sub(1, n):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") .. "…"
end

--- The year, small: what the page's cards need, short keys.
function M.payload(r)
    local function hrs(secs) return math.floor((secs or 0) / 360 + 0.5) / 10 end
    local d = { v = 1, y = r.year, h = hrs(r.secs), dr = r.days_read, f = #(r.finished or {}), p = r.pages,
        hi = r.highlights, no = r.notes, wo = r.words, ab = r.abandoned }
    if r.streak and r.streak.n then d.st = r.streak.n end
    d.m = {}
    for i = 1, 12 do d.m[i] = hrs(r.months and r.months[i]) end
    if r.peak_hour then d.ph = r.peak_hour end
    if r.busiest_day then d.bd = r.busiest_day.wday end
    if r.longest and r.longest.title then d.lg = { cut(r.longest.title, 60), r.longest.pages } end
    if r.long_haul and r.long_haul[1] then
        local b = r.long_haul[1]
        d.lh = { cut(b.title, 60), b.days, cut(b.author, 30) }
    end
    if r.top and r.top.title then d.t = { cut(r.top.title, 70), cut(r.top.author, 40), hrs(r.top.secs), r.top.rating } end
    d.a = {}
    for i = 1, math.min(3, #(r.authors or {})) do d.a[i] = { cut(r.authors[i].name, 40), r.authors[i].books } end
    d.g = {}
    for i = 1, math.min(3, #(r.genres or {})) do d.g[i] = { cut(r.genres[i].name, 30), r.genres[i].pct } end
    if r.quote and r.quote.text then d.q = { cut(r.quote.text, 90), cut(r.quote.title, 30) } end
    if r.persona then
        d.pe = { r.persona.name, {} }
        for i, f in ipairs(r.persona.facts or {}) do if i <= 2 then d.pe[2][i] = cut(f.text or f.label, 70) end end
    end
    d.b = {}
    -- (the favourites card: the best rated first, three: the link stays
    -- short enough for a QR code that scans at a glance). Titles and
    -- authors are how the page finds each book's cover (Open Library,
    -- else Google Books), on the phone.
    local fin = {}
    for _i, b in ipairs(r.finished or {}) do fin[#fin + 1] = b end
    table.sort(fin, function(a, b) return (a.rating or 0) > (b.rating or 0) end)
    for i = 1, math.min(3, #fin) do d.b[i] = { cut(fin[i].title, 40), fin[i].rating, cut(fin[i].author, 24) } end
    return d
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
