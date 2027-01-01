--[[
News: any RSS or Atom feed, read as books (presets: TheCourt.ca, on the
Supreme Court of Canada, and Slaw, the legal magazine). The start menu's
news page shows them (lib/bookshelf_start_menu).

Sources (Store "news_sources", a list): { id, name, short, kind, url, on }
  kind "rss"       any RSS or Atom feed: an item opens as a book of its page
                   (its <article> only: M.articleOf), else
                   of the feed's own text. A preset can say feedtext: the
                   book from the feed's full text (content:encoded) first,
                   the page only when it has none.
  The presets (M.PRESETS) can be switched off but not removed; feeds you add
  can be removed.
State (koreader/settings/stui_news.lua): per source its items (as its feed
  lists them, and the pinned ones), when it was last checked and what went
  wrong (a site that asks for a browser check says so: "challenge").
Books go to KOReader's own folder (stui_news/<source>/), out of the library.

  M.sources()             the sources, presets first
  M.items(id)             items of one source, or of every source on (nil);
                          pinned ones first, read ones (M.isRead) last, each
                          with .state ("done", "reading": from its book's
                          progress)
  M.unread()              how many items haven't been opened
  M.refresh(done, force, ids)  each feed replaced by what it lists now: the
                          items it no longer lists go unless pinned (the
                          feed only: downloaded books stay, auto-delete's). Forced: the feeds in ids (or all on),
                          now; else only the feeds set to refresh by
                          themselves (M.auto), when "news_every" says;
                          done(changed)
  M.auto(id), M.setAuto(id, on)  a feed refreshed by itself, or only by hand
  M.open(item, done)      makes the book if need be, then opens it:
                          done(true) just before it opens, done(false) when
                          it doesn't (a Headline only item: once its sheet
                          closes); an
                          item whose site gives no whole article (a teaser,
                          a video's caption, "read more") gets no book: it
                          stays in the feed as Headline only (.headline)
  M.addFeed(url, name), M.remove(id), M.toggle(id)
  M.itemOf(file)          the item a news book was made for
  M.offKOReaderNews()     KOReader's own News downloader kept off
  M.pin(item, on)         a pinned item is never deleted
  M.hide(item)            one item deleted, not to come back (a pinned one
                          stays: only deleting its book in the library takes it)
  M.purge()               deletes every item but the pinned ones (and the
                          books made from them); a deleted item doesn't come
                          back while the feed still lists it ("gone")
  M.autoPurge()           deletes the downloaded books (files in the news
                          folder) older than Store "news_keep_days" (nil:
                          never), pinned items' kept; the feed untouched
  M.KEEP_DAYS             the choices for it
  M.status(id)            "checked 5:42 PM", "checking…", or what went wrong
--]]

local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

M.PRESETS = {
    { id = "thecourt", name = _("TheCourt.ca (Osgoode)"), short = "TheCourt", kind = "rss",
      url = "https://www.yorku.ca/osgoode/thecourt/feed/" },
    -- (the whole magazine; its feed carries every article's text)
    { id = "supremeadv", name = _("Slaw"), short = "Slaw", kind = "rss",
      url = "https://www.slaw.ca/feed/", feedtext = true },
}

M.UA = "Mozilla/5.0 (Linux; Kindle) KOReader ShelfTechUI"
-- How often feeds set to refresh by themselves (Store "news_auto") are
-- looked at when the News page opens (Store "news_every", minutes; 0: every
-- time it opens). Other feeds: only with ⟳.
M.EVERY = { 0, 30, 60, 180, 360, 1440 }
M.KEEP_DAYS = { 1, 3, 7, 14, 30 }

local function Store() return require("bos_settings_store") end
function M.every()
    local m = Store().get("news_every")
    if m == nil or m < 0 then m = 30 end
    return m
end
function M.auto(id) return (Store().get("news_auto") or {})[id] == true end
function M.setAuto(id, on)
    local a = Store().get("news_auto") or {}
    a[id] = on or nil
    Store().set("news_auto", next(a) and a or nil)
end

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
            feedtext = p.feedtext, preset = true, on = not off[p.id] }
    end
    for _i, c in ipairs(custom) do
        out[#out + 1] = { id = c.id, name = c.name, short = c.short or c.name, kind = "rss", url = c.url,
            on = not off[c.id] }
    end
    return out
end

local function byId(id) for _i, s in ipairs(M.sources()) do if s.id == id then return s end end end

-- How far an item's book has been read: "done" (marked finished, or read to
-- the end), "reading" (opened, not finished), or nil. From the book's own
-- settings, read again only when they've changed.
local prog = {}
local function progress(it)
    if not it.file then return nil end
    local DocSettings = require("docsettings")
    local sidecar = DocSettings:findSidecarFile(it.file)
    if not sidecar then return nil end
    local t = require("libs/libkoreader-lfs").attributes(sidecar, "modification")
    local c = prog[it.file]
    if c and c.t == t then return c.state end
    local ok, ds = pcall(DocSettings.open, DocSettings, it.file)
    local state
    if ok and ds then
        local pf = ds:readSetting("percent_finished")
        local st = (ds:readSetting("summary") or {}).status
        if st == "complete" or (pf and pf >= 0.995) then state = "done"
        elseif pf and pf > 0 then state = "reading" end
    end
    prog[it.file] = { t = t, state = state }
    return state
