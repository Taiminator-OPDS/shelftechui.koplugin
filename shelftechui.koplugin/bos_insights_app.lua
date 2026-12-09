--[[
Insights: your reading in numbers, on one page -- this device's statistics
and Hardcover's figures together, each shown once:

  [ME ▾]                                                [SYNC]
  [BOOKS READ] [THIS YEAR] [AVERAGE ★] [LONGEST STREAK]
  [2026 GOAL ··········· ] [FINISH FORECAST]
  [DAYS YOU READ ······ best day · pages an hour ]   (tap: the calendar)
  [MONTH BY MONTH] [WHEN YOU READ]
  [BOOKS A YEAR]   [RATINGS]
  most read authors

One screen, the same figures always: books, pages, ratings, month by month,
books a year and authors are counted the way Hardcover counts them (finished
books, by the day they were finished). Signed in, they're Hardcover's (every
book you've read, not only this device's); until Hardcover answers, or
signed out, they're this device's own (M.localStats), in the same places.
The days, the hours, the streak and the forecast are this device's
(bos_insights). SYNC sends this device's reading to Hardcover (finished
books with their dates, progress, your stars: bos_hardcover_ui.sync), then
the figures change where they stand: nothing is cleared while it reloads.

[ME ▾] is a list: you, then the readers you follow on Hardcover, then Find
people. A reader's page is theirs: their library first (reading now,
finished lately; Follow), then their figures from Hardcover (a reader's
device statistics are theirs alone). This is Hardcover's reader page: there's
no app of its own.

  M.open(who)     who: nil (you) or { id, name, who } (any reader)
  M.install(ui)   KOReader's Reading progress (its statistics' page, menu
                  and gesture) opens Insights instead (Developer settings:
                  Insights for reading progress)
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local Look = require("bos_look")
local Page = require("bos_page")
local UI = require("bos_ui")
local Screen = Device.screen
local S = Look.S
local BLACK = Blitbuffer.COLOR_BLACK

local M = {}

local function HC() return require("bos_hardcover") end

