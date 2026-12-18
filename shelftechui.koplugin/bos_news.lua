--[[
News: court decisions and any RSS or Atom feed, read as books. The start
menu's news page shows them (lib/bookshelf_start_menu).

Sources (Store "news_sources", a list): { id, name, short, kind, url, on }
  kind "sccbrief"  the Supreme Court of Canada's Cases in Brief (scc-csc.ca):
                   its list is the headlines (date, case, citation); a case
                   opens as a book of its brief: the result, how the judges
                   split, and the plain-language summary (M.briefBook). (The
                   decisions themselves, on decisions.scc-csc.ca, turn
                   devices away with a browser check.)
  kind "rss"       any RSS or Atom feed: an item opens as a book of its page
                   (its <article> only, by KOReader's News downloader), else
                   of the feed's own text. Presets can say more:
                   only = text a title must have; feedtext = the book from
                   the feed's full text (content:encoded), no page fetched.
  The presets (M.PRESETS) can be switched off but not removed; feeds you add
  can be removed.
State (koreader/settings/stui_news.lua): per source its items (newest first,
  60 at most), when it was last checked and what went wrong (a court's site
  that asks for a browser check says so: "challenge").
Books go to <home>/News/<source>/ and are opened with KOReader's reader.

  M.sources()             the sources, presets first
  M.items(id)             items of one source, or of every source on (nil)
  M.unread()              how many items haven't been opened
  M.refresh(done, force)  checks the feeds in the background (not more than
                          every 30 minutes unless forced); done(changed)
  M.open(item, done)      makes the book if need be, then opens it
  M.addFeed(url, name), M.remove(id), M.toggle(id)
  M.pin(item, on)         a pinned item is never deleted
  M.purge()               deletes every item but the pinned ones (and the
                          books made from them); a deleted item doesn't come
                          back while the feed still lists it ("gone")
  M.autoPurge()           deletes items older than Store "news_keep_days"
                          (nil: never), pinned ones kept; run at each check
  M.KEEP_DAYS             the choices for it
  M.status(id)            "checked 5:42 PM", "checking…", or what went wrong
--]]

local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

M.PRESETS = {
    { id = "scc", name = _("Supreme Court of Canada"), short = "SCC", kind = "sccbrief",
      url = "https://www.scc-csc.ca/judgments-jugements/cb/" },
    { id = "thecourt", name = _("TheCourt.ca (Osgoode)"), short = "TheCourt", kind = "rss",
      url = "https://www.yorku.ca/osgoode/thecourt/feed/" },
    { id = "supremeadv", name = _("Supreme Advocacy (Slaw)"), short = "Slaw", kind = "rss",
      url = "https://www.slaw.ca/category/today/summaries-sunday/feed/", only = "Supreme", feedtext = true },
}

M.UA = "Mozilla/5.0 (Linux; Kindle) KOReader ShelfTechUI"
local KEEP, EVERY = 60, 30 * 60
M.KEEP_DAYS = { 1, 3, 7, 14, 30 }

local function Store() return require("bos_settings_store") end

-- ------------------------------------------------------------------ state

local state
local function file() return require("datastorage"):getSettingsDir() .. "/stui_news.lua" end
local function load()
    if state then return state end
    local ok, s = pcall(function() return require("luasettings"):open(file()) end)
    state = ok and s or nil
    return state
end
local function get(k) local s = load() return s and s:readSetting(k) end
local function put(k, v) local s = load() if s then s:saveSetting(k, v) s:flush() end end

function M.sources()
    local custom = Store().get("news_sources") or {}
    local off = Store().get("news_off") or {}
    local out = {}
    for _i, p in ipairs(M.PRESETS) do
        out[#out + 1] = { id = p.id, name = p.name, short = p.short, kind = p.kind, url = p.url,
            only = p.only, feedtext = p.feedtext, preset = true, on = not off[p.id] }
    end
    for _i, c in ipairs(custom) do
        out[#out + 1] = { id = c.id, name = c.name, short = c.short or c.name, kind = "rss", url = c.url,
            on = not off[c.id] }
    end
    return out
end

local function byId(id) for _i, s in ipairs(M.sources()) do if s.id == id then return s end end end

function M.items(id)
    local all = get("items") or {}
    local out = {}
    for _i, s in ipairs(M.sources()) do
        if s.on and (id == nil or id == s.id) then
            for _j, it in ipairs(all[s.id] or {}) do it.src = s.id out[#out + 1] = it end
        end
    end
    table.sort(out, function(a, b)
        if (a.date or "") ~= (b.date or "") then return (a.date or "") > (b.date or "") end
        return (a.seen or 0) > (b.seen or 0)
    end)
    return out
end

function M.unread()
    local n = 0
    for _i, it in ipairs(M.items()) do if not it.read then n = n + 1 end end
    return n
end

--- What went wrong with a source the last time, or nil.
function M.problemOf(id) return (get("errors") or {})[id] end

function M.status(id)
    if M._busy then return _("checking…") end
    local errs = get("errors") or {}
    local e = id and errs[id]
    if e == "challenge" then return _("its site wants a browser check")
    elseif e == "offline" then return _("not connected")
    elseif e then return T(_("couldn't check (%1)"), e) end
    local t = get("checked")
    return t and T(_("checked %1"), os.date("%H:%M", t)) or _("not checked yet")
end

-- ------------------------------------------------------------------ feeds

local ENT = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " " }
local function unent(s)
    s = s:gsub("&#[xX](%x+);", function(h) return require("util").unicodeCodepointToUtf8(tonumber(h, 16)) end)
    s = s:gsub("&#(%d+);", function(d) return require("util").unicodeCodepointToUtf8(tonumber(d)) end)
    return (s:gsub("&(%a+);", function(n) return ENT[n] or ("&" .. n .. ";") end))
end
local function plain(s)
    s = (s or ""):gsub("<!%[CDATA%[(.-)%]%]>", "%1")
    s = s:gsub("<br%s*/?>", "\n"):gsub("<[^>]+>", "")
    return (unent(s):gsub("[ \t\r]+", " "):gsub("\n%s*", "\n"):gsub("^%s+", ""):gsub("%s+$", ""))
end
local function tag(block, name)
    local v = block:match("<" .. name .. "[^>]*>(.-)</" .. name .. ">")
    return v and plain(v) or nil
end

local MONTHS = { jan = 1, feb = 2, mar = 3, apr = 4, may = 5, jun = 6, jul = 7, aug = 8, sep = 9, oct = 10, nov = 11, dec = 12 }
--- "2026-12-18" from an ISO date or an RFC 822 one ("Fri, 18 Dec 2026 …").
function M.isoDate(s)
    if not s then return nil end
    local y, m, d = s:match("(%d%d%d%d)%-(%d%d)%-(%d%d)")
    if y then return y .. "-" .. m .. "-" .. d end
    local d2, mon, y2 = s:match("(%d%d?)%s+(%a%a%a)%a*%s+(%d%d%d%d)")
    if d2 and MONTHS[mon:lower()] then return string.format("%s-%02d-%02d", y2, MONTHS[mon:lower()], tonumber(d2)) end
end

--- The items of an RSS or Atom document: { title, link, date, text }.
function M.parse(xml, kind)
    local out = {}
    if kind == "sccbrief" then
        -- the table's rows: date, case (its link), case number, citation
        local host = "https://www.scc-csc.ca"
        for row in xml:gmatch("<tr>(.-)</tr>") do
            local href, name = row:match('<a href="(/judgments%-jugements/cb/[^"]+)">(.-)</a>')
            if href then
                local cells = {}
                for c in row:gmatch("<td[^>]*>(.-)</td>") do cells[#cells + 1] = plain(c) end
                local cite = cells[4]
                out[#out + 1] = { title = plain(name), link = host .. href, date = M.isoDate(cells[1]),
                    cite = cite and cite:find("%d") and cite or nil }
                if #out >= KEEP then break end
            end
        end
        return out
    end
    local blocks = {}
    for b in xml:gmatch("<item[%s>].-</item>") do blocks[#blocks + 1] = b end
    if #blocks == 0 then for b in xml:gmatch("<entry[%s>].-</entry>") do blocks[#blocks + 1] = b end end
    for _i, b in ipairs(blocks) do
        local link = tag(b, "link")
        if not link or link == "" then
            link = b:match('<link[^>]-rel="alternate"[^>]-href="([^"]+)"') or b:match('<link[^>]-href="([^"]+)"')
            link = link and unent(link)
        end
        local it = {
            title = tag(b, "title") or "",
            link = link,
            date = M.isoDate(tag(b, "pubDate") or tag(b, "published") or tag(b, "updated") or tag(b, "dc:date")),
            text = tag(b, "description") or tag(b, "summary") or tag(b, "content"),
        }
        if it.link then out[#out + 1] = it end
    end
    return out
end

--- (background only) an item's full text in its feed (content:encoded), as HTML.
function M.feedText(xml, link)
    for b in xml:gmatch("<item[%s>].-</item>") do
        if tag(b, "link") == link then
            local v = b:match("<content:encoded[^>]*>(.-)</content:encoded>")
            return v and (v:gsub("^%s*<!%[CDATA%[", ""):gsub("%]%]>%s*$", ""))
        end
    end
end

--- (background only) a page: body, code
function M._get(url)
    local http = url:match("^https") and require("ssl.https") or require("socket.http")
    local socketutil = require("socketutil")
    for _i = 1, 4 do
        local sink = {}
        socketutil:set_timeout(10, 45)
        local _r, code, headers = http.request{ url = url, method = "GET", sink = socketutil.table_sink(sink),
            headers = { ["User-Agent"] = M.UA, ["Accept"] = "*/*" } }
        socketutil:reset_timeout()
        if (code == 301 or code == 302 or code == 303 or code == 307 or code == 308) and headers and headers.location then
            local loc = headers.location
            if loc:sub(1, 1) == "/" then loc = url:match("^(https?://[^/]+)") .. loc end
            url = loc
        else
            return table.concat(sink), code
        end
    end
    return nil, "redirects"
end

--- What went wrong with a page, or nil: "challenge" for a bot check.
function M.problem(body, code)
    if code ~= 200 then
        if (code == 403 or code == 429 or code == 405) and body and (body:find("captcha%-delivery") or body:find("[Dd]ata[Dd]ome")) then
            return "challenge"
        end
        return tostring(code)
    end
    if not body or #body < 400 and (body:find("enable JS") or body:find("captcha")) then return "challenge" end
end

-- ------------------------------------------------------------------ checking

function M.refresh(done, force)
    if M._busy then return end
    if not force and (get("checked") or 0) > os.time() - EVERY then return end
    local NetworkMgr = require("ui/network/manager")
    if not NetworkMgr:isOnline() then
        if force then
            local errs = {}
            for _i, s in ipairs(M.sources()) do errs[s.id] = "offline" end
            put("errors", errs)
            if done then done(true) end
        end
        return
    end
    local todo = {}
    for _i, s in ipairs(M.sources()) do if s.on then todo[#todo + 1] = { id = s.id, url = s.url, kind = s.kind, only = s.only } end end
    if #todo == 0 then return end
    M._busy = true
    require("bos_store").Async.run(function()
        local res = {}
        for _i, s in ipairs(todo) do
            local body, code = M._get(s.url)
            local why = M.problem(body, code)
            local ok, items = false, nil
            if not why then ok, items = pcall(M.parse, body, s.kind) end
            if ok and s.only then
                local keep = {}
                for _j, it in ipairs(items) do if it.title:find(s.only, 1, true) then keep[#keep + 1] = it end end
                items = keep
            end
            res[s.id] = { err = why or (not ok and "feed") or nil, items = ok and items or nil, title = body and body:match("<title[^>]*>(.-)</title>") }
        end
        return res
    end, function(ok, res)
        M._busy = false
        if not ok or type(res) ~= "table" then if done then done(false) end return end
        local all, errs = get("items") or {}, {}
        local now = os.time()
        for id, r in pairs(res) do
            errs[id] = r.err
            if r.items then
                local old, keep = {}, {}
                local gone = get("gone") or {}
                for _i, it in ipairs(all[id] or {}) do old[it.link] = it end
                for _i, it in ipairs(r.items) do
                    local o = old[it.link]
                    if o then it.read, it.file, it.seen, it.pinned = o.read, o.file, o.seen, o.pinned end
                    it.seen = it.seen or now
                    if not gone[it.link] then keep[#keep + 1] = it end
                    old[it.link] = nil
                end
                -- (what the feed no longer lists stays, newest first, to KEEP;
                -- but not from another site, as when a source moves)
                local host = function(u) return (u or ""):match("^%a+://([^/]+)") end
                local here = host(r.items[1] and r.items[1].link)
                for _l, it in pairs(old) do
                    if not here or host(it.link) == here then keep[#keep + 1] = it end
                end
                table.sort(keep, function(a, b) return (a.date or "") > (b.date or "") end)
                while #keep > KEEP do table.remove(keep) end
                all[id] = keep
            end
        end
        -- (items of a source that's gone, ONCA's for one: dropped)
        local known = {}
        for _i, src in ipairs(M.sources()) do known[src.id] = true end
        for id in pairs(all) do if not known[id] then all[id] = nil end end
        put("items", all)
        put("errors", errs)
        put("checked", now)
        M.autoPurge()
        if done then done(true) end
    end, 60)
end

-- ------------------------------------------------------------------ sources

function M.toggle(id)
    local off = Store().get("news_off") or {}
    off[id] = not off[id] or nil
    Store().set("news_off", next(off) and off or nil)
end

function M.addFeed(url, name)
    url = (url or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if url == "" then return end
    if not url:match("^https?://") then url = "https://" .. url end
    local custom = Store().get("news_sources") or {}
    local host = url:match("^https?://([^/]+)") or url
    name = (name and name ~= "") and name or host:gsub("^www%.", "")
    local id = "f" .. os.time()
    custom[#custom + 1] = { id = id, name = name, short = name, url = url }
    Store().set("news_sources", custom)
    put("checked", nil)
    return id
end

function M.remove(id)
    local custom, keep = Store().get("news_sources") or {}, {}
    for _i, c in ipairs(custom) do if c.id ~= id then keep[#keep + 1] = c end end
    Store().set("news_sources", #keep > 0 and keep or nil)
    local all = get("items") or {}
    all[id] = nil
    put("items", all)
end

-- ------------------------------------------------------------------ books

local CSS = [[
body { font-family: serif; line-height: 1.35; }
h1 { font-size: 1.4em; margin: 0 0 .3em; text-align: left; }
h2 { font-size: 1.2em; margin: 1.2em 0 .4em; }
h3, h4, h5, h6 { font-size: 1.05em; margin: 1em 0 .3em; }
p { margin: .35em 0; text-indent: 0; text-align: justify; }
p.cite, p.subj { margin: 0; color: #444; }
p.subj { font-style: italic; margin-bottom: 1em; }
table { border-collapse: collapse; margin: .6em 0; }
td, th { border: 1px solid #888; padding: .15em .4em; vertical-align: top; }
ul.info { margin: .4em 0 1em; padding-left: 1.2em; font-size: .92em; }
]]

local function xmlEsc(s) return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;")) end

--- (background only) writes an EPUB: meta { title, author, date, lang },
--- the body's HTML, and its contents { { level, id, text } }.
function M.writeEpub(path, meta, body, toc)
    local Archiver = require("ffi/archiver")
    local epub = Archiver.Writer:new{}
    local tmp = path .. ".part"
    if not epub:open(tmp, "epub") then return false end
    local now = os.time()
    local title = xmlEsc(meta.title or "")
    epub:setZipCompression("store")
    epub:addFileFromMemory("mimetype", "application/epub+zip", now)
    epub:setZipCompression("deflate")
    epub:addFileFromMemory("META-INF/container.xml", [[<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>]], now)
    epub:addFileFromMemory("OEBPS/content.opf", string.format([[<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="id" version="2.0">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>%s</dc:title><dc:creator>%s</dc:creator><dc:date>%s</dc:date><dc:language>%s</dc:language>
<dc:identifier id="id">%s</dc:identifier><dc:subject>%s</dc:subject>
</metadata>
<manifest>
<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
<item id="css" href="style.css" media-type="text/css"/>
<item id="text" href="text.html" media-type="application/xhtml+xml"/>
</manifest>
<spine toc="ncx"><itemref idref="text"/></spine>
</package>]], title, xmlEsc(meta.author or ""), meta.date or "", meta.lang or "en", xmlEsc(meta.id or path),
        xmlEsc(meta.subject or "")), now)
    local nav, depth = {}, 1
    for i, t in ipairs(toc) do
        depth = math.max(depth, t.level)
        nav[#nav + 1] = { t = t, i = i }
    end
    -- (nested by level, as a book's contents are)
    local parts, open = {}, {}
    for _i, n in ipairs(nav) do
        while #open > 0 and open[#open] >= n.t.level do parts[#parts + 1] = "</navPoint>" table.remove(open) end
        parts[#parts + 1] = string.format('<navPoint id="n%d" playOrder="%d"><navLabel><text>%s</text></navLabel><content src="text.html#%s"/>',
            n.i, n.i, xmlEsc(n.t.text), n.t.id)
        open[#open + 1] = n.t.level
    end
    for _i = 1, #open do parts[#parts + 1] = "</navPoint>" end
    epub:addFileFromMemory("OEBPS/toc.ncx", string.format([[<?xml version="1.0" encoding="utf-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
<head><meta name="dtb:uid" content="%s"/><meta name="dtb:depth" content="%d"/></head>
<docTitle><text>%s</text></docTitle><navMap>%s</navMap></ncx>]], xmlEsc(meta.id or path), depth, title, table.concat(parts)), now)
    epub:addFileFromMemory("OEBPS/style.css", CSS, now)
    local html = string.format([[<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>%s</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
<body>%s</body></html>]], title, body)
    epub:addFileFromMemory("OEBPS/text.html", html, now)
    epub:close()
    return os.rename(tmp, path) and true or false
end

-- HTML balanced for a book's XHTML (unclosed tags closed), else as it was.
local function balance(body)
    local ok, cre = pcall(require, "libs/libkoreader-cre")
    local okB, bal = pcall(function() return ok and cre.getBalancedHTML("<html><body>" .. body .. "</body></html>", 0x0) end)
    if okB and type(bal) == "string" and bal:find("<body") then
        return (bal:gsub("^.-<body[^>]*>", ""):gsub("</body>.*$", ""))
    end
    return body
end

-- a book's heading: the title, then "citation · date"
local function head(item)
    local h = '<h1 id="t">' .. xmlEsc(item.title or "") .. "</h1>"
    local cite = {}
    if item.cite and item.cite ~= "" then cite[#cite + 1] = item.cite end
    if item.date then cite[#cite + 1] = item.date end
    if #cite > 0 then h = h .. '<p class="cite">' .. xmlEsc(table.concat(cite, " \u{00B7} ")) .. "</p>" end
    return h
end

--- A Case in Brief page made into a book's body: the details (date,
--- citation, how the judges split, where it came from) and the summary.
function M.briefBook(page, item)
    local main = page:match("<main.-</main>") or page
    -- (the details box's list, less the lines that only link elsewhere, the
    -- lower courts' rulings, on CanLII, and what the heading says)
    local info = main:match('<div class="float%-box%-content">%s*<ul[^>]*>(.*)</ul>%s*</div>%s*</div>') or ""
    info = info:gsub("<li>%s*<strong>Lower court rulings</strong>.-</ul>%s*</li>", "")
        :gsub("<li>%s*<a [^>]*>.-</a>%s*</li>", "")
        -- (the date and citation: in the heading already)
        :gsub("<li>%s*<strong>Date</strong>.-</li>", ""):gsub("<li>%s*<strong>Neutral citation</strong>.-</li>", "")
    local sum = main:match('PDF Version</a>%s*</div>(.-)<div class="">')
        or main:match('<h3[^>]*>Case summary</h3>(.-)</main>') or ""
    local body = head(item) .. (info:find("<li>") and ('<ul class="info">' .. info .. "</ul>") or "") .. sum
    body = body:gsub("<a [^>]*>(.-)</a>", "%1"):gsub("<img[^>]*>", ""):gsub("<div[^>]*>", ""):gsub("</div>", "")
        :gsub('(<[uo]l) class="ps%-0"', "%1")
    return balance(body), { { level = 1, id = "t", text = item.title or "" } }
end

--- (background only) a web page's article as plain book HTML: the
--- <article> (else the <main>, else the body), without scripts, pictures,
--- forms, menus or styling; nil when there's little text in it.
function M.articleOf(page)
    page = page:gsub("<script.-</script>", ""):gsub("<style.-</style>", ""):gsub("<!%-%-.-%-%->", "")
    local a = page:find("<article[%s>]") or page:find("<main[%s>]") or page:find("<body[%s>]")
    if not a then return nil end
    local tagname = page:match("^<(%a+)", a)
    -- (its own closing tag: nested ones of the same kind counted)
    local depth, at, stop = 0, a, #page + 1
    while true do
        local i, j, close = page:find("<(/?)" .. tagname .. "[%s>]", at)
        if not i then break end
        depth = depth + (close == "/" and -1 or 1)
        if depth == 0 then stop = i break end
        at = j + 1
    end
    local s = page:sub(a, stop - 1)
    for _i, t in ipairs({ "script", "style", "noscript", "svg", "form", "nav", "header", "footer", "aside",
            "figure", "button", "iframe", "select" }) do
        s = s:gsub("<" .. t .. "[%s>].-</" .. t .. ">", "")
    end
    s = s:gsub("<img[^>]*>", ""):gsub("<input[^>]*>", "")
    s = s:gsub("<a [^>]*>(.-)</a>", "%1"):gsub("</?div[^>]*>", "\n"):gsub("</?span[^>]*>", "")
        :gsub("</?section[^>]*>", "\n"):gsub("<article[^>]*>", "")
    s = s:gsub("(<%a+%d?)%s[^>]*>", "%1>")
    s = s:gsub("<p>%s*</p>", "")
    if #plain(s) < 400 then return nil end
    return s
end

local function safe(s)
    return (require("util").getSafeFilename and require("util").getSafeFilename(s)) or s:gsub('[/\\:*?"<>|]', "_")
end

function M.folder(src)
    local home = G_reader_settings:readSetting("home_dir") or require("device").home_dir or "."
    return home .. "/News/" .. safe(src.short or src.name or src.id)
end

--- (background only) the book for an item: its path, or nil and why.
function M.build(item, src, dir)
    local util = require("util")
    util.makePath(dir)
    local name = item.title or "item"
    if item.cite and item.cite ~= "" then name = name .. " - " .. (item.cite:match("^[^·]+") or ""):gsub("%s+$", "") end
    local path = dir .. "/" .. safe(name):sub(1, 150) .. ".epub"
    if src.kind == "sccbrief" then
        local page, code = M._get(item.link)
        local why = M.problem(page, code)
        if why then return nil, why end
        local body, toc = M.briefBook(page, item)
        if not M.writeEpub(path, { title = item.title, author = src.name, date = item.date, id = item.link },
                body, toc) then
            return nil, "epub"
        end
        return path
    end
    local why
    if src.feedtext then
        -- the feed's own full text (no page fetched)
        local feed, code = M._get(src.url)
        why = M.problem(feed, code)
        local html = not why and M.feedText(feed, item.link)
        if html then
            local ok = M.writeEpub(path, { title = item.title, author = src.name, date = item.date, id = item.link },
                balance(head(item) .. html), { { level = 1, id = "t", text = item.title or "" } })
            if ok then return path end
        end
    else
        -- the page: its article (or its main part), text only
        local page, code = M._get(item.link)
        why = M.problem(page, code)
        local art = not why and M.articleOf(page)
        if art then
            local ok = M.writeEpub(path, { title = item.title, author = src.name, date = item.date, id = item.link },
                balance(head(item) .. art), { { level = 1, id = "t", text = item.title or "" } })
            if ok then return path end
        end
    end
    if item.text and item.text ~= "" then
        local body = head(item) .. "<p>" .. xmlEsc(item.text):gsub("\n", "</p><p>") .. "</p>"
        local ok = M.writeEpub(path, { title = item.title, author = src.name, date = item.date, id = item.link }, body,
            { { level = 1, id = "t", text = item.title or "" } })
        if ok then return path end
    end
    return nil, why or "page"
end

--- An item opened (read), or marked read or not by hand.
function M.markRead(item, read)
    if read == nil then read = true end
    local all = get("items") or {}
    for _i, it in ipairs(all[item.src] or {}) do
        if it.link == item.link then it.read = read or nil it.file = item.file or it.file end
    end
    put("items", all)
end

--- An item pinned (kept through every deletion) or not.
function M.pin(item, on)
    local all = get("items") or {}
    for _i, it in ipairs(all[item.src] or {}) do
        if it.link == item.link then it.pinned = on or nil end
    end
    item.pinned = on or nil
    put("items", all)
end

-- deletes the items `drop(it)` picks, with their books; remembers them as
-- gone (60 days, so a feed still listing them doesn't bring them back)
local function drop(pick)
    local all, gone = get("items") or {}, get("gone") or {}
    local now, n = os.time(), 0
    for id, list in pairs(all) do
        local keep = {}
        for _i, it in ipairs(list) do
            if not it.pinned and pick(it) then
                n = n + 1
                gone[it.link] = now
                if it.file then
                    pcall(function() require("docsettings"):open(it.file):purge() end)
                    os.remove(it.file)
                end
            else
                keep[#keep + 1] = it
            end
        end
        all[id] = keep
    end
    for link, t in pairs(gone) do if t < now - 60 * 86400 then gone[link] = nil end end
    put("items", all)
    put("gone", gone)
    return n
end

--- Deletes every item but the pinned ones; how many went.
function M.purge() return drop(function() return true end) end

--- Deletes what's older than the auto-delete setting (pinned ones kept).
function M.autoPurge()
    local days = Store().get("news_keep_days")
    if not days then return 0 end
    local cut = os.time() - days * 86400
    return drop(function(it) return (it.seen or 0) < cut end)
end

local function show(file)
    local rd = package.loaded["apps/reader/readerui"]
    local ReaderUI = require("apps/reader/readerui")
    if rd and rd.instance then
        rd.instance:switchDocument(file)
    else
        ReaderUI:showReader(file)
    end
end

function M.open(item, done)
    local lfs = require("libs/libkoreader-lfs")
    if item.file and lfs.attributes(item.file, "mode") == "file" then
        item.read = true
        M.markRead(item)
        if done then done(true) end
        return show(item.file)
    end
    local src = byId(item.src)
    if not src then return end
    local UIManager = require("ui/uimanager")
    local msg = require("ui/widget/infomessage"):new{ text = T(_("Getting %1…"), item.title or "") }
    UIManager:show(msg)
    local dir = M.folder(src)
    require("bos_store").Async.run(function() return { M.build(item, src, dir) } end, function(ok, r)
        UIManager:close(msg)
        local path, why = ok and r and r[1], ok and r and r[2] or "background"
        if not path then
            local text = why == "challenge" and _("The court's site asked for a browser check, so this decision can't be fetched from the Kindle. Read it on a computer.")
                or T(_("Couldn't get it (%1)."), tostring(why))
            UIManager:show(require("ui/widget/infomessage"):new{ text = text })
            if done then done(false) end
            return
        end
        item.file, item.read = path, true
        M.markRead(item)
        if done then done(true) end
        show(path)
    end, 120)
end

return M