end

--- Read: finished, or opened and not still being read (a Headline only
--- item looked at, say).
function M.isRead(it)
    return it.state == "done" or (it.read == true and it.state ~= "reading")
end

--- Items: pinned ones at the top, then newest first with those read at the
--- bottom. Each has .state: "done", "reading" or nil.
function M.items(id)
    local all = get("items") or {}
    local out = {}
    for _i, s in ipairs(M.sources()) do
        if s.on and (id == nil or id == s.id) then
            for _j, it in ipairs(all[s.id] or {}) do
                it.src = s.id
                it.state = progress(it)
                out[#out + 1] = it
            end
        end
    end
    table.sort(out, function(a, b)
        if (a.pinned or false) ~= (b.pinned or false) then return a.pinned == true end
        local da, db = M.isRead(a), M.isRead(b)
        if da ~= db then return db end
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
    local t = id and (get("checked_at") or {})[id] or get("checked")
    local s = t and T(_("checked %1"), os.date("%H:%M", t)) or _("not checked yet")
    -- (all feeds: one that couldn't be checked, named)
    if not id then
        for _i, src in ipairs(M.sources()) do
            local w = src.on and errs[src.id]
            if w then
                local what = w == "challenge" and _("wants a browser check") or T(_("couldn't check (%1)"), w)
                return s .. " \u{00B7} " .. (src.short or src.name) .. " " .. what
            end
        end
    end
    return s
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
-- A whole article: this much text at least, and well past the feed's own
-- summary (a teaser, a video's caption or a "read more" is a line or two).
M.FULL = 900
local function full(html, item)
    local n = #plain(html or "")
    return n >= M.FULL and n > 2 * #plain(item and item.text or "")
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
function M.parse(xml)
    local out = {}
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
            -- (the feed as it is now, not a copy kept along the way)
            headers = { ["User-Agent"] = M.UA, ["Accept"] = "*/*",
                ["Cache-Control"] = "no-cache", ["Pragma"] = "no-cache" } }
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

function M.refresh(done, force, ids)
    if M._busy then return end
    local want
    if ids then want = {} for _i, id in ipairs(ids) do want[id] = true end end
    local at = get("checked_at") or {}
    local due = os.time() - M.every() * 60
    local function pick(s)
        if not s.on then return false end
        if force then return not want or want[s.id] end
        return M.auto(s.id) and (at[s.id] or 0) <= due
    end
    local NetworkMgr = require("ui/network/manager")
    if not NetworkMgr:isOnline() then
        if force then
            local errs = get("errors") or {}
            for _i, s in ipairs(M.sources()) do if pick(s) then errs[s.id] = "offline" end end
            put("errors", errs)
            if done then done(true) end
        end
        return
    end
    -- (Delete all used to keep what it deleted from coming back: let it)
    if not get("gone2") then put("gone", nil) put("gone2", true) end
    -- (auto-delete used to keep what it deleted from coming back while the
    -- feed listed it, unread or not: those let go -- they went many at a
    -- time; one deleted by hand stays gone)
    if not get("gone3") then
        local gone, at = get("gone") or {}, {}
        for _l, t in pairs(gone) do at[t] = (at[t] or 0) + 1 end
        for l, t in pairs(gone) do if at[t] >= 3 then gone[l] = nil end end
        put("gone", gone)
        put("gone3", true)
    end
    local todo = {}
    for _i, s in ipairs(M.sources()) do if pick(s) then todo[#todo + 1] = { id = s.id, url = s.url } end end
    if #todo == 0 then return end
    M._busy = true
    -- each feed in a background job of its own, side by side: a slow or big
    -- one (a whole news site's) runs out of time alone, and says so
    local res, left = {}, #todo
    local function merged()
        M._busy = false
        local all, errs = get("items") or {}, get("errors") or {}
        local gone = get("gone") or {}
        local now = os.time()
        for id, r in pairs(res) do
            errs[id] = r.err
            if r.items then
                -- (the feed as it is now; what it no longer lists goes unless
                -- pinned -- the feed only: its book, if any, stays)
                local old, keep = {}, {}
                for _i, it in ipairs(all[id] or {}) do old[it.link] = it end
                for _i, it in ipairs(r.items) do
                    local o = old[it.link]
                    if o then it.read, it.file, it.seen, it.pinned, it.headline, it.covered, it.brief = o.read, o.file, o.seen, o.pinned, o.headline, o.covered, o.brief end
                    it.seen = it.seen or now
                    if not gone[it.link] or it.pinned then keep[#keep + 1] = it end
                    old[it.link] = nil
                end
                for _l, it in pairs(old) do
                    if it.pinned then keep[#keep + 1] = it end
                end
                table.sort(keep, function(a, b) return (a.date or "") > (b.date or "") end)
                all[id] = keep
                at[id] = now
            end
        end
        -- (items of a source that's gone, ONCA's for one: dropped)
        local known = {}
        for _i, src in ipairs(M.sources()) do known[src.id] = true end
        for id in pairs(all) do if not known[id] then all[id] = nil end end
        put("items", all)
        put("errors", errs)
        put("checked", now)
        put("checked_at", at)
        M.autoPurge()
        pcall(function() require("lib/bookshelf_book_repository").invalidateBookCache("news") end)
        if done then done(true) end
    end
    for _i, s in ipairs(todo) do
        require("bos_store").Async.run(function()
            local body, code = M._get(s.url)
            local why = M.problem(body, code)
            local ok, items = false, nil
            if not why then ok, items = pcall(M.parse, body) end
            return { err = why or (not ok and "feed") or nil, items = ok and items or nil }
        end, function(ok, r)
            res[s.id] = ok and type(r) == "table" and r or { err = (r == "timed out") and "timed out" or "background" }
            left = left - 1
            if left == 0 then merged() end
        end, 90)
    end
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
]]

local function xmlEsc(s) return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;")) end

-- ------------------------------------------------------------------ covers

-- A news book's cover: a newspaper's front page, its masthead the source,
-- its headline the title, then a picture and columns of print. 600 x 900.
local CW, CH = 600, 900

function M.cover(title, masthead, date, path)
    local Blitbuffer = require("ffi/blitbuffer")
    local Font = require("ui/font")
    local Screen = require("device").screen
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local Look = require("bos_look")
    local INK, GREY, PAPER = Blitbuffer.COLOR_BLACK, Blitbuffer.Color8(0x99), Blitbuffer.Color8(0xF4)
    -- (faces are asked in points and scaled to the screen: these are pixels)
    local unit = Screen:scaleBySize(1000) / 1000
    local function face(file, px) return Look.face(file, math.max(6, math.floor(px / unit + 0.5))) end
    local bb = Blitbuffer.new(CW, CH, Blitbuffer.TYPE_BB8)
    bb:fill(PAPER)
    local M0 = 30
    local W = CW - 2 * M0
    local function box(text, f, y, h, align)
        local tb = TextBoxWidget:new{ text = text, face = f, width = W, alignment = align or "center",
            fgcolor = INK, bgcolor = PAPER, height = h, height_overflow_show_ellipsis = true, line_height = 0.1 }
        local sz = tb:getSize()
        tb:paintTo(bb, M0, y)
        tb:free()
        return sz.h
    end
    -- the masthead, as big as fits on one line
    local mast = masthead and masthead ~= "" and masthead or "The News"
    local y = M0
    local px = 84
    local mf
    local TextWidget = require("ui/widget/textwidget")
    repeat
        mf = face("PirataOne-Regular.ttf", px)
        local tw = TextWidget:new{ text = mast, face = mf }
        local w1 = tw:getWidth()
        tw:free()
        if w1 <= W then break end
        px = px - 4
    until px < 30
    y = y + box(mast, mf, y, nil) + 6
    -- the rules and the date line
    bb:paintRect(M0, y, W, 4, INK)
    y = y + 9
    local dline = (date and date ~= "" and date or os.date("%A, %B %d, %Y")) .. "  \u{00B7}  " .. _("Late edition")
    y = y + box(dline, face("stui-LibreCaslonText-Italic.ttf", 19), y, nil)
    y = y + 4
    bb:paintRect(M0, y, W, 1, INK)
    y = y + 22
    -- the headline: the title, as big as fits in five lines
    local zone = 330
    local hpx = 88
    local hf, hh
    repeat
        hf = face("stui-LibreCaslonText-Bold.ttf", hpx)
        local tb = TextBoxWidget:new{ text = title or "", face = hf, width = W, alignment = "center", line_height = 0.1 }
        hh = tb:getSize().h
        tb:free()
        if hh <= zone then break end
        hpx = hpx - 3
    until hpx < 26
    -- (a short one sits in the middle of its room)
    local off = math.max(0, math.floor((zone - math.min(hh, zone)) / 2))
    bb:paintRect(M0, y, W, zone, PAPER)
    box(title or "", hf, y + off, zone - off, "center")
    y = y + zone + 22
    bb:paintRect(M0, y, W, 2, INK)
    y = y + 18
    -- a picture (hatched) on the left, columns of print beside and below
    local bottom = CH - M0
    local pw = math.floor(W * 0.46)
    local ph = math.min(230, bottom - y - 40)
    if ph > 60 then
        bb:paintRect(M0, y, pw, ph, Blitbuffer.Color8(0xC8))
        for k = -ph, pw, 10 do
            for t = 0, ph - 1, 2 do
                local x = M0 + k + t
                if x >= M0 and x < M0 + pw then bb:paintRect(x, y + t, 2, 2, Blitbuffer.Color8(0x8C)) end
            end
        end
        bb:paintBorder(M0, y, pw, ph, 1, INK)
    end
    local function column(x, y0, w, y1)
        local yy = y0
        while yy + 6 < y1 do
            local len = w
            -- (paragraphs end short now and then)
            if math.floor(yy / 9) % 7 == 6 then len = math.floor(w * 0.55) end
            bb:paintRect(x, yy, len, 4, GREY)
            yy = yy + 11
        end
    end
    local cx = M0 + pw + 18
    local cw = math.floor((M0 + W - cx - 18) / 2)
    column(cx, y, cw, bottom)
    column(cx + cw + 18, y, cw, bottom)
    bb:paintRect(cx + cw + 8, y, 1, bottom - y, GREY)
    if ph > 60 then
        local w3 = math.floor((pw - 18) / 2)
        column(M0, y + ph + 16, w3, bottom)
        column(M0 + w3 + 18, y + ph + 16, w3, bottom)
    end
    bb:writePNG(path)
    bb:free()
    return true
end

--- (background only) writes an EPUB: meta { title, author, date, lang,
--- masthead (a newspaper cover with that name, the title its headline) },
--- the body's HTML, and its contents { { level, id, text } }.
function M.writeEpub(path, meta, body, toc)
    local Archiver = require("ffi/archiver")
    local epub = Archiver.Writer:new{}
    local tmp = path .. ".part"
    if not epub:open(tmp, "epub") then return false end
    local now = os.time()
    local title = xmlEsc(meta.title or "")
    -- the cover (a newspaper's front page), when there's a masthead for it
    local cover
    if meta.masthead then
        local cp = path .. ".cover.png"
        if pcall(M.cover, meta.title, meta.masthead, meta.date, cp) then
            local f = io.open(cp, "rb")
            if f then cover = f:read("*a") f:close() end
        end
        os.remove(cp)
    end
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
<dc:identifier id="id">%s</dc:identifier><dc:subject>%s</dc:subject>%s
</metadata>
<manifest>
<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
<item id="css" href="style.css" media-type="text/css"/>
<item id="text" href="text.html" media-type="application/xhtml+xml"/>%s
</manifest>
<spine toc="ncx"><itemref idref="text"/></spine>
</package>]], title, xmlEsc(meta.author or ""), meta.date or "", meta.lang or "en", xmlEsc(meta.id or path),
        xmlEsc(meta.subject or ""), cover and '\n<meta name="cover" content="cover"/>' or "",
        cover and '\n<item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>' or ""), now)
    if cover then epub:addFileFromMemory("OEBPS/cover.png", cover, now) end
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
    if not os.rename(tmp, path) then return false end
    if meta.masthead then M.collect({ [path] = true }) end
    return true
end

-- ------------------------------------------------------------------ collection

-- Every news book is in the News collection; the News shelf shows it and the
-- other shelves leave it out (M.seed).
M.COLL = _("News")

--- files ({ [path] = true }) put in the News collection (made if need be).
function M.collect(files)
    pcall(function()
        local RC = require("readcollection")
        if not RC.coll[M.COLL] then RC:addCollection(M.COLL) end
        RC:addItemsMultiple(files, { [M.COLL] = true })
        RC:write({ [M.COLL] = true })
        -- (the shelves see it now, not after a library refresh)
        local Repo = package.loaded["lib/bookshelf_book_repository"]
        if type(Repo) == "table" then Repo.invalidateBookCache("news") end
    end)
end

--- KOReader's News downloader kept from loading (KOReader's own "disabled"
--- mark, Plugin management's): this News does its job, and it filled the
--- library with books. A KOReader update brings its files back, so it's
--- marked on every start. Developer settings → "Turn off KOReader's News
--- downloader" off (Store "koreader_news_off" false): it's left to load.
function M.offKOReaderNews()
    local off = Store().get("koreader_news_off") ~= false
    local d = G_reader_settings:readSetting("plugins_disabled") or {}
    if (d.newsdownloader == true) ~= off then
        d.newsdownloader = off or nil
        G_reader_settings:saveSetting("plugins_disabled", d)
    end
end

--- Once: the News collection (with the news books already here), kept off
--- every other shelf. The News shelf on home is your choice (M.setTab); the
--- one earlier versions put there by themselves taken away, once.
function M.seed()
    if not Store().get("news_shelf_seeded") then
        local files = {}
        for _id, list in pairs(get("items") or {}) do
            for _i, it in ipairs(list) do
                if it.file and lfs.attributes(it.file, "mode") == "file" then files[it.file] = true end
            end
        end
        M.collect(files)
        local ok, err = pcall(function()
            local TabModel = require("lib/bookshelf_tab_model")
            local tabs = TabModel.load()
            for _i, t in ipairs(tabs) do
                if t.id ~= "stui_news" then
                    t.filter = t.filter or {}
                    t.filter.collections_not = t.filter.collections_not or {}
                    t.filter.collections_not[M.COLL] = true
                end
            end
            TabModel.save(tabs)
        end)
        if not ok then require("logger").warn("ShelfTechUI: News kept off the shelves failed:", err) end
        Store().set("news_shelf_seeded", true)
    end
    if not Store().get("news_tab_optional") then
        if M.hasTab() then M.setTab(false) end
        Store().set("news_tab_optional", true)
    end
end

--- Whether home has the News shelf.
function M.hasTab()
    return require("lib/bookshelf_tab_model").getById("stui_news") ~= nil
end

--- The News shelf on home added (after For you, or last) or taken away.
function M.setTab(on)
    local TabModel = require("lib/bookshelf_tab_model")
    local tabs = TabModel.load()
    if on then
        if TabModel.getById("stui_news") then return end
        local shelf = { id = "stui_news", label = _("News"), icon = "\u{EA94}",
            source = { kind = "collection", id = M.COLL }, filter = {},
            sort_priority = { { key = "date_added", reverse = true } }, view_mode = "covers", enabled = true }
        local after
        for _i, t in ipairs(tabs) do if t.id == "stui_foryou" then after = t.id end end
        after = after or (tabs[#tabs] and tabs[#tabs].id)
        if after then TabModel.insertAfter(tabs, after, shelf) else tabs[#tabs + 1] = shelf end
    else
        TabModel.removeTree(tabs, "stui_news")
    end
    TabModel.save(tabs)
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

--- (background only) a web page's article as plain book HTML: the
--- <article> (else the <main>, else the body), without scripts, pictures,
--- forms, menus or styling; nil when there's little text in it.
function M.articleOf(page)
    page = page:gsub("<script.-</script>", ""):gsub("<style.-</style>", ""):gsub("<!%-%-.-%-%->", "")
    -- (a tag's own block: nested ones of the same kind counted)
    local function block(a)
        local tagname = page:match("^<(%a+)", a)
        local depth, at, stop = 0, a, #page + 1
        while true do
            local i, j, close = page:find("<(/?)" .. tagname .. "[%s>]", at)
            if not i then break end
            depth = depth + (close == "/" and -1 or 1)
            if depth == 0 then stop = i break end
            at = j + 1
        end
        return page:sub(a, stop - 1)
    end
    local function paras(b)
        local n = 0
        for p in b:gmatch("<p[%s>].-</p>") do n = n + #plain(p) end
        return n
    end
    -- the <article> with the most paragraph text (a page's first can be a
    -- teaser or a related story), else the <main>, else the body when it
    -- holds much more than either
    local best, most = nil, 0
    local at = 1
    while true do
        local a = page:find("<article[%s>]", at)
        if not a then break end
        local b = block(a)
        local n = paras(b)
        if n > most then best, most = b, n end
        at = a + 8
    end
    for _i, t in ipairs({ "main", "body" }) do
        local a = page:find("<" .. t .. "[%s>]")
        if a then
            local b = block(a)
            local n = paras(b)
            if n > (best and most * 1.5 or most) then best, most = b, n end
        end
    end
    if not best then return nil end
    local s = best
    for _i, t in ipairs({ "script", "style", "noscript", "svg", "form", "nav", "header", "footer", "aside",
            "figure", "button", "iframe", "select" }) do
        s = s:gsub("<" .. t .. "[%s>].-</" .. t .. ">", "")
    end
    s = s:gsub("<img[^>]*>", ""):gsub("<input[^>]*>", "")
    s = s:gsub("<a [^>]*>(.-)</a>", "%1"):gsub("</?div[^>]*>", "\n"):gsub("</?span[^>]*>", "")
        :gsub("</?section[^>]*>", "\n"):gsub("</?article[^>]*>", ""):gsub("</?main[^>]*>", ""):gsub("</?body[^>]*>", "")
    s = s:gsub("(<%a+%d?)%s[^>]*>", "%1>")
    s = s:gsub("<p>%s*</p>", "")
    if #plain(s) < 400 then return nil end
    return s
end

local function safe(s)
    return (require("util").getSafeFilename and require("util").getSafeFilename(s)) or s:gsub('[/\\:*?"<>|]', "_")
end

-- (out of the library: the News tab shows them, from the News collection,
-- and the library and its other shelves don't)
local function root() return require("datastorage"):getDataDir() .. "/stui_news" end

function M.folder(src)
    return root() .. "/" .. safe(src.short or src.name or src.id)
end

--- Once: news books from before (in the library's News folder) moved out,
--- with what KOReader keeps beside them, in the News collection still; an
--- item whose book is gone is one to fetch again.
function M.moveOut()
    if Store().get("news_moved") then return end
    local lfs = require("libs/libkoreader-lfs")
    local util = require("util")
    local home = G_reader_settings:readSetting("home_dir") or require("device").home_dir
    local old_root = home and (home .. "/News/")
    local all, moved = get("items") or {}, {}
    for id, list in pairs(all) do
        local src = byId(id)
        for _i, it in ipairs(list) do
            if it.file and lfs.attributes(it.file, "mode") ~= "file" then
                it.file, it.covered = nil, nil
            elseif it.file and src and old_root and it.file:sub(1, #old_root) == old_root then
                local dir = M.folder(src)
                util.makePath(dir)
                local to = dir .. "/" .. it.file:match("([^/]+)$")
                if os.rename(it.file, to) then
                    local sdr_from, sdr_to = it.file:gsub("%.[^./]+$", ".sdr"), to:gsub("%.[^./]+$", ".sdr")
                    if lfs.attributes(sdr_from, "mode") == "directory" then os.rename(sdr_from, sdr_to) end
                    pcall(function() require("readcollection"):removeItem(it.file) end)
                    moved[to] = true
                    it.file = to
                end
            end
        end
    end
    put("items", all)
    if next(moved) then M.collect(moved) end
    -- the library's News folders, emptied: gone
    if old_root and lfs.attributes(old_root, "mode") == "directory" then
        for name in lfs.dir(old_root) do
            if name ~= "." and name ~= ".." then pcall(lfs.rmdir, old_root .. name) end
        end
        pcall(lfs.rmdir, old_root:sub(1, -2))
    end
    Store().set("news_moved", true)
end

--- (background only) the book for an item: its path, or nil and why.
function M.build(item, src, dir)
    local util = require("util")
    util.makePath(dir)
    local name = item.title or "item"
    if item.cite and item.cite ~= "" then name = name .. " - " .. (item.cite:match("^[^·]+") or ""):gsub("%s+$", "") end
    local path = dir .. "/" .. safe(name):sub(1, 150) .. ".epub"
    local function write(html)
        return M.writeEpub(path, { title = item.title, author = src.name, date = item.date, id = item.link, masthead = src.short or src.name },
            balance(head(item) .. html), { { level = 1, id = "t", text = item.title or "" } }) and path
    end
    local why, best = nil, nil
    -- (the page's article, or the feed's own full text: whichever comes
    -- first for this source; a short one kept to show)
    local function page()
        local body, code = M._get(item.link)
        why = M.problem(body, code)
        return not why and M.articleOf(body) or nil
    end
    local function feed()
        local body, code = M._get(src.url)
        return not M.problem(body, code) and M.feedText(body, item.link) or nil
    end
    for _i, try in ipairs(src.feedtext and { feed, page } or { page, feed }) do
        local html = try()
        if html and full(html, item) and write(html) then return path end
        -- (its paragraphs kept apart: a list of one-line decisions reads as one)
        local text = html and plain((html:gsub("</p>", "</p>\n"))) or ""
        if #text > #(best or "") then best = text end
    end
    -- (only a headline and a line or two: no book)
    if why == "challenge" or why == "offline" then return nil, why end
    return nil, "short", best
end

--- An item opened (read), or marked read or not by hand.
function M.markRead(item, read)
    if read == nil then read = true end
    local all = get("items") or {}
    for _i, it in ipairs(all[item.src] or {}) do
        if it.link == item.link then
            it.read = read or nil
            it.file = item.file or it.file
            it.covered = item.covered or it.covered
            it.headline = item.headline
            it.brief = item.brief or it.brief
        end
    end
    put("items", all)
end

--- The item a news book was made for (its source in .src), or nil.
function M.itemOf(file)
    if not (file and file:find(root(), 1, true) == 1) then return nil end
    for id, list in pairs(get("items") or {}) do
        for _i, it in ipairs(list) do
            if it.file == file then it.src = id return it end
        end
    end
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

-- A news book (and what KOReader keeps for it) deleted.
local function unbook(path)
    pcall(function() require("docsettings"):open(path):purge() end)
    pcall(function() require("readcollection"):removeItem(path) end)
    os.remove(path)
end

-- Items dropped (not pinned ones), with their books. remember: they're
-- not brought back by their feed (hidden, or deleted for their age); Delete
-- all leaves them free to come back while the feed still lists them.
local function drop(pick, remember)
    local all, gone = get("items") or {}, get("gone") or {}
    local now, n = os.time(), 0
    for id, list in pairs(all) do
        local keep = {}
        for _i, it in ipairs(list) do
            if not it.pinned and pick(it) then
                n = n + 1
                if remember then gone[it.link] = now end
                if it.file then unbook(it.file) end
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

--- Books made of a feed's summary only (a line or two): gone,
--- their items kept in the feed as Headline only. Pinned ones stay. Once.
function M.dropShort()
    if Store().get("news_short_checked") then return end
    local lfs = require("libs/libkoreader-lfs")
    local Reader = require("ffi/archiver").Reader
    local all = get("items") or {}
    local changed = false
    for _id, list in pairs(all) do
        for _i, it in ipairs(list) do
            if it.file and not it.pinned and lfs.attributes(it.file, "mode") == "file" then
                local r = Reader:new()
                local html
                if r:open(it.file) then
                    for e in r:iterate() do
                        if e.path == "OEBPS/text.html" then html = r:extractToMemory(e.path) break end
                    end
                    r:close()
                end
                -- (the heading's in it too: the title and date)
                if html and #plain(html) - #plain(it.title or "") < M.FULL then
                    unbook(it.file)
                    it.file, it.covered, it.headline, changed = nil, nil, true, true
                end
            end
        end
    end
    if changed then
        put("items", all)
        pcall(function() require("lib/bookshelf_book_repository").invalidateBookCache("news") end)
    end
    Store().set("news_short_checked", true)
end

--- One item hidden for good: gone, with its book (not a pinned one: 0).
function M.hide(item)
    if item.pinned then return 0 end
    return drop(function(it) return it.link == item.link end, true)
end

--- Deletes every item but the pinned ones; how many went.
function M.purge()
    local n = drop(function() return true end)
    put("checked", nil)
    return n
end

--- The downloaded books (files in the news folder) older than the
--- auto-delete setting deleted, pinned items' kept; the feed isn't touched
--- (an item whose book went can be fetched again). How many went.
function M.autoPurge()
    local days = Store().get("news_keep_days")
    if not days then return 0 end
    local lfs = require("libs/libkoreader-lfs")
    local cut = os.time() - days * 86400
    local all = get("items") or {}
    local pinned, byfile = {}, {}
    for _id, list in pairs(all) do
        for _i, it in ipairs(list) do
            if it.file then byfile[it.file] = it if it.pinned then pinned[it.file] = true end end
        end
    end
    local n = 0
    local base = root()
    if lfs.attributes(base, "mode") ~= "directory" then return 0 end
    for d in lfs.dir(base) do
        local dir = base .. "/" .. d
        if d ~= "." and d ~= ".." and lfs.attributes(dir, "mode") == "directory" then
            for f in lfs.dir(dir) do
                local path = dir .. "/" .. f
                if f:match("%.epub$") and not pinned[path]
                        and (lfs.attributes(path, "modification") or os.time()) < cut then
                    unbook(path)
                    local it = byfile[path]
                    if it then it.file, it.covered = nil, nil end
                    n = n + 1
                end
            end
        end
    end
    if n > 0 then
        put("items", all)
        pcall(function() require("lib/bookshelf_book_repository").invalidateBookCache("news") end)
    end
    return n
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

--- News books made before they had covers: each given the newspaper cover
--- as its cover (KOReader's custom cover), a few at a time; true when any
--- changed.
function M.coverOld(max)
    local lfs = require("libs/libkoreader-lfs")
    local DocSettings = require("docsettings")
    local all = get("items") or {}
    local dir = require("datastorage"):getDataDir() .. "/cache/stui_news_covers"
    local n, changed = 0, false
    for id, list in pairs(all) do
        local src = byId(id)
        for _i, it in ipairs(list) do
            if n >= (max or 4) then break end
            if it.file and not it.covered and lfs.attributes(it.file, "mode") == "file" then
                n = n + 1
                lfs.mkdir(dir)
                local png = dir .. "/" .. (it.file:gsub("[^%w]", "_"):sub(-120)) .. ".png"
                local ok = pcall(M.cover, it.title, src and (src.short or src.name) or nil, it.date, png)
                if ok and pcall(DocSettings.flushCustomCover, DocSettings, it.file, png) then
                    it.covered, changed = true, true
                    -- (home shows the new cover)
                    pcall(function() require("lib/bookshelf_book_repository").forgetBook(it.file) end)
                end
                os.remove(png)
            end
        end
    end
    if changed then put("items", all) end
    return changed
end

--- A headline-only item in a sheet (the quote's): its title, what text
--- there is, where it's from, and Pin; what's behind it grayed. after: run
--- once it's closed (the News page under it, redrawn).
function M.showHeadline(item, after)
    local src = byId(item.src)
    local sub = {}
    if src then sub[#sub + 1] = src.short or src.name end
    if item.date then sub[#sub + 1] = item.date end
    local body = item.brief or (item.text and item.text ~= "" and plain(item.text)) or nil
    require("bos_daily").sheet{ caption = _("Headline only"), title = item.title, body = body,
        sub = table.concat(sub, " \u{00B7} "), dim = true, on_close = after,
        buttons = {
            { text = item.pinned and _("Unpin") or _("Pin"), dark = true, callback = function() M.pin(item, not item.pinned) end },
            { text = _("Close"), callback = function() end },
        } }
end

function M.open(item, done)
    local lfs = require("libs/libkoreader-lfs")
    -- (a headline only, known: its sheet, nothing fetched)
    if item.headline and not item.file then
        item.read = true
        M.markRead(item)
        return M.showHeadline(item, function() if done then done(false) end end)
    end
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
        if not path and why == "short" then
            item.headline, item.brief = true, r[3]
            M.markRead(item, item.read or false)
            M.showHeadline(item, function() if done then done(false) end end)
            return
        end
        if not path then
            local text
            if why == "challenge" then
                text = _("The site asked for a browser check, so this can't be fetched from the Kindle. Read it on a computer.")
            else
                text = T(_("Couldn't get it (%1)."), tostring(why))
            end
            UIManager:show(require("ui/widget/infomessage"):new{ text = text })
            if done then done(false) end
            return
        end
        item.file, item.read, item.covered, item.headline = path, true, true, nil
        M.markRead(item)
        if done then done(true) end
        show(path)
    end, 120)
end

return M