local function thousands(n)
    local s = tostring(math.floor(tonumber(n) or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

local function tile(bb, x, y, w, h, label, value, sub)
    Look.box(bb, x, y, w, h, { shadow = Look.SHADOW_SMALL })
    Look.label(bb, label, x + S(8), y + S(6), w - S(16), S(16), 8)
    local t = require("ui/widget/textwidget"):new{ text = value, face = Page.serif(18, true), max_width = w - S(16) }
    t:paintTo(bb, x + S(8), y + S(24))
    t:free()
    if sub then Look.label(bb, sub, x + S(8), y + h - S(22), w - S(16), S(16), 8, { color = Look.GRAY }) end
end

--- Bars with a label under each: values { { label, n } }.
local function bars(bb, x, y, w, h, values, title, right)
    Look.box(bb, x, y, w, h, { shadow = Look.SHADOW })
    Look.label(bb, title, x + S(10), y + S(6), w - S(20), S(18), 9)
    if right then Look.label(bb, right, x + S(10), y + S(6), w - S(20), S(18), 9, { align = "right" }) end
    local n = #values
    if n == 0 then return end
    local max = 1
    for _i, v in ipairs(values) do max = math.max(max, v[2]) end
    local cy, chart_h = y + S(30), h - S(30) - S(26)
    local slot = (w - S(20)) / n
    local bw = math.max(S(4), math.floor(slot * 0.62))
    for i, v in ipairs(values) do
        local bh = v[2] > 0 and math.max(S(3), math.floor(chart_h * v[2] / max)) or math.max(1, S(1))
        local bx = x + S(10) + math.floor((i - 1) * slot + (slot - bw) / 2)
        bb:paintRect(bx, cy + chart_h - bh, bw, bh, BLACK)
        if v[2] > 0 and slot >= S(26) then
            Look.label(bb, tostring(v[2]), bx - S(10), cy + chart_h - bh - S(16), bw + S(20), S(14), 7, { align = "center", color = Look.GRAY })
        end
        Look.label(bb, v[1], x + S(10) + math.floor((i - 1) * slot), cy + chart_h + S(5), math.floor(slot), S(16), 7, { align = "center" })
    end
end

--- The Hardcover half: figures `st` (bos_hardcover.stats), in the room from
--- y to bottom. Returns nothing; draws as much as fits.
local function drawHardcover(bb, x, y, w, bottom, st)
    local year = os.date("%Y")
    local tw = math.floor((w - 3 * S(10)) / 4)
    local th = S(74)
    tile(bb, x, y, tw - Look.SHADOW_SMALL, th, _("Books read"), thousands(st.books), st.capped and _("or more") or nil)
    tile(bb, x + tw + S(10), y, tw - Look.SHADOW_SMALL, th, year, thousands(st.year_books), T(_("%1 pages"), thousands(st.year_pages)))
    tile(bb, x + 2 * (tw + S(10)), y, tw - Look.SHADOW_SMALL, th, _("Pages"), thousands(st.pages))
    tile(bb, x + 3 * (tw + S(10)), y, tw - Look.SHADOW_SMALL, th, _("Average"),
        st.average and ("\u{2605} " .. string.format("%.1f", st.average)) or "\u{2013}", st.rated > 0 and T(_("%1 rated"), st.rated) or nil)
    y = y + th + Look.SHADOW_SMALL + S(14)
    -- the goal
    if st.goal and st.goal.goal > 0 and bottom - y > S(60) then
        local gh = S(52)
        Look.box(bb, x, y, w - Look.SHADOW, gh, { shadow = Look.SHADOW })
        Look.label(bb, T(_("%1 goal"), year), x + S(10), y + S(6), w, S(18), 9)
        Look.label(bb, T(_("%1 of %2 books"), st.goal.progress, st.goal.goal), x + S(10), y + S(6), w - S(24) - Look.SHADOW, S(18), 9, { align = "right" })
        Look.slimTrack(bb, x + S(10), y + S(30), w - S(20) - Look.SHADOW, S(12), math.min(1, st.goal.progress / st.goal.goal))
        y = y + gh + Look.SHADOW + S(14)
    end
    -- this year, month by month
    if bottom - y > S(130) then
        local vals = {}
        local names = { "J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D" }
        for m = 1, 12 do vals[m] = { names[m], st.months[m] or 0 } end
        bars(bb, x, y, w - Look.SHADOW, S(118), vals, T(_("%1, month by month"), year), T(_("%1 books"), st.year_books))
        y = y + S(118) + Look.SHADOW + S(14)
    end
    -- the last years | their ratings
    if bottom - y > S(130) then
        local half = math.floor((w - S(14)) / 2)
        local vals, y0 = {}, tonumber(year)
        for yr = y0 - 5, y0 do vals[#vals + 1] = { "'" .. tostring(yr):sub(3), st.years[tostring(yr)] or 0 } end
        bars(bb, x, y, half - Look.SHADOW, S(118), vals, _("Books a year"))
        local dist = {}
        for r = 1, 5 do dist[r] = { r .. "\u{2605}", st.dist[r] or 0 } end
        bars(bb, x + half + S(14), y, w - half - S(14) - Look.SHADOW, S(118), dist, _("Ratings"))
        y = y + S(118) + Look.SHADOW + S(14)
    end
    -- the authors read most
    if #st.authors > 0 and bottom - y > S(50) then
        Look.label(bb, _("Most read authors"), x, y, w, S(18), 9)
        y = y + S(22)
        local line = {}
        for i = 1, math.min(5, #st.authors) do
            local a = st.authors[i]
            line[#line + 1] = a.name .. (a.n > 1 and (" (" .. a.n .. ")") or "")
        end
        Page.wrap(bb, table.concat(line, "  ·  "), Page.serif(14, false, true), x, y, w, math.max(1, math.floor((bottom - y) / S(22))), S(22))
    end
end

--- Hardcover's figures (bos_hardcover.stats' shape), counted from this
--- device's books: the finished ones, by the day they were finished.
function M.localStats()
    local Repo = require("lib/bookshelf_book_repository")
    local year = os.date("%Y")
    local st = { books = 0, pages = 0, year_books = 0, year_pages = 0, rated = 0, rating_sum = 0,
        years = {}, months = {}, authors = {}, dist = { 0, 0, 0, 0, 0 } }
    for m = 1, 12 do st.months[m] = 0 end
    local authors = {}
    local okL, lib = pcall(function() return require("bos_recs").library() end)
    for _i, b in ipairs(okL and lib and lib.books or {}) do
        if b.state == "finished" then
            st.books = st.books + 1
            local _p, _s, _r, pc = Repo.readProgress(b.filepath)
            pc = tonumber(pc) or 0
            st.pages = st.pages + pc
            local on = tostring(Repo.finishedOn(b.filepath) or "")
            local y, m = on:match("^(%d%d%d%d)%-(%d%d)")
            if y then
                st.years[y] = (st.years[y] or 0) + 1
                if y == year then
                    st.year_books = st.year_books + 1
                    st.year_pages = st.year_pages + pc
                    st.months[tonumber(m)] = st.months[tonumber(m)] + 1
                end
            end
            local r = tonumber(b.rating)
            if r and r > 0 then
                st.rated = st.rated + 1
                st.rating_sum = st.rating_sum + r
                local bucket = math.max(1, math.min(5, math.floor(r + 0.5)))
                st.dist[bucket] = st.dist[bucket] + 1
            end
            local a = b.authors and b.authors[1]
            if a then authors[a] = (authors[a] or 0) + 1 end
        end
    end
    st.average = st.rated > 0 and (st.rating_sum / st.rated) or nil
    for name, n in pairs(authors) do st.authors[#st.authors + 1] = { name = name, n = n } end
    table.sort(st.authors, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.name < b.name end)
    for i = #st.authors, 6, -1 do st.authors[i] = nil end
    return st
end

--- You, on one page: this device's statistics and the library's figures
--- (`st`: Hardcover's or this device's, the same shape), each once.
local function drawMine(page, bb, x, y, w, bottom, d, st)
    local Ins = require("bos_insights")
    local reading = require("bos_reading")
    local year = os.date("%Y")
    local gap = S(14)
    -- four numbers
    local tw = math.floor((w - 3 * S(10)) / 4)
    local th = S(74)
    tile(bb, x, y, tw - Look.SHADOW_SMALL, th, _("Books read"), thousands(st.books), T(_("%1 pages"), thousands(st.pages)))
    tile(bb, x + tw + S(10), y, tw - Look.SHADOW_SMALL, th, year, thousands(st.year_books), T(_("%1 pages"), thousands(st.year_pages)))
    tile(bb, x + 2 * (tw + S(10)), y, tw - Look.SHADOW_SMALL, th, _("Average"),
        st.average and ("\u{2605} " .. string.format("%.1f", st.average)) or "\u{2013}",
        st.rated > 0 and T(_("%1 rated"), st.rated) or nil)
    tile(bb, x + 3 * (tw + S(10)), y, tw - Look.SHADOW_SMALL, th, _("Longest streak"),
        T(require("gettext").ngettext("%1 day", "%1 days", d.longest or 0), d.longest or 0),
        (d.best_day or 0) > 0 and T(_("best day %1"), reading.hm(d.best_day)) or nil)
    y = y + th + Look.SHADOW_SMALL + gap
    -- the goal (Hardcover's when it's set there) | the forecast
    local gh = S(92)
    local gw = math.floor((w - gap) * 0.56)
    local hg = st.goal and st.goal.goal > 0 and st.goal
    Ins.goal(bb, x, y, gw - Look.SHADOW, gh, hg and hg.progress or d.done, hg and hg.goal or d.goal, hg and "Hardcover" or nil)
    if not hg then
        -- (this device's goal: a tap sets it; Hardcover's is set there)
        page:hit(Geom:new{ x = x, y = y, w = gw, h = gh }, function()
            local SpinWidget = require("ui/widget/spinwidget")
            UIManager:show(SpinWidget:new{
                title_text = T(_("%1 goal"), year), info_text = _("Books to finish this year"),
                value = d.goal, value_min = 1, value_max = 365, value_step = 1, value_hold_step = 10,
                ok_text = _("Set"),
                callback = function(spin)
                    require("bos_settings_store").set("reading_goal", spin.value)
                    page:refresh("ui")
                end,
            })
        end)
    end
    Ins.forecast(bb, x + gw + gap, y, w - gw - gap - Look.SHADOW, gh, d)
    y = y + gh + Look.SHADOW + gap
    -- the days you read (a tap: KOReader's reading calendar)
    local right = d.pages_hr and T(_("%1 pages an hour"), d.pages_hr) or nil
    local hm_h = Ins.heatmap(bb, x, y, w - Look.SHADOW, d, right)
    page:hit(Geom:new{ x = x, y = y, w = w, h = hm_h }, function() UIManager:broadcastEvent(Event:new("ShowCalendarView")) end)
    y = y + hm_h + Look.SHADOW + gap
    -- month by month | when you read
    local half = math.floor((w - gap) / 2)
    local ch = S(112)
    if bottom - y < ch then return end
    local vals = {}
    local names = { "J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D" }
    for m = 1, 12 do vals[m] = { names[m], st.months[m] or 0 } end
    bars(bb, x, y, half - Look.SHADOW, ch, vals, T(_("%1, month by month"), year))
    Ins.hours(bb, x + half + gap, y, w - half - gap - Look.SHADOW, ch, d)
    y = y + ch + Look.SHADOW + gap
    -- books a year | your ratings
    if bottom - y < ch then return end
    local vals, y0 = {}, tonumber(year)
    for yr = y0 - 5, y0 do vals[#vals + 1] = { "'" .. tostring(yr):sub(3), st.years[tostring(yr)] or 0 } end
    bars(bb, x, y, half - Look.SHADOW, ch, vals, _("Books a year"))
    local dist = {}
    for r = 1, 5 do dist[r] = { r .. "\u{2605}", st.dist[r] or 0 } end
    bars(bb, x + half + gap, y, w - half - gap - Look.SHADOW, ch, dist, _("Ratings"))
    y = y + ch + Look.SHADOW + gap
    -- the authors read most
    if #st.authors > 0 and bottom - y > S(44) then
        Look.label(bb, _("Most read authors"), x, y, w, S(18), 9)
        local line = {}
        for i = 1, math.min(5, #st.authors) do
            local au = st.authors[i]
            line[#line + 1] = au.name .. (au.n > 1 and (" (" .. au.n .. ")") or "")
        end
        Page.wrap(bb, table.concat(line, "  ·  "), Page.serif(14, false, true), x, y + S(22), w,
            math.max(1, math.floor((bottom - y - S(22)) / S(22))), S(22))
    end
end

function M.open(who)
    if M.page and not M.page.closed then UIManager:close(M.page) end
    local o = { who = who, pg = 1 }
    if not who and HC().signedIn() then
        pcall(function() o.st = require("bos_settings_store").get("insights_hc") end)
    end
    local page
    local function load(keep)
        if not keep then o.st, o.err = nil, nil end
        if not keep and not o.who then
            pcall(function() o.st = require("bos_settings_store").get("insights_hc") end)
        end
        local H = HC()
        if not H.signedIn() then return end
        -- a reader: their library too (their page's first half)
        if o.who then
            o.reader = { who = o.who.who or { id = o.who.id, name = o.who.name } }
            require("bos_hardcover_ui").loadReader(o.reader, function()
                if not page.closed then page:refresh("ui") end
            end)
        end
        H.stats(o.who and o.who.id or nil, function(st, why)
            if st and not o.who then
                -- (kept, so the next opening starts from these, not this device's)
                pcall(function() require("bos_settings_store").set("insights_hc", st) end)
            end
            if page.closed then return end
            if st or not o.st then o.st, o.err = st, why end
            page:refresh("ui")
        end)
    end
    local function pick(rect)
        local items = { { text = _("Me"), callback = function() o.who, o.pg = nil, 1 load() page:refresh("ui") end } }
        local H = HC()
        if H.signedIn() then
            for _i, p in ipairs(H.socialCached().people or {}) do
                items[#items + 1] = { text = p.name or p.username or "?", callback = function()
                    o.who, o.pg = { id = p.id, name = p.name or p.username, who = p }, 1
                    load()
                    page:refresh("ui")
                end }
            end
            if #items == 1 then
                items[#items + 1] = { text = _("(the readers you follow on Hardcover show here)"), enabled = false, callback = function() end }
            end
            items[#items + 1] = { text = _("Find people…"), separator_before = true, callback = function()
                require("bos_hardcover_ui").findPeople()
            end }
        else
            items[#items + 1] = { text = _("Sign in to Hardcover to see friends…"), callback = function()
                UIManager:close(page)
                require("bos_hardcover_ui").signIn()
            end }
        end
        UI.openList(items, rect)
    end
    page = Page:new{ caption = _("Insights"),
        draw = function(self, bb, y, w)
            local x = self.pad
            local H = Screen:getHeight()
            local bottom = H - S(12)
            -- [WHO ▾]                                   [CALENDAR]
            local name = o.who and o.who.name or _("Me")
            local kw = math.min(math.floor(w * 0.55), Look.textWidth(Look.case(name), 12) + S(54))
            local rk = Look.button(bb, x, y, kw, S(40), name .. "  \u{25BE}", { size = 12, on = true })
            self:hit(rk, function() pick(Geom:new{ x = x, y = y, w = kw, h = S(40) }) end)
            -- [SYNC]: this device's reading to Hardcover (the calendar is a
            -- tap on the days you read)
            if not o.who and HC().signedIn() then
                local cw = S(130)
                local rc = Look.button(bb, x + w - cw - Look.SHADOW_SMALL, y, cw, S(40), _("Sync"), { size = 12 })
                self:hit(rc, function()
                    require("bos_hardcover_ui").sync(function()
                        if page.closed then return end
                        -- (the figures stay where they are until the new ones come)
                        pcall(function() HC().forget("stats") end)
                        o.loc = nil
                        load(true)
                    end)
                end)
            end
            local signed = HC().signedIn()
            if not o.who then
                -- where the library's figures come from
                Look.label(bb, (signed and o.st) and _("Hardcover · this device") or _("This device"),
                    x + kw + S(12), y, w - kw - S(160), S(40), 9, { align = "center", color = Look.GRAY })
            end
            y = y + S(40) + Look.SHADOW_SMALL + S(14)
            local device = not o.who
            -- you: one page. A reader: two (their library; their figures).
            local pages = device and 1 or 2
            o.pg = math.max(1, math.min(pages, o.pg))
            o.pages = pages
            local foot = pages > 1 and S(50) or 0
            if device then
                local okD, d = pcall(function() return require("bos_insights").gather() end)
                if okD and d then
                    local st = signed and o.st
                    if not st then
                        o.loc = o.loc or M.localStats()
                        st = o.loc
                    end
                    drawMine(self, bb, x, y, w, bottom, d, st)
                else
                    Page.wrap(bb, _("Reading statistics are off: turn them on in Tools → Reading statistics."), Page.serif(15, false, true), x, y, w, 3, S(23), Look.GRAY)
                end
            elseif o.who and o.pg == 1 then
                if o.reader then
                    o.reader.bottom = bottom - foot
                    require("bos_hardcover_ui").drawReader(self, bb, x, y, w, o.reader)
                end
            else
                Page.heading(bb, o.who and T(_("%1 on Hardcover"), o.who.name) or _("On Hardcover"), x, y, w)
                y = y + S(30)
                if o.st then
                    drawHardcover(bb, x, y, w, bottom - foot, o.st)
                else
                    Page.wrap(bb, o.err or (signed and _("Loading…") or _("Sign in to Hardcover to see this.")), Page.serif(15, false, true), x, y, w, 3, S(23), Look.GRAY)
                end
            end
            if pages > 1 then
                local fh, kw2 = S(38), S(56)
                local fy = H - fh - S(12)
                local rp = Look.button(bb, x, fy, kw2, fh, "\u{2039}", { size = 15, enabled = o.pg > 1 })
                if o.pg > 1 then self:hit(rp, function() o.pg = o.pg - 1 self:refresh("ui") end) end
                local rn = Look.button(bb, x + w - kw2 - Look.SHADOW_SMALL, fy, kw2, fh, "\u{203A}", { size = 15, enabled = o.pg < pages })
                if o.pg < pages then self:hit(rn, function() o.pg = o.pg + 1 self:refresh("ui") end) end
                local names = o.who and { _("Library"), _("Figures") } or { _("This device"), _("Hardcover") }
                Look.label(bb, names[o.pg], x + kw2, fy, w - 2 * kw2, fh, 11, { align = "center" })
            end
        end,
        on_swipe = function(self, dir)
            if dir == "west" and o.pg < (o.pages or 1) then o.pg = o.pg + 1 self:refresh("ui")
            elseif dir == "east" then
                if o.pg > 1 then o.pg = o.pg - 1 self:refresh("ui") else self:onClose() end
            end
        end,
        on_close = function()
            M.page = nil
            pcall(function() require("bos_hardcover_ui").freeImages() end)
        end }
    M.page = page
    page:show()
    load()
    -- the list of readers, fresh for the next time it's opened
    pcall(function() HC().socialTouch() end)
    return page
end

--- KOReader's "Reading progress" is Insights.
function M.install(ui)
    local st = ui and ui.statistics
    if not st or st._stui_progress or type(st.onShowReaderProgress) ~= "function" then return end
    local own = st.onShowReaderProgress
    st._stui_progress = own
    st.onShowReaderProgress = function(self, ...)
        if require("bos_settings_store").get("insights_look") == false then return own(self, ...) end
        M.open()
        return true
    end
end

return M
