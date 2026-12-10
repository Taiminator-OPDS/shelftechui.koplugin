--[[
A book's details: Bookshelf's own book window (hold a book), and what we add
to it.

  M.show(fp)                  open Bookshelf's window for a book of yours
                              (from the store, a series page, the library
                              list…); KOReader's book information if
                              Bookshelf's home isn't there to host it
  M.setSummary(fp, k, v)      a book's status or rating, saved where
                              KOReader and Bookshelf read them
  M.window(spec)              the same window for a book that isn't on the
                              device (the store's, Hardcover's): its cover
                              as the banner, pills for what can be done,
                              About / Reviews / Quotes as tabs
  M.page(file, reader, opts)  KOReader's book page (Book status), redone: how
                              far you are, its status, your stars (kept here
                              and sent to Hardcover), your review; once
                              finished, what to read next. In a book: Keep
                              reading / Close book. M.finished(file): the
                              same, at a book's end (home, once it's closed)
  M.installEnd(ui)            in a book, KOReader's Book status and its end
                              open it (ReaderStatus)
  M.status(b)                 one answer, wherever a book shows, to "is it
                              mine, how far am I, is it on Hardcover"
  M.html(text)                plain text as the window's HTML
  M.similarStrip(book, w, modalRef, sp)  the About tab's "Similar" row:
                              books from the internet like this one (its
                              series and author first, then the rest of your
                              recommendations), covers, "In library" on the
                              ones you have; a tap opens the store on it (or
                              your own copy). nil when there are none.
--]]

local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local Screen = require("device").screen
local _ = require("gettext")
local logger = require("logger")

local Look = require("bos_look")
local UI = require("bos_ui")
local S = Look.S

local M = {}

local function repo()
    local ok, Repo = pcall(require, "lib/bookshelf_book_repository")
    return ok and Repo or nil
end

local function readerUI(fp)
    local R = package.loaded["apps/reader/readerui"]
    local ui = R and R.instance
    if ui and ui.document and ui.document.file == fp then return ui end
end

function M.show(fp, opts)
    local ok, done = pcall(function()
        local bw = require("bos_shelf").shelfWidget()
        if not (bw and bw._showBookDetail) or readerUI(fp) then return false end
        local Repo = repo()
        local book = Repo and Repo.buildBook and Repo.buildBook(fp) or { filepath = fp }
        bw:_showBookDetail(book, opts)
        return true
    end)
    if ok and done then return true end
    if not ok then logger.warn("ShelfTechUI: Bookshelf's book window:", done) end
    -- in a book, or without Bookshelf's home: KOReader's own
    local okI = pcall(function() require("apps/filemanager/filemanagerbookinfo"):show(fp) end)
    return okI
end

function M.setSummary(fp, field, value)
    local ui = readerUI(fp)
    local ok, err = pcall(function()
        local ds = ui and ui.doc_settings or require("docsettings"):open(fp)
        local summary = ds:readSetting("summary") or {}
        summary[field] = value
        summary.modified = os.date("%Y-%m-%d", os.time())
        ds:saveSetting("summary", summary)
        if not ui then ds:flush() end
        pcall(function() require("ui/widget/booklist").setBookInfoCacheProperty(fp, field, value) end)
    end)
    if not ok then logger.warn("ShelfTechUI: book status not saved:", err) end
    local Repo = repo()
    if Repo then
        pcall(Repo.invalidateProgressCache, fp)
        pcall(Repo.invalidateReadStateCache)
    end
    pcall(function() require("bos_recs").invalidate() end)
end

-- ---------------------------------------------------------------- the row

local function tface(size, bold, italic)
    return Look.text(size, bold, italic) or (bold and UI.boldFace(size)) or (italic and UI.italicFace(size)) or UI.face(size)
end

local function inside(p, r) return p and r and p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h end

local COLS = 4

-- One row of covers, COLS across, with their titles and authors under them.
local Similar = InputContainer:extend{
    width = nil,
    items = nil,       -- bos_online's picks
    modal = nil,       -- function() → the window this row is in
}

