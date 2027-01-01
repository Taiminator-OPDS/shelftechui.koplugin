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
local T = require("ffi/util").template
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

--- Every book's window: a card in the middle of the screen, like every
--- other window here, nearly all of it the book: the cover and what it is
--- (title, author, facts, your stars) at the top, its description starting
--- beside the cover under the title and running on below, a page at a time.
--- Everything to do is small and at the edges. spec:
---   book     { title, author, cover_path | filepath }
---   line     what it is, under the author (where it's from, its year…)
---   author_tap  the author, underlined, opens more by them
---   heart    { on, on_tap }: ♥ beside the title (want it / a favourite)
---   matches  { count, on_tap }: "+n" beside the title, the other copies
---   stars    { rating, on_rate(n) }: your stars, tap to rate
---   format   { label, on_tap }: a small "EPUB ▾" in the card's top corner
---   menu     { { text, callback } … }: behind ⋯ in the top corner
---   select   { on_tap }: a small check circle in the top corner, left of ⋯
---   status   { { key, label, on }, …, on_tap(key) }: small keys in the foot
---            row, left of the action (Reading · On hold · Finished)
---   action   { glyph | label, on_tap, dim, note }: the key at the bottom
---            right (download, read); note: a word beside it (its state)
---   tabs     { { id, label, html } … }: About · Reviews · Quotes
---   caption, on_close
--- Returns a handle: :set{ … the same } changes what shows, :close().
local FIELDS = { "book", "line", "author_tap", "heart", "matches", "stars", "format", "menu", "action", "select", "status" }
function M.window(spec)
    local Page = require("bos_page")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local h = { spec = spec, tab = 1, pg = 1 }
    local function tabs() return h.spec.tabs or {} end
    local function box(text, w, ht)
        return TextBoxWidget:new{ text = text, face = Page.serif(14), width = w,
            height = ht, fgcolor = Look.INK, line_height = 0.25 }
    end
    local function glyph(bb, g, x, y, w, ht, px, color)
        local t = TextWidget:new{ text = g, face = UI.symbolFace(UI.ptForPx(px)), fgcolor = color or Look.INK }
        local sz = t:getSize()
        t:paintTo(bb, x + math.floor((w - sz.w) / 2), y + math.floor((ht - sz.h) / 2))
        t:free()
    end
    local tall = math.floor(Screen:getHeight() * 0.86)
    local page
    page = Page:new{
        caption = spec.caption or _("Book"),
        card = { w = Screen:getWidth(), h = tall },
        on_more = function(p, rect)
            local items = {}
            for _i, it in ipairs(h.spec.menu or {}) do items[#items + 1] = it end
            if #items > 0 then UI.openList(items, rect) end
        end,
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            local sp = h.spec
            local b = sp.book or {}
            local hh = Page.HEADER_H + S(8)
            -- the top corner: select (a check circle) and the format, left of ⋯
            local kw0 = S(44)
            local right = r.x + r.w - kw0 - S(10) - kw0 - S(8)
            if sp.select then
                local cd = S(34)
                local cr = Geom:new{ x = right - cd, y = r.y + Look.LINE + math.floor((hh - cd) / 2), w = cd, h = cd }
                Look.box(bb, cr.x, cr.y, cr.w, cr.h, { border = math.max(1, S(1.5)), round = true, radius = 99 })
                Look.label(bb, "\u{2713}", cr.x, cr.y, cr.w, cr.h, 13, { align = "center", keep_case = true, bold = false })
                self:hit(Geom:new{ x = cr.x - S(6), y = cr.y - S(6), w = cr.w + S(12), h = cr.h + S(12) }, function() sp.select.on_tap() end)
                right = cr.x - S(10)
            end
            if sp.format and sp.format.label then
                local fw = Look.textWidth(sp.format.label .. " \u{25BE}", 11) + S(18)
                local fr = Geom:new{ x = right - fw, y = r.y + Look.LINE + math.floor((hh - S(34)) / 2), w = fw, h = S(34) }
                Look.box(bb, fr.x, fr.y, fr.w, fr.h, { border = math.max(1, S(1.5)), round = true })
                Look.label(bb, sp.format.label .. " \u{25BE}", fr.x, fr.y, fr.w, fr.h, 11, { align = "center", keep_case = true })
                if sp.format.on_tap then self:hit(fr, function() sp.format.on_tap(fr) end) end
            end
            -- the cover
            local cw = math.min(S(120), math.floor(w * 0.3))
            local ch = math.floor(cw * 1.5)
            if b.filepath then
                pcall(function() require("bos_cover").paint(bb, b.filepath, x, y, cw, ch, { shadow = Look.SHADOW_SMALL, title = b.title }) end)
            else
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
            end
            -- beside it: the title (+n, ♥), the author (a link), the facts, stars
            local tx, tw = x + cw + S(18), w - cw - S(18)
            local side = 0
            if sp.heart then side = side + S(40) end
            local mtext = sp.matches and (sp.matches.count or 0) > 0 and ("+" .. sp.matches.count)
            if mtext then side = side + Look.textWidth(mtext, 11) + S(18) end
            local ty = y
            local th = Page.wrap(bb, b.title or "", Page.serif(18, true), tx, ty, tw - side, 3, S(26))
            local sx = tx + tw
            if sp.heart then
                sx = sx - S(36)
                local hr = Geom:new{ x = sx, y = ty - S(2), w = S(36), h = S(34) }
                glyph(bb, sp.heart.on and "\u{F004}" or "\u{F08A}", hr.x, hr.y, hr.w, hr.h, S(22))
                self:hit(Geom:new{ x = hr.x - S(4), y = hr.y - S(4), w = hr.w + S(8), h = hr.h + S(8) }, function(p)
                    if sp.heart.on_tap then sp.heart.on_tap() end
                end)
            end
            if mtext then
                local mw = Look.textWidth(mtext, 11) + S(14)
                sx = sx - mw - S(4)
                local mr = Geom:new{ x = sx, y = ty + S(2), w = mw, h = S(26) }
                Look.box(bb, mr.x, mr.y, mr.w, mr.h, { border = math.max(1, S(1.5)), round = true })
                Look.label(bb, mtext, mr.x, mr.y, mr.w, mr.h, 11, { align = "center", keep_case = true })
                if sp.matches.on_tap then self:hit(Geom:new{ x = mr.x - S(4), y = mr.y - S(6), w = mr.w + S(8), h = mr.h + S(12) }, function() sp.matches.on_tap() end) end
            end
            ty = ty + th + S(2)
            if b.author and b.author ~= "" then
                local t = TextWidget:new{ text = b.author, face = Page.serif(14), fgcolor = Look.INK,
                    max_width = tw, truncate_with_ellipsis = true }
                local sz = t:getSize()
                t:paintTo(bb, tx, ty)
                t:free()
                if sp.author_tap then
                    -- (a link: underlined)
                    bb:paintRect(tx, ty + sz.h - S(2), sz.w, math.max(1, S(1.5)), Look.INK)
                    self:hit(Geom:new{ x = tx - S(4), y = ty - S(6), w = sz.w + S(8), h = sz.h + S(10) }, function() sp.author_tap() end)
                end
                ty = ty + sz.h + S(6)
            end
            if sp.line and sp.line ~= "" then
                ty = ty + Page.wrap(bb, sp.line, Look.mono(10), tx, ty, tw, 2, S(17), Look.GRAY) + S(4)
            end
            if sp.stars then
                local rects = Page.stars(bb, tx, ty + S(2), S(24), sp.stars.rating)
                for i, rr in ipairs(rects or {}) do
                    self:hit(rr, function(p)
                        local n = (sp.stars.rating == i) and nil or i
                        sp.stars.rating = n
                        if sp.stars.on_rate then pcall(sp.stars.on_rate, n) end
                        p:refresh("ui")
                    end)
                end
                ty = ty + S(32)
            end
            ty = ty + S(8)
            -- the foot: About · Reviews · Quotes, the page, the action key
            local key = S(52)
            local foot_y = r.y + r.h - S(14) - key - Look.SHADOW_SMALL
            -- the words: beside the cover first, then across
            local list = tabs()
            h.tab = math.max(1, math.min(h.tab, #list))
            local cur = list[h.tab]
            local text = cur and plain(cur.html) or ""
            local below = math.max(y + ch + Look.SHADOW_SMALL, ty) + S(10)
            local rest = text
            local col_h = (y + ch) - ty
            if h.pg == 1 and col_h >= S(40) and text ~= "" then
                local tb = box(text, tw, col_h)
                local vsl = tb.vertical_string_list or {}
                local per = tb.lines_per_page or 0
                tb:paintTo(bb, tx, ty)
                if #vsl > per and vsl[per + 1] then
                    rest = table.concat(require("util").splitToChars(text), "", vsl[per + 1].offset)
                else
                    rest = ""
                end
                tb:free()
            end
            local bh = foot_y - S(12) - below
            local pages = 1
            if bh >= S(40) then
                if h.pg == 1 then h.rest_text = rest end
                local src = h.rest_text or rest
                local tb = box(src, w, bh)
                local per = math.max(1, tb.lines_per_page or 1)
                local n = #(tb.vertical_string_list or {})
                pages = math.max(1, math.ceil(n / per))
                h.pg = math.min(h.pg, pages)
                for _i = 2, h.pg do tb:scrollDown() end
                if src ~= "" then tb:paintTo(bb, x, below) end
                tb:free()
                -- (all of it on one page: the card is only as tall as it
                -- needs, worked out off screen before it shows)
                if pages == 1 and h.measuring then
                    local nat = 0
                    if src ~= "" then
                        local t2 = box(src, w)
                        nat = t2:getSize().h
                        t2:free()
                    end
                    local need = math.max(below + nat + S(12) + (r.y + r.h - foot_y) - r.y, S(360))
                    if need < r.h - S(20) then h.fit = need end
                end
            end
            h.pages = pages
            local ty2 = foot_y + math.floor((key - S(34)) / 2)
            bb:paintRect(x, foot_y - S(8), w, math.max(1, S(1)), Look.LIGHT)
            local lx = x
            if #list > 1 then
                for i, t in ipairs(list) do
                    local lw = Look.label(bb, t.label, lx, ty2, S(160), S(34), 12,
                        { bold = i == h.tab, color = i == h.tab and Look.INK or Look.GRAY }) or S(60)
                    if i == h.tab then bb:paintRect(lx, ty2 + S(31), lw, S(3), Look.INK) end
                    self:hit(Geom:new{ x = lx - S(6), y = foot_y, w = lw + S(12), h = key }, function(p)
                        if h.tab ~= i then h.tab, h.pg = i, 1 p:refresh("ui") end
                    end)
                    lx = lx + lw + S(20)
                end
            end
            -- the action, bottom right; its state beside it
            local ax = x + w - key - Look.SHADOW_SMALL
            local act = sp.action
            if act then
                local aw = key
                if act.label and not act.glyph then aw = Look.textWidth(act.label, 12) + S(30) ax = x + w - aw - Look.SHADOW_SMALL end
                Look.button(bb, ax, foot_y, aw, key, act.label, {
                    size = 12, keep_case = true, on = not act.dim, enabled = not act.dim or act.on_tap ~= nil,
                    paint = act.glyph and function(bb2, bx, by, bw2, bh2, ink)
                        glyph(bb2, act.glyph, bx, by, bw2, bh2, S(26), ink)
                    end or nil })
                if act.on_tap then self:hit(Geom:new{ x = ax, y = foot_y, w = aw + Look.SHADOW_SMALL, h = key }, function() act.on_tap() end) end
                if act.note and act.note ~= "" then
                    local nw = math.min(S(220), ax - lx - S(12))
                    if nw > S(40) then
                        Look.label(bb, act.note, ax - S(10) - nw, foot_y, nw, key, 10, { align = "right", color = Look.GRAY, keep_case = true })
                        ax = ax - nw - S(10)
                    end
                end
            end
            -- the status: three small keys left of the action, the book's filled
            if sp.status and #sp.status > 0 then
                local gap, sh = S(8), S(44)
                local n = #sp.status
                local sw = math.min(S(118), math.floor((ax - lx - S(12) - (n - 1) * gap) / n))
                if sw >= S(60) then
                    local sy = foot_y + math.floor((key - sh) / 2)
                    local sx = ax - S(14) - n * sw - (n - 1) * gap
                    for i, st in ipairs(sp.status) do
                        local kx = sx + (i - 1) * (sw + gap)
                        Look.button(bb, kx, sy, sw, sh, st.label, { size = 10, on = st.on })
                        self:hit(Geom:new{ x = kx, y = sy, w = sw + Look.SHADOW_SMALL, h = sh }, function()
                            if sp.status.on_tap then sp.status.on_tap(st.key) end
                        end)
                    end
                    ax = sx
                end
            end
            -- the page, between
            if pages > 1 then
                local kw = S(40)
                local px = ax - S(12) - (2 * kw + S(56))
                if px > lx then
                    local rp = Geom:new{ x = px, y = foot_y, w = kw, h = key }
                    local rn = Geom:new{ x = px + kw + S(56), y = foot_y, w = kw, h = key }
                    Look.label(bb, "\u{2039}", rp.x, foot_y, kw, key, 16, { align = "center", color = h.pg > 1 and Look.INK or Look.LIGHT })
                    Look.label(bb, h.pg .. "/" .. pages, px + kw, foot_y, S(56), key, 11, { align = "center", color = Look.GRAY })
                    Look.label(bb, "\u{203A}", rn.x, foot_y, kw, key, 16, { align = "center", color = h.pg < pages and Look.INK or Look.LIGHT })
                    self:hit(rp, function(p) if h.pg > 1 then h.pg = h.pg - 1 p:refresh("ui") end end)
                    self:hit(rn, function(p) if h.pg < pages then h.pg = h.pg + 1 p:refresh("ui") end end)
                end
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
        for _i, k in ipairs(FIELDS) do if t[k] ~= nil then self.spec[k] = t[k] end end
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
        self:measure()
        -- (it may be smaller now: what was around it is drawn again)
        UIManager:setDirty("all", "ui")
    end
    --- As tall as what it holds: drawn once off screen at full height; a
    --- description that fits on one page sets the card's height (h.fit).
    function h:measure()
        page.card.fit, page.card.h = nil, tall
        page:init()
        local Blitbuffer = require("ffi/blitbuffer")
        local scratch = Blitbuffer.new(Screen:getWidth(), Screen:getHeight(), Blitbuffer.TYPE_BB8)
        self.fit, self.measuring = nil, true
        local pg = self.pg
        self.pg = 1
        pcall(page.paintCard, page, scratch)
        self.measuring = nil
        self.pg = pg
        scratch:free()
        page.hits = {}
        if self.fit then page.card.h = self.fit page:init() end
    end
    function h:close() if not self.closed then page:onClose() end end
    h.page = page
    h:measure()
    page:show()
    return h
end

-- ---------------------------------------------------------------- a book of yours

--- A book on the device, in the same card (home's hold, its book info):
--- read or go on reading, your stars, ♥; under ⋯ its status, its details,
--- its cover, its highlights and tags, Hardcover: each its own card.
function M.homeCard(bw, book)
    local fp = book.filepath
    local Repo = repo()
    local pct, status, rating
    pcall(function() pct, status, rating = Repo.readProgress(fp) end)
    local changed = false
    local h
    local function desc()
        local html
        pcall(function()
            local a = bw:_descriptionArgs(book) or {}
            html = a.html_body or (a.tabs and a.tabs[a.active_tab or 1] and a.tabs[a.active_tab or 1].html)
        end)
        return html or book.description or _("No description.")
    end
    local function facts()
        local bits = {}
        if status == "complete" then bits[#bits + 1] = _("Finished")
        elseif status == "abandoned" then bits[#bits + 1] = _("On hold")
        elseif pct and pct > 0 then bits[#bits + 1] = T(_("%1% read"), math.floor(pct * 100 + 0.5)) end
        if book.series and book.series ~= "" then
            bits[#bits + 1] = book.series .. (book.series_index and (" #" .. tostring(book.series_index)) or "")
        end
        local ext = fp:match("%.([^.]+)$")
        if ext then bits[#bits + 1] = ext:upper() end
        return table.concat(bits, "  \u{00B7}  ")
    end
    local function action()
        local label = (status == "complete" and _("Read again"))
            or ((pct or 0) > 0 and T(_("Continue · %1%"), math.floor(pct * 100 + 0.5))) or _("Read")
        return { label = label, on_tap = function()
            if h then h:close() end
            UIManager:nextTick(function() require("bos_shelf").open(fp) end)
        end }
    end
    local function heart()
        return { on = bw:_isFavorite(fp), on_tap = function()
            bw:_setFavorite(fp, not bw:_isFavorite(fp))
            changed = true
            h:set{ heart = heart() }
        end }
    end
    local menu
    local function statusKeys()
        local keys = { on_tap = function(st)
            if st == status then return end
            M.setSummary(fp, "status", st)
            status, changed = st, true
            h:set{ line = facts(), action = action(), status = statusKeys() }
        end }
        for _i, o in ipairs{ { "reading", _("Reading") }, { "abandoned", _("On hold") }, { "complete", _("Finished") } } do
            keys[#keys + 1] = { key = o[1], label = o[2], on = status == o[1] }
        end
        return keys
    end
    menu = function()
        local list = {
            { text = _("Edit details"), callback = function()
                if h then h:close() end
                UIManager:nextTick(function()
                    M.editCard(bw, book)
                end)
            end },
            { text = _("Change cover"), callback = function()
                if h then h:close() end
                UIManager:nextTick(function() M.coverCard(bw, book) end)
            end },
            { text = _("Highlights and tags"), callback = function()
                if h then h:close() end
                UIManager:nextTick(function() M.notesCard(bw, book) end)
            end },
        }
        local okH, HC = pcall(require, "bos_hardcover")
        if okH and HC.signedIn() then
            list[#list + 1] = { text = _("On Hardcover"), callback = function()
                if h then h:close() end
                UIManager:nextTick(function() pcall(function() require("bos_hardcover_ui").openForFile(fp) end) end)
            end }
            list[#list + 1] = { text = _("Details from Hardcover"), callback = function()
                if h then h:close() end
                UIManager:nextTick(function() pcall(function() require("bos_hardcover_meta").run(fp) end) end)
            end }
        end
        -- Delete, last: the book window's own (it asks first, and takes the
        -- book's notes and history with it)
        local del
        pcall(function()
            for _i, a in ipairs(bw:_buildBookEditTab(book, nil, 0, 0, "specs") or {}) do
                if a.id == "delete" then del = a end
            end
        end)
        if del then
            list[#list + 1] = { text = _("Delete\u{2026}"), separator_before = true, callback = function()
                if h then h:close() end
                UIManager:nextTick(del.callback)
            end }
        end
        return list
    end
    local author = book.author or book.authors
    if type(author) == "table" then author = table.concat(author, ", ") end
    local first = author and (author:gsub("%s*[,;&\n].*$", ""):gsub("%s+and%s.*$", ""))
    h = M.window{
        caption = _("Book"),
        book = { title = book.title, author = author, filepath = fp },
        line = facts(),
        author_tap = first and first ~= "" and function()
            if h then h:close() end
            UIManager:nextTick(function()
                pcall(function() require("bos_store").open{ query = first } end)
            end)
        end or nil,
        heart = heart(),
        stars = { rating = rating, on_rate = function(n)
            pcall(function() bw:_setBookRating(book, n, { skip_rebuild = true }) end)
            rating, changed = n, true
        end },
        tabs = { { id = "description", label = _("About"), html = desc() } },
        menu = menu(),
        status = statusKeys(),
        select = { on_tap = function()
            if h then h:close() end
            UIManager:nextTick(function()
                if not bw._selection:isActive() then bw._selection:enterMode() end
                bw._selection:add(fp)
                bw:_rebuild() UIManager:setDirty(bw, "ui")
            end)
        end },
        action = action(),
        on_close = function()
            if changed then UIManager:nextTick(function() pcall(function() bw:_rebuild() end) end) end
        end,
    }
    return h
end

--- The cards' foot: words for the tabs at the left (o.tab), the page at the
--- right (o.pg of pages), swipes aside.
local function footTabs(page, bb, x, w, foot_y, key, labels, o, pages)
    local lx = x
    if #labels > 0 then
        local cells = {}
        for i, label in ipairs(labels) do cells[i] = { key = i, text = label } end
        local tw = math.min(w - S(200), #labels * S(180))
        local rects = require("bos_page").tabs(bb, x, foot_y + math.floor((key - S(38)) / 2), tw, S(38), cells, o.tab, 12)
        for i, rr in pairs(rects) do
            page:hit(Geom:new{ x = rr.x, y = foot_y, w = rr.w, h = key }, function(p)
                if o.tab ~= i then o.tab, o.pg = i, 1 p:refresh("ui") end
            end)
            lx = math.max(lx, rr.x + rr.w)
        end
    end
    if pages > 1 then
        local kw = S(40)
        local px = x + w - (2 * kw + S(56))
        local rp = Geom:new{ x = px, y = foot_y, w = kw, h = key }
        local rn = Geom:new{ x = px + kw + S(56), y = foot_y, w = kw, h = key }
        Look.label(bb, "\u{2039}", rp.x, foot_y, kw, key, 16, { align = "center", color = o.pg > 1 and Look.INK or Look.LIGHT })
        Look.label(bb, o.pg .. "/" .. pages, px + kw, foot_y, S(56), key, 11, { align = "center", color = Look.GRAY })
        Look.label(bb, "\u{203A}", rn.x, foot_y, kw, key, 16, { align = "center", color = o.pg < pages and Look.INK or Look.LIGHT })
        page:hit(rp, function(p) if o.pg > 1 then o.pg = o.pg - 1 p:refresh("ui") end end)
        page:hit(rn, function(p) if o.pg < pages then o.pg = o.pg + 1 p:refresh("ui") end end)
    end
    o.pages = pages
    return lx
end

local function pageSwipe(o)
    return function(self, dir)
        if (dir == "north" or dir == "west") and o.pg < (o.pages or 1) then o.pg = o.pg + 1 self:refresh("ui")
        elseif (dir == "south" or dir == "east") and o.pg > 1 then o.pg = o.pg - 1 self:refresh("ui")
        elseif dir == "south" or dir == "east" then self:onClose() end
    end
end

-- The book small at the top of a card: cover, title, author; returns y below.
local function bookTop(bb, book, x, y, w)
    local Page = require("bos_page")
    local cw = S(64)
    local ch = math.floor(cw * 1.5)
    pcall(function() require("bos_cover").paint(bb, book.filepath, x, y, cw, ch, { shadow = Look.SHADOW_SMALL, title = book.title }) end)
    local tx, tw = x + cw + S(16), w - cw - S(16)
    local ty = y + S(4)
    ty = ty + Page.wrap(bb, book.title or "", Page.serif(17, true), tx, ty, tw, 2, S(24)) + S(2)
    if book.author and book.author ~= "" then
        Page.wrap(bb, book.author, Page.serif(13), tx, ty, tw, 1, S(20))
    end
    return y + ch + Look.SHADOW_SMALL + S(14)
end

--- The book's details to edit, the same card: the cover and title at the
--- top; along the foot Details · Actions; Details is each field as a row
--- (tap to change it, Reset when it's yours), Actions are Bookshelf's (show
--- info, move, delete…, plugins' too).
local EDIT_FIELDS = {
    { key = "title",        label = _("Title") },
    { key = "authors",      label = _("Authors"),     multi = true, hint = _("One per line") },
    { key = "series",       label = _("Series") },
    { key = "series_index", label = _("Number in series"), number = true },
    { key = "language",     label = _("Language") },
    { key = "keywords",     label = _("Keywords"),    multi = true, hint = _("One per line, or separated by commas") },
    { key = "description",  label = _("Description"), multi = true },
}
function M.editCard(bw, book)
    local Page = require("bos_page")
    local TextWidget = require("ui/widget/textwidget")
    local Repo = repo()
    local fp = book.filepath
    local o = { tab = 1, pg = 1 }
    local page
    local function follow()
        local now = Repo.bookProps(fp)
        local fn = (fp or ""):match("([^/]+)$")
        book.title = (now.title and now.title ~= "") and now.title or fn
        book.author = now.authors and (now.authors:gsub("\n", ", ")) or nil
        book.series_name = now.series
        book.series_index = tonumber(now.series_index)
    end
    local function save(f, value)
        local v = value
        if type(v) == "string" then
            v = v:gsub("^%s+", ""):gsub("%s+$", "")
            if f.key == "keywords" then v = v:gsub("%s*,%s*", "\n") end
            if v == "" then v = false end
        end
        if f.number and v then v = tonumber(v) or false end
        Repo.setCustomProps(fp, { [f.key] = v }, "metadata-edit")
        follow()
        pcall(function() bw:_allowCoverFetch(fp) end)
        if bw._hero_current_memo and bw._hero_current_memo.fp == fp then bw._hero_current_memo = nil end
        o.changed = true
        if page and not page.closed then page:refresh("ui") end
    end
    local function edit(f, cur)
        local InputDialog = require("ui/widget/inputdialog")
        local dlg
        dlg = InputDialog:new{
            title = f.label, description = f.hint, input = cur or "",
            allow_newline = f.multi or false, input_type = f.number and "number" or nil,
            buttons = { {
                { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
                { text = _("Save"), is_enter_default = not f.multi, callback = function()
                    local v = dlg:getInputText()
                    UIManager:close(dlg)
                    save(f, v)
                end },
            } },
        }
        UIManager:show(dlg)
        dlg:onShowKeyboard()
    end
    local function actions()
        local list = {}
        pcall(function() list = bw:_buildBookEditTab(book, page, 0, 0, "specs") or {} end)
        local out = {}
        for _i, a in ipairs(list) do if a.id ~= "metadata" then out[#out + 1] = a end end
        return out
    end
    page = Page:new{
        caption = _("Edit"),
        card = { w = Screen:getWidth(), h = math.floor(Screen:getHeight() * 0.86) },
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            y = bookTop(bb, book, x, y, w)
            local key = S(52)
            local foot_y = r.y + r.h - S(14) - key
            local rows = {}
            if o.tab == 1 then
                local shown, _orig, custom = Repo.bookProps(fp)
                for _i, f in ipairs(EDIT_FIELDS) do
                    local v = shown[f.key]
                    if v ~= nil then v = tostring(v) end
                    if f.key == "description" and v then v = require("util").htmlToPlainTextIfHtml(v) end
                    rows[#rows + 1] = { label = f.label, value = (v and v ~= "") and (v:gsub("\n", ", ")) or nil,
                        reset = custom[f.key] ~= nil and function() save(f, false) end,
                        tap = function() edit(f, shown[f.key] ~= nil and tostring(shown[f.key]) or "") end }
                end
                rows[#rows + 1] = { label = _("Cover"), value = _("Choose another cover"), chevron = true,
                    tap = function(p) p:onClose() UIManager:nextTick(function() M.coverCard(bw, book) end) end }
            else
                for _i, a in ipairs(actions()) do
                    rows[#rows + 1] = { text = a.text, icon = a.icon, enabled = a.enabled ~= false,
                        danger = a.id == "delete", tap = function() if a.callback then a.callback() end end }
                end
            end
            -- the rows, a page at a time
            local rh = o.tab == 1 and S(58) or S(54)
            local per = math.max(1, math.floor((foot_y - S(12) - y) / rh))
            local pages = math.max(1, math.ceil(#rows / per))
            o.pg = math.max(1, math.min(o.pg, pages))
            local ry = y
            for i = (o.pg - 1) * per + 1, math.min(#rows, o.pg * per) do
                local row = rows[i]
                bb:paintRect(x, ry, w, math.max(1, S(1)), Look.LIGHT)
                local rx, rw = x + S(4), w - S(8)
                local right = rx + rw
                if row.reset then
                    local bw2 = Look.textWidth(_("Reset"), 11) + S(22)
                    local rr = Geom:new{ x = right - bw2, y = ry + math.floor((rh - S(34)) / 2), w = bw2, h = S(34) }
                    Look.box(bb, rr.x, rr.y, rr.w, rr.h, { border = math.max(1, S(1.5)), round = true })
                    Look.label(bb, _("Reset"), rr.x, rr.y, rr.w, rr.h, 11, { align = "center", keep_case = true })
                    self:hit(rr, function() row.reset() end)
                    right = rr.x - S(10)
                end
                if row.chevron then
                    Look.label(bb, "\u{203A}", right - S(24), ry, S(24), rh, 16, { align = "center" })
                    right = right - S(30)
                end
                if row.label then
                    Look.label(bb, row.label, rx, ry + S(8), right - rx, S(20), 10, { color = Look.GRAY })
                    local t = TextWidget:new{ text = row.value or _("(none)"), face = Page.serif(14),
                        fgcolor = row.value and Look.INK or Look.GRAY, max_width = right - rx, truncate_with_ellipsis = true }
                    t:paintTo(bb, rx, ry + S(30))
                    t:free()
                else
                    local ink = row.enabled and (row.danger and Look.INK or Look.INK) or Look.LIGHT
                    if row.icon then
                        local g = TextWidget:new{ text = row.icon, face = UI.symbolFace(UI.ptForPx(S(22))), fgcolor = ink }
                        local gs = g:getSize()
                        g:paintTo(bb, rx + math.floor((S(32) - gs.w) / 2), ry + math.floor((rh - gs.h) / 2))
                        g:free()
                    end
                    Look.label(bb, row.text, rx + S(44), ry, right - rx - S(44), rh, 13,
                        { color = ink, keep_case = true, bold = row.danger })
                end
                if row.enabled ~= false then
                    self:hit(Geom:new{ x = x, y = ry, w = (right - x), h = rh }, function(p) row.tap(p) end)
                end
                ry = ry + rh
            end
            bb:paintRect(x, ry, w, math.max(1, S(1)), Look.LIGHT)
            footTabs(self, bb, x, w, foot_y, key, { _("Details"), _("Actions") }, o, pages)
            return r.y + r.h - S(20)
        end,
        on_swipe = pageSwipe(o),
        on_close = function()
            if o.changed then
                pcall(function() Repo.forgetBook(fp) end)
                UIManager:nextTick(function() pcall(function() bw:_rebuild() end) end)
            end
        end,
    }
    page:show()
    return page
end

--- The book's cover to change, the same card: every cover it could have
--- (its own, yours, the one before, Hardcover's; online ones after a
--- search) three across, the one showing marked; a tap uses it. Along the
--- foot: From device, Search online, the page. state carries the lists
--- across the reopen Bookshelf does after a change.
function M.coverCard(bw, book, state)
    local Page = require("bos_page")
    local RenderImage = require("ui/renderimage")
    local CoverApply = require("lib/bookshelf_cover_apply")
    state = state or { page = 1 }
    local o = { tab = 1, pg = state.page or 1 }
    local thumbs = {}
    local page
    local function candidates()
        if not state.local_candidates then state.local_candidates = CoverApply.localCandidates(book) end
        local list, seen = {}, {}
        for _i, c in ipairs(state.local_candidates) do
            list[#list + 1] = c
            if c.filesize then seen[table.concat({ c.width or "?", c.height or "?", c.filesize }, "\1")] = true end
        end
        for _i, c in ipairs(type(state.online_candidates) == "table" and state.online_candidates or {}) do
            local k = c.filesize and table.concat({ c.width or "?", c.height or "?", c.filesize }, "\1")
            if not (k and seen[k]) then list[#list + 1] = c end
        end
        return list
    end
    local function thumb(c, w, h)
        local k = tostring(c.local_path or c.image) .. w .. "x" .. h
        if thumbs[k] == nil then
            thumbs[k] = false
            pcall(function()
                if c.image then
                    thumbs[k] = RenderImage:scaleBlitBuffer(c.image, w, h, false)
                elseif c.local_path then
                    thumbs[k] = RenderImage:renderImageFile(c.local_path, false, w, h)
                end
            end)
        end
        return thumbs[k] or nil
    end
    page = Page:new{
        caption = _("Cover"),
        card = { w = Screen:getWidth(), h = math.floor(Screen:getHeight() * 0.86) },
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            y = bookTop(bb, book, x, y, w)
            local key = S(52)
            local foot_y = r.y + r.h - S(14) - key
            local list = candidates()
            local cols, gap = 3, S(18)
            local cw = math.floor((w - (cols - 1) * gap) / cols)
            local ch = math.floor(cw * 1.5)
            local cell_h = ch + S(52)
            local rows = math.max(1, math.floor((foot_y - S(10) - y + gap) / (cell_h + gap)))
            local per = rows * cols
            local pages = math.max(1, math.ceil(#list / per))
            o.pg = math.max(1, math.min(o.pg, pages))
            state.page = o.pg
            if #list == 0 then
                Page.wrap(bb, _("No covers yet. Search online, or choose one from the device."), Page.serif(14), x, y, w, 3, S(22), Look.GRAY)
            end
            for i = (o.pg - 1) * per + 1, math.min(#list, o.pg * per) do
                local c = list[i]
                local k = i - (o.pg - 1) * per - 1
                local cx = x + (k % cols) * (cw + gap)
                local cy = y + math.floor(k / cols) * (cell_h + gap)
                Look.box(bb, cx, cy, cw, ch, { shadow = Look.SHADOW_SMALL, fill = Look.PAPER,
                    border = c.is_active and math.max(3, S(4)) or Look.LINE })
                local img = thumb(c, cw - 2 * S(6), ch - 2 * S(6))
                if img then
                    bb:blitFrom(img, cx + math.floor((cw - img:getWidth()) / 2), cy + math.floor((ch - img:getHeight()) / 2),
                        0, 0, img:getWidth(), img:getHeight())
                end
                local cap = (c.is_active and "\u{2713} " or "") .. (c.source_label or "")
                Look.label(bb, cap, cx, cy + ch + S(8), cw, S(22), 11, { align = "center", keep_case = true, bold = c.is_active })
                if c.width and c.height then
                    Look.label(bb, c.width .. "\u{00D7}" .. c.height, cx, cy + ch + S(28), cw, S(20), 9,
                        { align = "center", color = Look.GRAY, keep_case = true })
                end
                self:hit(Geom:new{ x = cx, y = cy, w = cw, h = cell_h }, function(p)
                    if c.is_active then return end
                    bw:_applyCoverCandidate(book, c, p, state)
                end)
            end
            -- the foot: the two ways to more covers, the page
            local lx = x
            for _i, k in ipairs{
                { glyph = "\u{F07C}", text = _("From device"), fn = function() bw:_pickBookCoverFromDevice(book, page, state) end },
                { glyph = "\u{F002}", text = _("Search online"), fn = function() bw:_searchOnlineCovers(book, state, page) end },
            } do
                local kw = Look.textWidth(k.text, 11) + S(56)
                Look.button(bb, lx, foot_y + S(4), kw, key - S(8), nil, { paint = function(b2, bx, by, bw2, bh2, ink)
                    local TextWidget = require("ui/widget/textwidget")
                    local g = TextWidget:new{ text = k.glyph, face = UI.symbolFace(UI.ptForPx(S(18))), fgcolor = ink }
                    local gs = g:getSize()
                    g:paintTo(b2, bx + S(14), by + math.floor((bh2 - gs.h) / 2))
                    g:free()
                    Look.label(b2, k.text, bx + S(42), by, bw2 - S(48), bh2, 11, { color = ink, keep_case = true })
                end })
                self:hit(Geom:new{ x = lx, y = foot_y, w = kw, h = key }, k.fn)
                lx = lx + kw + S(14)
            end
            footTabs(self, bb, x, w, foot_y, key, {}, o, pages)
            return r.y + r.h - S(20)
        end,
        on_swipe = pageSwipe(o),
        on_close = function()
            for _k, b in pairs(thumbs) do if b then pcall(b.free, b) end end
            thumbs = {}
        end,
    }
    -- (Bookshelf's online search redraws "the tab" when its covers come)
    function page:rebuildTab() if not self.closed then self:refresh("ui") end end
    page:show()
    return page
end

--- The book's highlights and tags, the same card: along the foot
--- Highlights · Tags. A highlight opens the book there; a tag (its author,
--- series, collections, genres, folder) opens that shelf.
function M.notesCard(bw, book)
    local Page = require("bos_page")
    local Highlights = require("lib/bookshelf_book_highlights")
    local fp = book.filepath
    local hls = Highlights.list(fp)
    local o = { tab = (#hls > 0) and 1 or 2, pg = 1 }
    local specs = {}
    pcall(function()
        local RC = require("readcollection")
        local inc = RC.getCollectionsWithFile and RC:getCollectionsWithFile(fp) or {}
        inc[RC.default_collection_name] = nil
        specs = bw:_buildPillSpecs(book, inc, nil, nil) or {}
    end)
    local SECTIONS = {
        { cat = "author", title = _("Author(s)") }, { cat = "series", title = _("Series") },
        { cat = "collections", title = _("Collections") }, { cat = "genres", title = _("Genres") },
        { cat = "folder", title = _("Folder") },
    }
    local page
    page = Page:new{
        caption = _("Notes"),
        card = { w = Screen:getWidth(), h = math.floor(Screen:getHeight() * 0.86) },
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            y = bookTop(bb, book, x, y, w)
            local key = S(52)
            local foot_y = r.y + r.h - S(14) - key
            local room = foot_y - S(12) - y
            local pages = 1
            if o.tab == 1 then
                -- highlights, as many as fit a page
                local ry, n = y, 0
                local function height(hl, draw_at)
                    local hh = Page.wrap(draw_at and bb or nil, "\u{201C}" .. Highlights.rowText(hl) .. "\u{201D}",
                        Page.serif(14, false, true), x + S(4), draw_at or 0, w - S(8), 4, S(22)) + S(8)
                    local where = Highlights.whereLine(hl, _)
                    if where then
                        if draw_at then Look.label(bb, where, x + S(4), draw_at + hh, w - S(8), S(18), 9, { color = Look.GRAY, keep_case = true }) end
                        hh = hh + S(20)
                    end
                    if hl.note then
                        hh = hh + Page.wrap(draw_at and bb or nil, hl.note, Page.serif(13), x + S(16), (draw_at or 0) + hh, w - S(24), 2, S(20)) + S(4)
                    end
                    return hh + S(14)
                end
                -- (split into pages by height)
                local pg_of, cur, used = {}, 1, 0
                for i, hl in ipairs(hls) do
                    local hh = height(hl)
                    if used > 0 and used + hh > room then cur, used = cur + 1, 0 end
                    pg_of[i] = cur
                    used = used + hh
                end
                pages = math.max(1, cur)
                o.pg = math.max(1, math.min(o.pg, pages))
                if #hls == 0 then
                    Page.wrap(bb, _("No highlights in this book yet."), Page.serif(14), x, y, w, 2, S(22), Look.GRAY)
                end
                for i, hl in ipairs(hls) do
                    if pg_of[i] == o.pg then
                        bb:paintRect(x, ry, w, math.max(1, S(1)), Look.LIGHT)
                        local hh = height(hl, ry + S(10))
                        self:hit(Geom:new{ x = x, y = ry, w = w, h = hh }, function(p)
                            p:onClose()
                            UIManager:nextTick(function() Highlights.openAt(bw, fp, hl) end)
                        end)
                        ry = ry + hh
                        n = n + 1
                    end
                end
                if n > 0 then bb:paintRect(x, ry, w, math.max(1, S(1)), Look.LIGHT) end
            else
                -- tags, by kind
                local by = {}
                for _i, sp in ipairs(specs) do
                    local c = sp.cat or "folder"
                    by[c] = by[c] or {}
                    by[c][#by[c] + 1] = sp
                end
                local ty = y
                for _i, sec in ipairs(SECTIONS) do
                    local list = by[sec.cat]
                    if list and #list > 0 and ty < foot_y - S(60) then
                        ty = ty + Page.heading(bb, sec.title, x, ty, w) + S(6)
                        local items = {}
                        for j, sp in ipairs(list) do items[j] = { text = sp.label } end
                        local rects, ht = Page.chips(bb, items, x, ty, w, 11)
                        for j, rr in ipairs(rects) do
                            local sp = list[j]
                            if sp.on_tap then
                                self:hit(rr, function(p) p:onClose() UIManager:nextTick(sp.on_tap) end)
                            end
                        end
                        ty = ty + ht + S(16)
                    end
                end
                if #specs == 0 then
                    Page.wrap(bb, _("No tags."), Page.serif(14), x, y, w, 1, S(22), Look.GRAY)
                end
            end
            footTabs(self, bb, x, w, foot_y, key, { T(_("Highlights · %1"), #hls), _("Tags") }, o, pages)
            return r.y + r.h - S(20)
        end,
        on_swipe = pageSwipe(o),
    }
    page:show()
    return page
end

--- A list to choose from, the same card (Hardcover's editions, its
--- matches): spec.caption, spec.note (a line under the header), spec.rows
--- { { title, sub, on, tap } … } (on: ticked), spec.keys { { glyph, text,
--- fn } … } along the foot. A tap closes the card first.
function M.listCard(spec)
    local Page = require("bos_page")
    local TextWidget = require("ui/widget/textwidget")
    local o = { tab = 1, pg = 1 }
    -- (a short list: a card only as tall as it)
    local tall = math.floor(Screen:getHeight() * 0.86)
    local need = Page.HEADER_H + S(8) + S(24) + (spec.note and S(54) or 0) + #(spec.rows or {}) * S(70)
        + S(12) + S(52) + S(34)
    local page
    page = Page:new{
        caption = spec.caption,
        card = { w = Screen:getWidth(), h = math.max(S(360), math.min(tall, need)) },
        draw = function(self, bb, y, w)
            local x = self.pad
            local r = self.card_rect
            if spec.note and spec.note ~= "" then
                y = y + Page.wrap(bb, spec.note, Page.serif(14), x, y, w, 2, S(22), Look.GRAY) + S(10)
            end
            local key = S(52)
            local foot_y = r.y + r.h - S(14) - key
            local rh = S(70)
            local per = math.max(1, math.floor((foot_y - S(12) - y) / rh))
            local rows = spec.rows or {}
            local pages = math.max(1, math.ceil(#rows / per))
            o.pg = math.max(1, math.min(o.pg, pages))
            local ry = y
            for i = (o.pg - 1) * per + 1, math.min(#rows, o.pg * per) do
                local row = rows[i]
                bb:paintRect(x, ry, w, math.max(1, S(1)), Look.LIGHT)
                local lw = w - S(8)
                local lx = x + S(4)
                if row.on then
                    Look.label(bb, "\u{2713}", lx, ry, S(28), rh, 14, { keep_case = true })
                    lx, lw = lx + S(30), lw - S(30)
                end
                local t = TextWidget:new{ text = row.title or "?", face = Page.serif(15, true), fgcolor = Look.INK,
                    max_width = lw, truncate_with_ellipsis = true }
                t:paintTo(bb, lx, ry + S(10))
                t:free()
                if row.sub and row.sub ~= "" then
                    Look.label(bb, row.sub, lx, ry + S(38), lw, S(22), 10, { color = Look.GRAY, keep_case = true })
                end
                self:hit(Geom:new{ x = x, y = ry, w = w, h = rh }, function(p)
                    p:onClose()
                    UIManager:nextTick(row.tap)
                end)
                ry = ry + rh
            end
            if #rows > 0 then bb:paintRect(x, ry, w, math.max(1, S(1)), Look.LIGHT) end
            local lx = x
            for _i, k in ipairs(spec.keys or {}) do
                local kw = Look.textWidth(k.text, 11) + S(56)
                Look.button(bb, lx, foot_y + S(4), kw, key - S(8), nil, { paint = function(b2, bx, by, bw2, bh2, ink)
                    local g = TextWidget:new{ text = k.glyph, face = UI.symbolFace(UI.ptForPx(S(18))), fgcolor = ink }
                    local gs = g:getSize()
                    g:paintTo(b2, bx + S(14), by + math.floor((bh2 - gs.h) / 2))
                    g:free()
                    Look.label(b2, k.text, bx + S(42), by, bw2 - S(48), bh2, 11, { color = ink, keep_case = true })
                end })
                self:hit(Geom:new{ x = lx, y = foot_y, w = kw, h = key }, function(p)
                    p:onClose()
                    UIManager:nextTick(k.fn)
                end)
                lx = lx + kw + S(14)
            end
            footTabs(self, bb, x, w, foot_y, key, {}, o, pages)
            return r.y + r.h - S(20)
        end,
        on_swipe = pageSwipe(o),
    }
    page:show()
    return page
end

--- Home's book window is the card; the full one (Edit, the cover, the
--- highlights) opens from the card's ⋯ or when a tab is asked for.
function M.install()
    local BW = require("lib/bookshelf_widget")
    if BW._stui_card then return end
    BW._stui_card = true
    local orig = BW._showBookDetail
    BW._showBookDetail = function(self, book, opts)
        if not (book and book.filepath) or self:_isRemoteRecord(book) then
            return orig(self, book, opts)
        end
        local card = opts and ((opts.active == "edit" and not opts.cover_state and M.editCard)
            or (opts.active == "cover" and M.coverCard)
            or ((opts.active == "highlights" or opts.active == "tags") and M.notesCard))
        if card then
            local okE, errE = pcall(card, self, book, opts.cover_state)
            if okE then return end
            logger.warn("ShelfTechUI: book card:", errE)
            return orig(self, book, opts)
        end
        if opts and (opts.active or opts.cover_state) then
            return orig(self, book, opts)
        end
        local ok, err = pcall(M.homeCard, self, book)
        if not ok then
            logger.warn("ShelfTechUI: book card:", err)
            return orig(self, book, opts)
        end
    end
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

-- A news article's card (its end, or its status): what it is, then Delete
-- and Pin -- no stars, review or what's next -- and, in the article, Home
-- under them (the article kept).
local function newsPage(file, reader, it, opts)
    local Page = require("bos_page")
    local News = require("bos_news")
    local page
    local src
    for _i, s in ipairs(News.sources()) do if s.id == it.src then src = s end end
    -- (home, ShelfTechUI's -- not KOReader's file browser; then, for Delete,
    -- once the article is really closed: a parked book is closed first)
    local function leave(after)
        page:onClose()
        UIManager:nextTick(function()
            if reader then pcall(function() require("bos_shelf").home() end) end
            if after then
                UIManager:scheduleIn(reader and 1 or 0, function()
                    pcall(function() require("lib/bookshelf_reader_park").runInFileManager(after) end)
                end)
            end
        end)
    end
    local function delete()
        -- (asked for here: deleted even when pinned)
        if it.pinned then News.pin(it, false) end
        News.hide(it)
        pcall(function() repo().invalidateBookCache("news") end)
        UIManager:show(require("ui/widget/notification"):new{ text = T(_("Deleted: %1"), it.title or "") })
        UIManager:setDirty("all", "ui")
    end
    local function draw(self, bb, y, w)
        local x = self.pad
        y = y + require("bos_page").wrap(bb, it.title or "", Look.serif(20, true), x, y, w, 3, S(30)) + S(4)
        local meta = {}
        if src then meta[#meta + 1] = src.short or src.name end
        if it.date then meta[#meta + 1] = it.date end
        Look.label(bb, table.concat(meta, " \u{00B7} "), x, y, w, S(20), 11, { keep_case = true, color = Look.GRAY })
        y = y + S(26)
        Look.label(bb, it.pinned and _("Pinned: kept when news is deleted") or _("Kept until news is deleted"),
            x, y, w, S(20), 10, { keep_case = true, color = Look.GRAY })
        y = y + S(40)
        local keys = {
            { _("Delete"), function() leave(delete) end },
            { it.pinned and _("Unpin") or _("Pin"), function()
                News.pin(it, not it.pinned)
                page:refresh("ui")
            end },
        }
        local gap = S(10)
        local kw = math.floor((w - Look.SHADOW_SMALL - gap * (#keys - 1)) / #keys)
        for i, k in ipairs(keys) do
            local kx = x + (i - 1) * (kw + gap)
            Look.button(bb, kx, y, kw, S(48), k[1], { on = k[3] })
            self:hit(Geom:new{ x = kx, y = y, w = kw, h = S(48) }, k[2])
        end
        y = y + S(48)
        if reader then
            y = y + S(14)
            local hw = w - Look.SHADOW_SMALL
            Look.button(bb, x, y, hw, S(48), "\u{F015}  " .. _("Home"), { on = true })
            self:hit(Geom:new{ x = x, y = y, w = hw, h = S(48) }, function() leave() end)
            y = y + S(48)
        end
        return y
    end
    page = Page:new{ caption = opts.ending and _("Finished") or _("Article"), draw = draw,
        -- (small: it grows to what it holds)
        card = { h = S(120), radius = S(26) },
        on_close = function()
            M._end_open = nil
            if reader and reader.doc_settings then pcall(function() reader.doc_settings:flush() end) end
            if opts.on_close then pcall(opts.on_close) end
        end }
    M._end_open = page
    page:show()
    return page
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
    local news = require("bos_news").itemOf(file)
    if news then return newsPage(file, reader, news, opts) end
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
            -- (ShelfTechUI's home, as the toolbar's close goes: onClose alone
            -- left nothing underneath a book opened from a page, and KOReader
            -- quit; KOReader's onHome went to its file browser)
            { _("Close book"), go(function() require("bos_shelf").home() end), true },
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
--- past a book's last page too, in place of KOReader's end-of-book pop-up
--- or page -- when KOReader's "End of document action" is one of those; its
--- other actions (next file, file browser, mark as read, back to the start)
--- are KOReader's. (Settings → ShelfTechUI's book page off: KOReader's.)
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
        local action = G_reader_settings:readSetting("end_document_action") or "pop-up"
        if require("bos_settings_store").get("end_card") == false or not file
                or (qs and file == qs) or (action ~= "pop-up" and action ~= "book_status") then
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