-- The row's measures for a width: cover w, h, gap, label height, height.
local function measures(width)
    local pad, gap = S(18), S(16)
    local cw = math.floor((width - 2 * pad - (COLS - 1) * gap - Look.SHADOW_SMALL) / COLS)
    local ch = math.floor(cw * 1.5)
    local label_h = S(44)
    return pad, gap, cw, ch, label_h, S(6) + ch + S(6) + label_h + S(10)
end

function Similar:init()
    local _p, _g, _cw, _ch, _lh, h = measures(self.width)
    self.height = h
    self.dimen = Geom:new{ w = self.width, h = h }
    self.hits = {}
    self.ges_events = { RTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } } }
    -- their covers, fetched now if they aren't on file (only the ones shown)
    local first = {}
    for i = 1, math.min(COLS, #self.items) do
        if not self.items[i].cover_path then first[#first + 1] = self.items[i] end
    end
    if #first > 0 then
        pcall(function()
            require("bos_online").fetchCovers(first, function()
                self:reload()
            end, COLS)
        end)
    end
end

function Similar:reload()
    local ok, list = pcall(function() return require("bos_online").forBook(self.query) end)
    if ok and list then self.items = list end
    if self.dimen and self.dimen.x then
        UIManager:setDirty(self.show_parent or "all", function() return "ui", self.dimen end)
    end
end

function Similar:getSize() return Geom:new{ w = self.width, h = self.height } end

function Similar:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    self.hits = {}
    local pad, gap, cw, ch = measures(self.width)
    local Online = require("bos_online")
    local Page = require("bos_page")
    for k = 1, COLS do
        local it = self.items[k]
        if not it then break end
        local cx = x + pad + (k - 1) * (cw + gap)
        local cy = y + S(6)
        Look.box(bb, cx, cy, cw, ch, { shadow = Look.SHADOW_SMALL, border = math.max(1, S(1)) })
        local drawn = false
        if it.cover_path then
            local okI, img = pcall(function()
                return require("ui/renderimage"):renderImageFile(it.cover_path, false, cw - 2, ch - 2)
            end)
            if okI and img then
                bb:blitFrom(img, cx + math.floor((cw - img:getWidth()) / 2), cy + math.floor((ch - img:getHeight()) / 2),
                    0, 0, img:getWidth(), img:getHeight())
                img:free()
                drawn = true
            end
        end
        if not drawn then
            local fs = math.max(10, math.floor(cw / 9))
            Page.wrap(bb, it.title or "", Look.serif(fs, true), cx + S(6), cy + S(8), cw - S(12), 5, math.floor(fs * 1.5))
        end
        if it.owned then Online.paintBadge(bb, cx + 1, cy, cw - 2, ch - 1) end
        local th = Page.wrap(bb, it.title or "", tface(12, true), cx, cy + ch + S(6), cw, 2, S(17))
        if it.author and it.author ~= "" and th < S(30) then
            Page.wrap(bb, it.author, Look.serif(11, false, true), cx, cy + ch + S(6) + th, cw, 1, S(16), Look.GRAY)
        end
        table.insert(self.hits, { rect = Geom:new{ x = cx - S(4), y = cy - S(4), w = cw + S(8), h = self.height - S(4) }, fn = function() self:open(it) end })
    end
end

--- A book tapped: the window closes, and the store opens on it (or your own
--- copy's window, when it's in your library).
function Similar:open(it)
    local modal = self.modal and self.modal()
    local item = it.pick or it
    UIManager:nextTick(function()
        if modal then pcall(function() if modal.onClose then modal:onClose() else UIManager:close(modal) end end) end
        UIManager:nextTick(function()
            local ok, err = pcall(function() require("bos_online").showSheet(item) end)
            if not ok then logger.warn("ShelfTechUI: opening a recommendation:", err) end
        end)
    end)
end

function Similar:onRTap(_, ges)
    for k = #self.hits, 1, -1 do
        local h = self.hits[k]
        if inside(ges.pos, h.rect) then
            -- (no flash: inside the About tab's scroll this row is drawn
            -- off screen first, so its rects aren't the screen's)
            h.fn()
            return true
        end
    end
    return false
end

--- The row for a book of yours (Bookshelf's record of it), `width` wide;
--- nil for a remote record or when there's nothing to show.
function M.similarStrip(book, width, modalRef, show_parent)
    if type(book) ~= "table" or type(book.filepath) ~= "string" or book.is_remote or book.is_folder then return nil end
    local okS, Sources = pcall(require, "lib/bookshelf_sources")
    if okS and Sources.isRemotePath and Sources.isRemotePath(book.filepath) then return nil end
    local Online = require("bos_online")
    if not Online.enabled() then return nil end
    local query = { title = book.title, authors = book.authors or {}, series = book.series_name }
    local ok, list = pcall(Online.forBook, query)
    if not (ok and type(list) == "table" and #list > 0) then return nil end
    return Similar:new{ width = width, items = list, query = query, modal = modalRef, show_parent = show_parent }
end

-- ---------------------------------------------------------------- one window


local function esc(t)
    return (tostring(t or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

--- Text (a description, possibly with its own tags) as the window's HTML:
--- tags dropped, blank lines as paragraphs. `lead`: a line in italics first.
function M.html(text, lead)
    local t = tostring(text or ""):gsub("<[^>]+>", "\n"):gsub("&nbsp;", " "):gsub("\r", "")
    local out = {}
    if lead and lead ~= "" then out[#out + 1] = "<p><i>" .. esc(lead) .. "</i></p>" end
    for para in (t .. "\n\n"):gmatch("(.-)\n%s*\n") do
        para = para:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
        if para ~= "" then out[#out + 1] = "<p>" .. esc(para) .. "</p>" end
    end
    return #out > 0 and table.concat(out) or "<p></p>"
end

--- Reviews or quotes ({ text, who, rating, likes }) as the window's HTML.
function M.htmlList(items, empty, is_quote)
    if not items or #items == 0 then return "<p><i>" .. esc(empty) .. "</i></p>" end
    local out = {}
    for _i, it in ipairs(items) do
        local bits = {}
        if it.rating then bits[#bits + 1] = "\u{2605} " .. (string.format("%.1f", it.rating):gsub("%.0$", "")) end
        local who = it.who and (it.who.name ~= "" and it.who.name or it.who.username)
        if who then bits[#bits + 1] = esc(who) end
        if (it.likes or 0) > 0 then bits[#bits + 1] = tostring(it.likes) .. " \u{2665}" end
        local body = esc(tostring(it.text or ""):gsub("<[^>]+>", " "))
        out[#out + 1] = (is_quote and "<p><i>" .. body .. "</i></p>" or "<p>" .. body .. "</p>")
            .. (#bits > 0 and ("<p><small>" .. table.concat(bits, " \u{00B7} ") .. "</small></p>") or "") .. "<hr/>"
    end
    return table.concat(out)
end

--- The book window's html as plain paragraphs (its body is a text box).
local function plain(html)
    local t = tostring(html or "")
    t = t:gsub("<hr%s*/?>", "\n\u{2015}\n"):gsub("</?p[^>]*>", "\n"):gsub("<br%s*/?>", "\n")
    t = t:gsub("<[^>]+>", "")
    t = t:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("&nbsp;", " "):gsub("&amp;", "&")
    t = t:gsub("[ \t]+\n", "\n"):gsub("\n\n\n+", "\n\n")
    return (t:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- A book that isn't on the device, in a card in the middle of the screen,
--- like every other window here. spec:
---   book   { title, author, cover_path }
---   line   what it is, under the author (where it's from, its year…)
---   tabs   { { id = "description" | "reviews" | "quotes", label, html } … }
---   pills  { { label, on_tap, on_hold, dim } … }: the first, the main key,
---          across the card; the rest two to a row (a long label is cut
---          short with …, never past the card)
---   on_close
--- Returns a handle: :set{ book, line, tabs, pills } changes what shows,
--- :close() closes it.
function M.window(spec)
    local Page = require("bos_page")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local h = { spec = spec, tab = 1, pg = 1 }
    local function tabs() return h.spec.tabs or {} end
    local page
    page = Page:new{
        caption = spec.caption or _("Book"),
        card = { w = Screen:getWidth(), h = math.floor(Screen:getHeight() * 0.9) },
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            local sp = h.spec
            local b = sp.book or {}
            -- the cover, the title, who wrote it, what it is
            local cw = math.min(S(130), math.floor(w * 0.3))
            local ch = math.floor(cw * 1.5)
            Look.box(bb, x, y, cw, ch, { shadow = Look.SHADOW_SMALL, fill = Look.PAPER })
            local okI, img = pcall(function()
                return b.cover_path and require("ui/renderimage"):renderImageFile(b.cover_path, false, cw - 2 * Look.LINE, ch - 2 * Look.LINE)
            end)
            if okI and img then
                bb:blitFrom(img, x + math.floor((cw - img:getWidth()) / 2), y + math.floor((ch - img:getHeight()) / 2),
                    0, 0, img:getWidth(), img:getHeight())
                img:free()
            else
                Page.wrap(bb, b.title or "", Page.serif(12, true), x + S(10), y + S(12), cw - S(20), 6, S(18))
            end
            local tx, tw = x + cw + S(18), w - cw - S(18)
            local ty = y
            ty = ty + Page.wrap(bb, b.title or "", Page.serif(19, true), tx, ty, tw, 3, S(27)) + S(4)
            if b.author and b.author ~= "" then
                ty = ty + Page.wrap(bb, b.author, Page.serif(15), tx, ty, tw, 2, S(22)) + S(8)
            end
            if sp.line and sp.line ~= "" then
                ty = ty + Page.wrap(bb, sp.line, Look.mono(10), tx, ty, tw, 4, S(17), Look.GRAY)
            end
            y = math.max(y + ch + Look.SHADOW_SMALL, ty) + S(18)
            -- the keys
            local pills = sp.pills or {}
            local gap = S(10)
            local function key(p, kx, ky, kw, kh, main)
                local on = main and not p.dim
                Look.button(bb, kx, ky, kw - Look.SHADOW_SMALL, kh, p.label,
                    { size = main and 13 or 12, on = on, enabled = not (p.dim and not p.on_tap), keep_case = true })
                if p.on_tap or p.on_hold then
                    self:hit(Geom:new{ x = kx, y = ky, w = kw, h = kh }, function() if p.on_tap then p.on_tap() end end,
                        p.on_hold and function() p.on_hold() end or nil)
                end
            end
            if pills[1] then
                key(pills[1], x, y, w, S(48), true)
                y = y + S(48) + gap
            end
            local half = math.floor((w - gap) / 2)
            for i = 2, #pills do
                local col = (i - 2) % 2
                if col == 0 and i > 2 then y = y + S(42) + gap end
                local last_alone = col == 0 and i == #pills
                key(pills[i], x + col * (half + gap), y, last_alone and w or half, S(42))
            end
            if #pills > 1 then y = y + S(42) + gap end
            y = y + S(8)
            -- About · Reviews · Quotes, then the words, a page at a time
            local list = tabs()
            h.tab = math.max(1, math.min(h.tab, #list))
            if #list > 1 then
                local seg = {}
                for i, t in ipairs(list) do seg[i] = { text = t.label, selected = i == h.tab, keep_case = true, size = 12 } end
                local _k, rects = Look.segments(bb, x, y, w - Look.SHADOW_SMALL, S(40), seg, nil, { size = 12 })
                for i, rr in ipairs(rects or {}) do
                    self:hit(rr, function(p) if h.tab ~= i then h.tab, h.pg = i, 1 p:refresh("ui") end end)
                end
                y = y + S(40) + Look.SHADOW_SMALL + S(14)
            elseif list[1] then
                y = y + Page.heading(bb, list[1].label, x, y, w) + S(6)
            end
            local foot = S(40)
            local bh = r.y + r.h - S(16) - foot - y
            if bh < S(60) or not list[h.tab] then return y end
            local tb = TextBoxWidget:new{ text = plain(list[h.tab].html), face = Page.serif(14), width = w,
                height = bh, fgcolor = Look.INK, line_height = 0.25 }
            local per = tb.lines_per_page or 1
            local pages = math.max(1, math.ceil(#(tb.vertical_string_list or {}) / math.max(1, per)))
            h.pg = math.max(1, math.min(h.pg, pages))
            for _i = 2, h.pg do tb:scrollDown() end
            tb:paintTo(bb, x, y)
            tb:free()
            h.pages = pages
            if pages > 1 then
                local fy = r.y + r.h - S(12) - foot
                local kw = S(56)
                local rp = Geom:new{ x = x, y = fy, w = kw, h = foot }
                local rn = Geom:new{ x = x + w - kw, y = fy, w = kw, h = foot }
                Look.label(bb, "\u{2039}", rp.x, fy, kw, foot, 16, { align = "left", color = h.pg > 1 and Look.INK or Look.LIGHT })
                Look.label(bb, "\u{203A}", rn.x, fy, kw, foot, 16, { align = "right", color = h.pg < pages and Look.INK or Look.LIGHT })
                Look.label(bb, h.pg .. " / " .. pages, x + kw, fy, w - 2 * kw, foot, 11, { align = "center", color = Look.GRAY })
                self:hit(rp, function(p) if h.pg > 1 then h.pg = h.pg - 1 p:refresh("ui") end end)
                self:hit(rn, function(p) if h.pg < pages then h.pg = h.pg + 1 p:refresh("ui") end end)
            end
            return r.y + r.h - S(20)
        end,
        on_swipe = function(self, dir)
            -- (up/left: on through the words; down at the top: it goes)
            if (dir == "north" or dir == "west") and h.pg < (h.pages or 1) then
                h.pg = h.pg + 1 self:refresh("ui")
            elseif (dir == "south" or dir == "east") and h.pg > 1 then
                h.pg = h.pg - 1 self:refresh("ui")
            elseif dir == "south" or dir == "east" then
                self:onClose()
            end
        end,
        on_close = function()
            h.closed = true
            if spec.on_close then spec.on_close() end
        end,
    }
    function h:set(t)
        if self.closed then return end
        for _i, k in ipairs{ "book", "line", "pills" } do if t[k] then self.spec[k] = t[k] end end
        if t.tabs then
            local old = self.spec.tabs or {}
            for _i, nt in ipairs(t.tabs) do
                local found
                for _j, ot in ipairs(old) do
                    if ot.id == nt.id then ot.html, ot.label, found = nt.html, nt.label or ot.label, true end
                end
                if not found then old[#old + 1] = nt end
            end
            self.spec.tabs = old
        end
        page:refresh("ui")
    end
    function h:close() if not self.closed then page:onClose() end end
    h.page = page
    page:show()
    return h
end

-- ---------------------------------------------------------------- one status

--- Where a book stands for you, from one place, so the shelf, the store and
--- Hardcover say the same: b is a book of yours ({ filepath }) or anyone's
--- ({ title, author }, a store result, a pick, a Hardcover book with .mine).
--- Returns { fp, pct, finished, hc } -- fp: your copy; pct: how far (0..1);
--- finished: true when done; hc: your Hardcover shelf for it (1 want to read,
--- 2 reading, 3 read, 4 paused, 5 did not finish), when known -- and its words.
local HC_WORDS
function M.status(b)
    local st = {}
    if type(b) ~= "table" then return st, nil end
    st.fp = b.filepath
    if not st.fp then
        pcall(function()
            local mine = require("bos_online").owned(b.pick or b)
            st.fp = mine and mine.filepath or nil
        end)
    end
    if st.fp then
        pcall(function()
            local Repo = repo()
            local pct, status = Repo.readProgress(st.fp)
            st.pct = tonumber(pct)
            st.finished = status == "complete"
        end)
        pcall(function()
            local l = require("bos_hardcover").linkFor(st.fp)
            st.hc = l and l.status or nil
        end)
    end
    if b.mine and b.mine.status then st.hc = b.mine.status end
    HC_WORDS = HC_WORDS or { _("Want to read"), _("Reading"), _("Read"), _("Paused"), _("Did not finish") }
    local words = {}
    if st.fp then
        if st.finished then words[#words + 1] = _("On this device · finished")
        elseif st.pct and st.pct > 0 then words[#words + 1] = require("ffi/util").template(_("On this device · %1% read"), math.floor(st.pct * 100 + 0.5))
        else words[#words + 1] = _("On this device") end
    end
    if st.hc and HC_WORDS[st.hc] then
        st.hc_words = "Hardcover: " .. HC_WORDS[st.hc]
        words[#words + 1] = st.hc_words
    end
    return st, #words > 0 and table.concat(words, "  \u{00B7}  ") or nil
end

-- ---------------------------------------------------------------- a book's end

--- What to read after `book` (a bos_recs library book): the next in its
--- series that's on the device; else nil, with the series' name and the
--- number wanted, for looking elsewhere.
local function nextAfter(file)
    local L = require("bos_recs").library()
    local me
    for _i, b in ipairs(L and L.books or {}) do if b.filepath == file then me = b break end end
    if not (me and me.series and me.series_num) then return nil, me end
    local best
    for _i, b in ipairs(L.books) do
        if b.skey == me.skey and b.series_num and b.series_num > me.series_num
                and (not best or b.series_num < best.series_num) then best = b end
    end
    return best, me
end

--- KOReader's book page (its BookStatusWidget), redone: the book, how far
--- you are, its status (Reading / On hold / Finished), your stars (to the
--- book and, when you're signed in, Hardcover), your review -- and, once
--- it's finished, what's next: the next in its series when it's here, else
--- looking for it (the store), or more by its author. In a book (reader:
--- its ReaderUI) it ends with Keep reading / Close book; at home, Done.
function M.page(file, reader, opts)
    opts = opts or {}
    if M._end_open then return M._end_open end
    local Page = require("bos_page")
    local Look = require("bos_look")
    local S = Look.S
    local T = require("ffi/util").template
    local Repo = repo()
    local rec = Repo.buildBook(file) or { filepath = file }
    local title = rec.title or file:match("([^/]+)%.%w+$") or ""
    local author = rec.authors and rec.authors[1] or rec.author
    local nxt, me = nextAfter(file)
    local HC
    pcall(function() HC = require("bos_hardcover") if not HC.signedIn() then HC = nil end end)
    local function summary()
        local ui = readerUI(file)
        local ok, sm = pcall(function()
            local ds = ui and ui.doc_settings or require("docsettings"):open(file)
            return ds:readSetting("summary") or {}, ds
        end)
        return ok and sm or {}
    end
    -- how far: KOReader's own figures (its reading statistics, in a book)
    local function progress()
        local parts = {}
        local ui = readerUI(file)
        local pct, total
        pcall(function()
            local ds = ui and ui.doc_settings or require("docsettings"):open(file)
            pct = ds:readSetting("percent_finished")
            total = ui and ui.document:getPageCount() or ds:readSetting("doc_pages")
        end)
        if pct then parts[#parts + 1] = T(_("%1%"), math.floor(pct * 100 + 0.5)) end
        local st = {}
        pcall(function() st = ui and ui.statistics and ui.statistics:getStatsBookStatus() or {} end)
        if st.pages and total then parts[#parts + 1] = T(_("%1 of %2 pages read"), st.pages, total)
        elseif total then parts[#parts + 1] = T(_("%1 pages"), total) end
        if st.time and st.time > 0 then
            local m = math.floor(st.time / 60 + 0.5)
            parts[#parts + 1] = m >= 60 and T(_("%1 h %2"), math.floor(m / 60), string.format("%02d", m % 60)) or T(_("%1 min"), m)
        end
        if st.days and st.days > 0 then parts[#parts + 1] = T(st.days == 1 and _("%1 day") or _("%1 days"), st.days) end
        return table.concat(parts, " · ")
    end
    local page
    local function set(field, value)
        M.setSummary(file, field, value)
        if field == "rating" and HC then pcall(HC.rating, file, value, title, author) end
        page:refresh("ui")
    end
    local function review()
        local InputDialog = require("ui/widget/inputdialog")
        local dlg
        dlg = InputDialog:new{
            title = _("Review"), input = summary().note or "", scroll = true, allow_newline = true,
            text_height = S(150),
            buttons = { {
                { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
                { text = _("Save review"), is_enter_default = true, callback = function()
                    local note = dlg:getInputText()
                    UIManager:close(dlg)
                    set("note", note ~= "" and note or nil)
                end },
            } },
        }
        UIManager:show(dlg)
        dlg:onShowKeyboard()
    end
    local function go(fn)
        return function()
            page:onClose()
            UIManager:nextTick(function() pcall(fn) end)
        end
    end
    local function draw(self, bb, y, w)
        local x = self.pad
        local sm = summary()
        local status = sm.status or "reading"
        y = y + Page.wrap(bb, title, Look.serif(20, true), x, y, w, 2, S(30)) + S(4)
        if author then Look.label(bb, author, x, y, w, S(20), 11, { keep_case = true, color = Look.GRAY }) y = y + S(26) end
        local pr = progress()
        if pr ~= "" then Look.label(bb, pr, x, y, w, S(20), 10, { keep_case = true }) y = y + S(26) end
        y = y + S(10)
        -- the status: three keys, the book's filled
        local opts3 = { { "reading", _("Reading") }, { "abandoned", _("On hold") }, { "complete", _("Finished") } }
        local gap, kh = S(10), S(44)
        local kw = math.floor((w - 2 * gap - Look.SHADOW_SMALL) / 3)
        for i, o in ipairs(opts3) do
            local kx = x + (i - 1) * (kw + gap)
            Look.button(bb, kx, y, kw, kh, o[2], { size = 11, on = status == o[1] })
            self:hit(Geom:new{ x = kx, y = y, w = kw, h = kh }, function() if status ~= o[1] then set("status", o[1]) end end)
        end
        y = y + kh + S(18)
        -- your stars
        Look.label(bb, _("Your rating"), x, y, w, S(18), 9, {})
        y = y + S(24)
        local rects = Page.stars(bb, x, y, S(40), tonumber(sm.rating))
        for i, r in ipairs(rects) do self:hit(r, function() set("rating", (tonumber(sm.rating) == i and i == 1) and nil or i) end) end
        y = y + S(52)
        -- your review: tap to write it
        local tight = self.card.tight
        local rh = tight and S(56) or S(78)
        Look.box(bb, x, y, w - Look.SHADOW_SMALL, rh, {})
        local note = sm.note and sm.note ~= "" and sm.note
        Page.wrap(bb, note or _("A few words about the book…"), Look.serif(14, false, true), x + S(14), y + S(10), w - S(32), 2, S(24),
            not note and Look.GRAY or nil)
        self:hit(Geom:new{ x = x, y = y, w = w, h = rh }, review)
        y = y + rh + S(10)
        if status == "complete" then
            Look.label(bb, HC and _("On your Finished shelf, here and on Hardcover") or _("On your Finished shelf"),
                x, y, w, S(18), 9, { keep_case = true, color = Look.GRAY })
            y = y + S(30)
            bb:paintRect(x, y, w, Look.LINE, Look.INK)
            y = y + S(16)
            -- what's next: tap it (its cover, its title) to read it, or find it
            Look.label(bb, _("Next"), x, y, w, S(18), 9, {})
            y = y + S(28)
            local cw, ch = S(70), S(105)
            if tight then cw, ch = S(50), S(75) end
            local tx, tw = x + cw + S(18), w - cw - S(18)
            local open
            if nxt then
                require("bos_cover").paint(bb, nxt.filepath, x, y, cw, ch)
                Page.wrap(bb, nxt.title or "", Look.serif(14, true), tx, y, tw, 2, S(22))
                Look.label(bb, T(_("%1, book %2 · on this device"), nxt.series or "", nxt.series_num), tx, y + S(48), tw, S(18), 9,
                    { keep_case = true, color = Look.GRAY })
                Look.label(bb, _("Read it") .. " \u{203A}", tx, y + S(70), tw, S(22), 11, {})
                open = go(function() require("bos_shelf").open(nxt.filepath) end)
            elseif me and me.series then
                Look.box(bb, x, y, cw, ch, { dashed = true })
                Page.wrap(bb, T(_("%1, book %2"), me.series, (me.series_num or 0) + 1), Look.serif(14, true), tx, y, tw, 2, S(22))
                Look.label(bb, _("Not on this device"), tx, y + S(48), tw, S(18), 9, { keep_case = true, color = Look.GRAY })
                Look.label(bb, _("Find it") .. " \u{203A}", tx, y + S(70), tw, S(22), 11, {})
                open = go(function() require("bos_store").open{ query = me.series } end)
            elseif author then
                Look.box(bb, x, y, cw, ch, { dashed = true })
                Page.wrap(bb, T(_("More by %1"), author), Look.serif(14, true), tx, y, tw, 2, S(22))
                Look.label(bb, _("In the store") .. " \u{203A}", tx, y + S(70), tw, S(22), 11, {})
                open = go(function() require("bos_store").open{ query = (author:gsub("%s*[,;&].*$", ""):gsub("%s+and%s.*$", "")) } end)
            else
                Look.box(bb, x, y, cw, ch, { dashed = true })
                Page.wrap(bb, _("Something new"), Look.serif(14, true), tx, y, tw, 2, S(22))
                Look.label(bb, _("In the store") .. " \u{203A}", tx, y + S(70), tw, S(22), 11, {})
                open = go(function() require("bos_store").open() end)
            end
            if open then self:hit(Geom:new{ x = x, y = y, w = w, h = ch }, open) end
            y = y + ch + S(16)
        end
        -- (in the book: keep reading, or close it; at home: done)
        local last = reader and {
            { _("Keep reading"), function() page:onClose() end },
            { _("Close book"), go(function() reader:onClose() end), true },
        } or { { _("Done"), function() page:onClose() end } }
        y = y + S(6)
        local k3 = math.floor((w - Look.SHADOW_SMALL - gap * (#last - 1)) / #last)
        for i, k in ipairs(last) do
            local kx = x + (i - 1) * (k3 + gap)
            Look.button(bb, kx, y, k3, S(48), k[1], { on = k[3] })
            self:hit(Geom:new{ x = kx, y = y, w = k3, h = S(48) }, k[2])
        end
        return y + S(48)
    end
    -- (its height at the start: with "Next" once it's finished)
    local done0 = opts.ending or summary().status == "complete"
    page = Page:new{ caption = opts.ending and _("Finished") or _("Book"), draw = draw,
        card = { h = done0 and S(640) or S(500), radius = S(26) },
        on_close = function()
            M._end_open = nil
            if reader and reader.doc_settings then pcall(function() reader.doc_settings:flush() end) end
            if opts.on_close then pcall(opts.on_close) end
        end }
    M._end_open = page
    page:show()
    return page
end

--- The card at a book's end, once it's closed (home).
function M.finished(file, reader) return M.page(file, reader, { ending = true }) end

--- KOReader's book page (Book status: its menu, gestures) is this page;
--- past a book's last page too, in place of KOReader's end-of-book page or
--- pop-up. (Settings → ShelfTechUI's book page off: KOReader's.)
function M.installEnd(ui)
    local st = ui and ui.status
    if not st or st._stui_end then return end
    local own = st.onEndOfBook
    st._stui_end = own
    local ownStatus = st.onShowBookStatus
    st.onShowBookStatus = function(self, close_callback)
        local file = self.ui.document and self.ui.document.file
        if require("bos_settings_store").get("end_card") == false or not file then return ownStatus(self, close_callback) end
        M.page(file, self.ui, { on_close = close_callback })
        return true
    end
    st.onEndOfBook = function(self, ...)
        local file = self.ui.document and self.ui.document.file
        local qs = require("ui/quickstart").quickstart_filename
        if require("bos_settings_store").get("end_card") == false or not file
                or (qs and file == qs) then
            return own(self, ...)
        end
        -- (swiping on past the end: the card's already up)
        if M._end_open then return true end
        if G_reader_settings:isTrue("end_document_auto_mark") then self:markBook(true) end
        -- (it's been shown: not again when the book closes)
        self.ui.doc_settings:saveSetting("stui_end_card", true)
        M.page(file, self.ui, { ending = true })
        return true
    end
end

return M
