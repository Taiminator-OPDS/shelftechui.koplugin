--[[
Wrapped: your year in books, as a story of full-screen cards.

  M.open(year)        put the year together (in the background, the first
                      time) and show it
  M.maybeNotify()     on home: from 1 December the year's card ("Your year is
                      ready"), once; in January, last year's once more if it
                      was never opened. Never over a book.
  M.settingsItems()   Settings → Reading → Your reading
  M.copies(manual)    books read as more than one copy, one at a time: merge
                      their reading, keep one copy's, or leave them

The cards, in order: the year, time read, books finished, the long haul (only
when a book started in an earlier year was finished this one), the book of
the year, authors and genres, when you read, your reader type, what you
marked, the year on one page (save it as a picture, or as your sleep
screen), and sharing: a QR code for your phone, either the cards (the phone
draws them from the year the link carries, bos_wrapped_share) or the year
as text.
Tap the right of the screen for the next card, the left to go back; swipe
down or ‹ (top left) to close; ⌂ goes home. Each card is one full refresh, so nothing of the
last one stays behind.

Numbers: bos_wrapped_data (on the device only; nothing is sent anywhere).
--]]

local Blitbuffer = require("ffi/blitbuffer")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Look = require("bos_look")
local Store = require("bos_settings_store")
local UI = require("bos_ui")
local Data = require("bos_wrapped_data")

local Screen = Device.screen
local S = Look.S
local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

local M = {}

local MONTHS = { _("January"), _("February"), _("March"), _("April"), _("May"), _("June"), _("July"),
    _("August"), _("September"), _("October"), _("November"), _("December") }
local WEEKDAYS = { _("Sunday"), _("Monday"), _("Tuesday"), _("Wednesday"), _("Thursday"), _("Friday"), _("Saturday") }

-- ---------------------------------------------------------------- drawing

-- (the cards: Roboto Condensed, as the phone's page draws them; elsewhere:
-- the theme's text face)
local function tface(size, bold, italic)
    if Look.CLASSIC then
        return Look.face(bold and "RobotoCondensed-Bold.ttf" or italic and "RobotoCondensed-Italic.ttf"
            or "RobotoCondensed-Regular.ttf", size)
    end
    return Look.text(size, bold, italic) or (bold and (UI.boldFace(size))) or (italic and (UI.italicFace(size)))
        or UI.face(size)
end

--- Big type (the theme's bold text face); returns its width and height.
local function big(bb, text, x, y, size, color, max_w)
    local tw = TextWidget:new{ text = text, face = tface(size, true), fgcolor = color or BLACK, bold = true,
        max_width = max_w, truncate_with_ellipsis = max_w ~= nil }
    local sz = tw:getSize()
    if bb then tw:paintTo(bb, x, y) end
    tw:free()
    return sz.w, sz.h
end

--- Text in up to `lines` lines; returns the height used. White text goes
--- on black (the reader-type card).
local function wrap(bb, text, face, x, y, w, lines, line_h, color)
    if not rawequal(color, WHITE) then return require("bos_page").wrap(bb, text, face, x, y, w, lines, line_h, color) end
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local args = { text = tostring(text or ""), face = face, width = w, fgcolor = WHITE, bgcolor = BLACK, line_height = 0.2 }
    local tb = TextBoxWidget:new(args)
    if lines and line_h and tb:getSize().h > lines * line_h then
        tb:free()
        args.height, args.height_overflow_show_ellipsis = lines * line_h, true
        tb = TextBoxWidget:new(args)
    end
    local h = tb:getSize().h
    if bb then tb:paintTo(bb, x, y) end
    tb:free()
    return h
end

local function serifI(size) return Look.serif(size, false, true) end

-- Recap is Wrapped for one month: r.month is set (bos_wrapped_data)
local function period(r) return r.month and T("%1 %2", MONTHS[r.month], r.year) or tostring(r.year) end
--- "2026-11" → "November 2026"; 2026 → "2026"
local function periodOf(key)
    local y, m = tostring(key):match("^(%d+)%-(%d+)$")
    return y and period({ year = y, month = tonumber(m) }) or tostring(key)
end

local function hours(secs)
    local h = secs / 3600
    if h >= 10 then return tostring(math.floor(h + 0.5)) end
    return string.format("%.1f", h)
end

local function dateShort(t) return t and os.date("%d %b %Y", t):gsub("^0", "") or "" end

local function cover(bb, b, x, y, w, h)
    -- (no picture: the title in a box, as the phone draws it too)
    local Cover = require("bos_cover")
    if b and b.fp and Cover.get(b.fp, w - 2 * Look.LINE, h - 2 * Look.LINE) then
        Cover.paint(bb, b.fp, x, y, w, h, { shadow = Look.SHADOW_SMALL, title = b.title })
    else
        Look.box(bb, x, y, w, h, { shadow = Look.SHADOW_SMALL })
        if b and b.title then
            wrap(bb, b.title, Look.serif(math.max(8, math.floor(w / 8))), x + S(6), y + S(8), w - S(12), 5, math.floor(w / 6))
        end
    end
end

-- ---------------------------------------------------------------- the cards

--- Each card: function(c, bb, x, y, w, h) where c is the story (c.r: the
--- year; c:hit(rect, fn) for a button). x, y, w, h: the card's body.
local CARDS = {}

-- A star, filled: row by row (the same shape the phone draws).
local function star(bb, cx, cy, R, color)
    local pts = {}
    for k = 0, 9 do
        local a = -math.pi / 2 + k * math.pi / 5
        local rr = k % 2 == 0 and R or R * 0.45
        pts[#pts + 1] = { cx + rr * math.cos(a), cy + rr * math.sin(a) }
    end
    for yy = math.floor(cy - R), math.ceil(cy + R) do
        local xs = {}
        for k = 1, 10 do
            local p, q = pts[k], pts[k % 10 + 1]
            if (p[2] <= yy + 0.5) ~= (q[2] <= yy + 0.5) then
                xs[#xs + 1] = p[1] + (yy + 0.5 - p[2]) * (q[1] - p[1]) / (q[2] - p[2])
            end
        end
        table.sort(xs)
        for k = 1, #xs - 1, 2 do
            local x0 = math.floor(xs[k] + 0.5)
            bb:paintRect(x0, yy, math.max(0, math.floor(xs[k + 1] + 0.5) - x0), 1, color or BLACK)
        end
    end
end
local function stars(bb, n, x, y, size)
    for k = 0, n - 1 do star(bb, x + size / 2 + k * size * 1.1, y + size / 2, size / 2) end
end

function CARDS.cover(c, bb, x, y, w, h)
    local r = c.r
    -- the three books finished last, fanned
    local cw = math.floor(w * 0.30)
    local ch = math.floor(cw * 1.5)
    local fin, books = r.finished, {}
    for i = #fin, math.max(1, #fin - 2), -1 do books[#books + 1] = fin[i] end
    local spots = { { math.floor(w * 0.04), S(34) }, { w - cw - math.floor(w * 0.04), S(20) }, { math.floor((w - cw) / 2), S(56) } }
    local order = #books == 3 and { 2, 3, 1 } or #books == 2 and { 1, 2 } or { 1 }
    local place = #books == 3 and { 1, 2, 3 } or #books == 2 and { 1, 2 } or { 3 }
    for k, i in ipairs(order) do
        local b = books[i]
        if b then
            local sp = spots[place[k]]
            cover(bb, b, x + sp[1], y + sp[2], cw, ch)
        end
    end
    local cy = y + S(56) + ch + S(44)
    if #books == 0 then cy = y + math.floor(h * 0.3) end
    local title = r.friend and T(_("%1's %2"), r.friend, r.year) or T(_("My %1"), period(r))
    cy = cy + wrap(bb, title .. "\n" .. _("in books"), Look.serif(44, true), x, cy, w, 4, S(64)) + S(20)
    local n = r.finished_n or #r.finished
    wrap(bb, T(_("%1 hours of reading"), hours(r.secs)), tface(21), x, cy, w, 1, S(32))
    wrap(bb, T(n == 1 and _("%1 book finished") or _("%1 books finished"), n), tface(21), x, cy + S(38), w, 1, S(32))
end

function CARDS.time(c, bb, x, y, w, h)
    local r = c.r
    local cy = y + S(30)
    Look.label(bb, _("You read for"), x, cy, w, S(24), 14, {})
    cy = cy + S(30)
    local bw, bh = big(bb, hours(r.secs), x - S(2), cy, 84)
    Look.label(bb, _("hours"), x + bw + S(14), cy + bh - S(44), S(200), S(36), 22, {})
    cy = cy + bh + S(10)
    local days = r.secs / 86400
    local per_day = r.secs / 60 / math.max(1, r.days_in_year or 365)
    local line = days >= 1 and T(_("That's %1 whole days, or %2 minutes on an average day."), string.format("%.1f", days), math.floor(per_day + 0.5))
        or T(_("%1 minutes on an average day."), math.floor(per_day + 0.5))
    cy = cy + wrap(bb, line, serifI(18), x, cy, w, 3, S(26)) + S(24)
    -- each month (a Recap: each day)
    local bx, by, bw2, bh2 = x, cy, w - Look.SHADOW, math.min(S(260), y + h - cy - S(30))
    Look.box(bb, bx, by, bw2, bh2, { shadow = Look.SHADOW })
    local vals, letters, names = r.months, { "J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D" }, MONTHS
    if r.month then
        vals, letters, names = {}, {}, {}
        for i = 1, r.span_days or 30 do
            vals[i] = (r.days or {})[string.format("%04d-%02d-%02d", r.year, r.month, i)] or 0
            letters[i] = (i == 1 or i % 5 == 0) and tostring(i) or ""
            names[i] = T("%1 %2", i, MONTHS[r.month])
        end
    end
    local n = #vals
    local top_m, top_v = 1, 0
    for i = 1, n do if vals[i] > top_v then top_m, top_v = i, vals[i] end end
    Look.label(bb, r.month and _("Hours each day") or _("Hours each month"), bx + S(14), by + S(10), bw2 - S(28), S(20), 11, {})
    if top_v > 0 then
        Look.label(bb, T(_("Top: %1, %2 h"), names[top_m], hours(top_v)), bx + S(14), by + S(10), bw2 - S(28), S(20), 11,
            { align = "right", color = Look.INK })
    end
    local gx, gy, gw, gh = bx + S(14), by + S(40), bw2 - S(28), bh2 - S(76)
    local slot = math.floor(gw / n)
    for i = 1, n do
        local v = vals[i]
        local hh = top_v > 0 and math.floor(gh * v / top_v) or 0
        if v > 0 then hh = math.max(S(3), hh) end
        local cx = gx + (i - 1) * slot
        local inset = math.max(1, math.min(S(3), math.floor(slot / 6)))
        Look.box(bb, cx + inset, gy + gh - hh, slot - 2 * inset - math.max(1, S(2)), math.max(1, hh), { fill = i == top_m and BLACK or WHITE, border = math.max(1, S(1.5)) })
        Look.label(bb, letters[i], cx, gy + gh + S(6), slot - S(2), S(18), 10, { align = "center" })
    end
end

function CARDS.finished(c, bb, x, y, w, h)
    local r = c.r
    local cy = y + S(20)
    local count = r.finished_n or #r.finished
    local bw, bh = big(bb, tostring(count), x - S(2), cy, 76)
    Look.label(bb, _("books"), x + bw + S(16), cy + S(14), S(260), S(30), 22, {})
    Look.label(bb, _("finished"), x + bw + S(16), cy + S(44), S(260), S(30), 22, {})
    cy = cy + bh + S(12)
    local line = T(_("%1 pages."), r.pages)
    if r.longest and r.longest.pages then line = line .. " " .. T(_("Your longest was %1, at %2."), r.longest.title, r.longest.pages) end
    if count == 0 then line = (r.month and _("Nothing finished this month.") or _("Nothing finished yet this year: there's still time.")) end
    cy = cy + wrap(bb, line, serifI(17), x, cy, w, 3, S(25)) + S(18)
    -- the wall
    local cols, gap = 6, S(10)
    local cw = math.floor((w - (cols - 1) * gap - Look.SHADOW_SMALL) / cols)
    local ch = math.floor(cw * 1.45)
    local rows = math.max(1, math.min(3, math.floor((y + h - cy - S(60)) / (ch + gap))))
    local shown = math.min(#r.finished, rows * cols)
    for i = 1, shown do
        local f = r.finished[#r.finished - i + 1] -- the latest first
        local k = i - 1
        cover(bb, f, x + (k % cols) * (cw + gap), cy + math.floor(k / cols) * (ch + gap), cw, ch)
    end
    cy = cy + math.ceil(shown / cols) * (ch + gap) + S(6)
    local more = count - shown
    local tail = {}
    if more > 0 then table.insert(tail, T(_("+ %1 more"), more)) end
    if r.abandoned > 0 then table.insert(tail, T(_("%1 set aside (we won't count them)"), r.abandoned)) end
    if #tail > 0 then Look.label(bb, table.concat(tail, " · "), x, cy, w, S(22), 11, { color = Look.GRAY }) end
end

-- The special one: books started in an earlier year, finished this year.
function CARDS.long_haul(c, bb, x, y, w, h)
    local r = c.r
    local cy = y + S(20)
    Look.label(bb, _("The long haul"), x, cy, w, S(24), 14, {})
    cy = cy + S(32)
    local n = #r.long_haul
    local first_year = r.year
    for _i, b in ipairs(r.long_haul) do if b.started then first_year = math.min(first_year, os.date("*t", b.started).year) end end
    local title = n == 1 and T(_("Started in %1, finished in %2."), first_year, r.year)
        or T(_("%1 books started before %2 and finished in it."), n, r.year)
    cy = cy + wrap(bb, title, tface(26, true), x, cy, w, 3, S(36)) + S(10)
    cy = cy + wrap(bb, _("Some books take their time. These waited for you."), serifI(17), x, cy, w, 2, S(25)) + S(22)
    local cw = S(78)
    local ch = math.floor(cw * 1.45)
    local rows = math.max(1, math.min(4, math.floor((y + h - cy) / (ch + S(22)))))
    for i = 1, math.min(n, rows) do
        local b = r.long_haul[i]
        cover(bb, b, x, cy, cw, ch)
        local tx = x + cw + S(20)
        local tw = w - (tx - x)
        local th = wrap(bb, b.title or "", tface(18, true), tx, cy + S(2), tw, 2, S(26))
        if b.author then wrap(bb, b.author, serifI(15), tx, cy + S(4) + th, tw, 1, S(22)) end
        if b.started or b.finished then
            Look.label(bb, T(_("%1 → %2"), dateShort(b.started), dateShort(b.finished)), tx, cy + ch - S(46), tw, S(20), 11, { keep_case = true })
        end
        local bw2 = big(bb, T(_("%1 days"), b.days), tx, cy + ch - S(26), 16)
        cy = cy + ch + S(22)
    end
end

function CARDS.top(c, bb, x, y, w, h)
    local r, t = c.r, c.r.top
    local cy = y + S(18)
    Look.label(bb, r.month and _("The book of your month") or _("The book of your year"), x, cy, w, S(24), 14, { align = "center" })
    cy = cy + S(36)
    local cw = math.min(math.floor(w * 0.42), S(230))
    local ch = math.floor(cw * 1.5)
    cover(bb, t, x + math.floor((w - cw) / 2), cy, cw, ch)
    cy = cy + ch + S(18)
    cy = cy + wrap(bb, t.title or "", tface(22, true), x, cy, w, 2, S(30)) + S(2)
    if t.author then cy = cy + wrap(bb, t.author, serifI(16), x, cy, w, 1, S(24)) end
    cy = cy + S(16)
    local boxes = { { hours(t.secs) .. " h", _("with it") } }
    if t.days then table.insert(boxes, { tostring(t.days), t.days == 1 and _("day to finish") or _("days to finish") }) end
    if t.rating and t.rating > 0 then table.insert(boxes, { "", r.friend and _("their rating") or _("your rating"), stars = math.min(5, math.floor(t.rating + 0.5)) }) end
    local gap = S(12)
    local bw2 = math.floor((w - (#boxes - 1) * gap - Look.SHADOW_SMALL) / #boxes)
    for i, b in ipairs(boxes) do
        local bx = x + (i - 1) * (bw2 + gap)
        Look.box(bb, bx, cy, bw2, S(86), { shadow = Look.SHADOW_SMALL })
        if b.stars then
            stars(bb, b.stars, bx + S(12), cy + S(16), math.min(S(24), math.floor((bw2 - S(24)) / 5.5)))
        else
            big(bb, b[1], bx + S(12), cy + S(8), 26, BLACK, bw2 - S(20))
        end
        Look.label(bb, b[2], bx + S(12), cy + S(56), bw2 - S(20), S(20), 10, {})
    end
    cy = cy + S(86) + S(18)
    if t.sitting and t.sitting.secs and t.sitting.secs >= 600 then
        local mins = math.floor(t.sitting.secs / 60 + 0.5)
        local dur = mins >= 60 and T(_("%1 h %2"), math.floor(mins / 60), string.format("%02d", mins % 60)) or T(_("%1 minutes"), mins)
        wrap(bb, T(_("Your longest sitting with it: %1, on a %2 in %3."), dur, WEEKDAYS[os.date("*t", t.sitting.at).wday],
            MONTHS[os.date("*t", t.sitting.at).month]), serifI(16), x, cy, w, 2, S(24))
    end
end

function CARDS.authors(c, bb, x, y, w, h)
    local r = c.r
    local cy = y + S(18)
    Look.label(bb, _("Your top authors"), x, cy, w, S(24), 14, {})
    cy = cy + S(34)
    for i, a in ipairs(r.authors) do
        local rh = i == 1 and S(64) or S(46)
        big(bb, tostring(i), x, cy + (i == 1 and S(4) or S(4)), i == 1 and 32 or 22)
        local tx = x + S(56)
        wrap(bb, a.name, Look.serif(i == 1 and 24 or 18), tx, cy, w - S(56), 1, S(32))
        Look.label(bb, a.secs and T(a.books == 1 and _("%1 book · %2 h") or _("%1 books · %2 h"), a.books, hours(a.secs))
            or T(a.books == 1 and _("%1 book") or _("%1 books"), a.books),
            tx, cy + rh - S(26), w - S(56), S(20), 10, {})
        bb:paintRect(x, cy + rh, w, math.max(1, S(1.5)), Look.INK)
        cy = cy + rh + S(10)
    end
    if #r.genres > 0 then
        cy = cy + S(16)
        Look.label(bb, _("Your genres"), x, cy, w, S(24), 14, {})
        cy = cy + S(34)
        for _i, g in ipairs(r.genres) do
            local lw = math.floor(w * 0.32)
            Look.label(bb, g.name, x, cy, lw, S(26), 12, { keep_case = false })
            Look.track(bb, x + lw + S(8), cy + S(5), w - lw - S(70), S(16), g.pct / 100)
            Look.label(bb, g.pct .. "%", x + w - S(56), cy, S(56), S(26), 12, { align = "right" })
            cy = cy + S(36)
        end
    end
end

function CARDS.habits(c, bb, x, y, w, h)
    local r = c.r
    local cy = y + S(16)
    Look.label(bb, _("You read most at"), x, cy, w, S(24), 14, {})
    cy = cy + S(28)
    local ph = r.peak_hour or 21
    local label = ph == 0 and _("midnight") or ph == 12 and _("noon")
        or (ph < 12 and T(_("%1 am"), ph) or T(_("%1 pm"), ph - 12))
    local _bw, bh = big(bb, label, x - S(2), cy, 52)
    cy = cy + bh + S(12)
    -- each hour
    local bx, bw2, bh2 = x, w - Look.SHADOW, S(150)
    Look.box(bb, bx, cy, bw2, bh2, { shadow = Look.SHADOW })
    local maxv = 0
    for i = 1, 24 do maxv = math.max(maxv, r.hours[i]) end
    local gx, gy, gw, gh = bx + S(12), cy + S(12), bw2 - S(24), bh2 - S(46)
    local slot = gw / 24
    for i = 1, 24 do
        local v = r.hours[i]
        local hh = maxv > 0 and math.floor(gh * v / maxv) or 0
        if v > 0 then hh = math.max(S(2), hh) end
        local hx = gx + math.floor((i - 1) * slot)
        bb:paintRect(hx + 1, gy + gh - hh, math.max(1, math.floor(slot) - S(2)), hh, (i - 1) == ph and Look.INK or Look.GRAY)
    end
    local marks = { { 0, _("midnight") }, { 6, _("6 am") }, { 12, _("noon") }, { 18, _("6 pm") } }
    for _i, m in ipairs(marks) do
        Look.label(bb, m[2], gx + math.floor(m[1] * slot), gy + gh + S(6), S(120), S(18), 9, {})
    end
    cy = cy + bh2 + Look.SHADOW + S(18)
    local gap = S(14)
    local cw = math.floor((w - gap - Look.SHADOW_SMALL) / 2)
    local function stat(bx2, title, value, sub)
        Look.box(bb, bx2, cy, cw, S(120), { shadow = Look.SHADOW_SMALL })
        Look.label(bb, title, bx2 + S(14), cy + S(10), cw - S(28), S(20), 11, { color = Look.GRAY })
        big(bb, value, bx2 + S(14), cy + S(34), 26, BLACK, cw - S(28))
        Look.label(bb, sub, bx2 + S(14), cy + S(86), cw - S(28), S(20), 10, { keep_case = true })
    end
    if r.busiest_day then
        stat(x, _("Busiest day"), WEEKDAYS[r.busiest_day.wday], T(_("%1 min on average"), math.floor(r.busiest_day.avg / 60 + 0.5)))
    end
    if r.streak and r.streak.n > 0 then
        stat(x + cw + gap, _("Longest streak"), T(r.streak.n == 1 and _("%1 day") or _("%1 days"), r.streak.n),
            r.streak.n > 1 and r.streak.from and (os.date("%d %b", r.streak.from):gsub("^0", "") .. " – " .. os.date("%d %b", r.streak.to):gsub("^0", "")) or "")
    end
    cy = cy + S(120) + S(20)
    wrap(bb, T(r.month and _("You read on %1 days of the month.") or _("You read on %1 days of the year."), r.days_read), serifI(17), x, cy, w, 2, S(25))
end

function CARDS.persona(c, bb, x, y, w, h)
    local r = c.r
    local p = r.persona
    -- inverted: white on black
    local cy = y + math.floor(h * 0.16)
    Look.label(bb, r.friend and T(_("%1 is"), r.friend) or _("You are"), x, cy, w, S(24), 14, { color = WHITE, keep_case = r.friend and true or nil })
    cy = cy + S(34)
    cy = cy + wrap(bb, p.name, tface(40, true), x, cy, w, 3, S(52), WHITE) + S(20)
    Look.stripes(bb, x, cy, w, S(14), WHITE)
    cy = cy + S(34)
    for _i, f in ipairs(p.facts) do
        Look.label(bb, f[1], x, cy, math.floor(w * 0.3), S(26), 12, { color = WHITE })
        wrap(bb, f[2], serifI(17), x + math.floor(w * 0.32), cy, math.floor(w * 0.68), 2, S(25), WHITE)
        cy = cy + S(48)
    end
    Look.label(bb, _("One of 30 reader types, from when, how long and how much you read."), x, y + h - S(30), w, S(20), 9, { color = WHITE })
end

function CARDS.highlights(c, bb, x, y, w, h)
    local r = c.r
    local cy = y + S(18)
    local figs = { { tostring(r.highlights), _("highlights") }, { tostring(r.notes), _("notes") } }
    if r.words and r.words > 0 then table.insert(figs, { tostring(r.words), _("words looked up") }) end
    local fw = math.floor(w / #figs)
    for i, f in ipairs(figs) do
        local fx = x + (i - 1) * fw
        local _bw, bh = big(bb, f[1], fx, cy, 50)
        Look.label(bb, f[2], fx, cy + bh + S(2), fw - S(8), S(20), 11, {})
    end
    cy = cy + S(110)
    if r.quote then
        Look.label(bb, _("A line you marked"), x, cy, w, S(22), 12, {})
        cy = cy + S(30)
        local qx, qw = x + S(24), w - S(48) - Look.SHADOW
        local qh = require("bos_page").wrap(nil, "“" .. r.quote.text .. "”", Look.serif(22), 0, 0, qw, 7, S(32))
        local box_h = qh + S(96)
        Look.box(bb, x, cy, w - Look.SHADOW, box_h, { shadow = Look.SHADOW })
        wrap(bb, "“" .. r.quote.text .. "”", Look.serif(22), qx, cy + S(24), qw, 7, S(32))
        Look.stripes(bb, qx, cy + S(30) + qh, qw, S(10))
        Look.label(bb, (r.quote.title or "") .. (r.quote.author and (" · " .. r.quote.author) or ""), qx, cy + S(50) + qh, qw, S(20), 10, {})
        cy = cy + box_h + S(24)
    end
    if r.most_marked and r.most_marked.n > 0 then
        wrap(bb, T(_("Most marked: %1, %2 highlights."), r.most_marked.title, r.most_marked.n), serifI(16), x, cy, w, 2, S(24))
    end
end

function CARDS.summary(c, bb, x, y, w, h, for_picture)
    local r = c.r
    local cy = y + S(8)
    local bw2 = w - Look.SHADOW
    local bh_title = S(40)
    local cell_h = S(78)
    local figs = {
        { _("Time read"), hours(r.secs) .. " h" },
        { _("Books finished"), tostring(r.finished_n or #r.finished) },
        { _("Top author"), r.authors[1] and r.authors[1].name or "—" },
        { _("Top genre"), r.genres[1] and r.genres[1].name or "—" },
        { _("Longest streak"), T(r.streak.n == 1 and _("%1 day") or _("%1 days"), r.streak.n) },
        { _("Highlights"), tostring(r.highlights) },
    }
    local rows = math.ceil(#figs / 2)
    local book_h = S(150)
    local box_h = bh_title + rows * cell_h + book_h
    Look.box(bb, x, cy, bw2, box_h, { shadow = Look.SHADOW })
    Look.stripes(bb, x + S(8), cy + S(10), bw2 - S(16), S(20))
    local cap = T(_("My %1 in books"), period(r))
    local tw = Look.textWidth(Look.case(cap), 13) + S(20)
    bb:paintRect(x + math.floor((bw2 - tw) / 2), cy + S(6), tw, S(28), Look.PAPER)
    Look.label(bb, cap, x, cy + S(6), bw2, S(28), 13, { align = "center" })
    bb:paintRect(x, cy + bh_title, bw2, Look.LINE, Look.INK)
    local half = math.floor(bw2 / 2)
    for i, f in ipairs(figs) do
        local k = i - 1
        local fx, fy = x + (k % 2) * half, cy + bh_title + math.floor(k / 2) * cell_h
        Look.label(bb, f[1], fx + S(14), fy + S(8), half - S(24), S(18), 10, { color = Look.GRAY })
        big(bb, f[2], fx + S(14), fy + S(28), 22, BLACK, half - S(28))
        bb:paintRect(fx, fy + cell_h, half, Look.LINE, Look.INK)
        if k % 2 == 0 then bb:paintRect(fx + half, fy, Look.LINE, cell_h, Look.INK) end
    end
    local by = cy + bh_title + rows * cell_h + S(14)
    if r.top then
        local cw = S(80)
        cover(bb, r.top, x + S(14), by, cw, math.floor(cw * 1.5) > book_h - S(28) and book_h - S(28) or math.floor(cw * 1.5))
        local tx = x + S(14) + cw + S(18)
        Look.label(bb, r.month and _("Book of the month") or _("Book of the year"), tx, by, bw2 - (tx - x) - S(10), S(18), 10, { color = Look.GRAY })
        wrap(bb, r.top.title or "", Look.serif(19), tx, by + S(24), bw2 - (tx - x) - S(14), 2, S(26))
        Look.label(bb, r.persona.name, tx, by + book_h - S(48), bw2 - (tx - x) - S(14), S(18), 10, {})
    end
    if for_picture or r.friend then return end
    -- keys
    local ky = y + h - S(60)
    local gap = S(14)
    local kw = math.floor((w - gap - Look.SHADOW_SMALL) / 2)
    -- (a Recap has no Share: the phone's page draws years)
    local rect = Look.button(bb, x, ky, r.month and w - Look.SHADOW_SMALL or kw, S(52), _("Save as picture"), { size = 13 })
    c:hit(rect, function() M.savePicture(c) end)
    if r.month then return end
    rect = Look.button(bb, x + kw + gap, ky, kw, S(52), _("Share") .. " ›", { size = 13, on = true })
    c:hit(rect, function() c:go(#c.cards) end)
end

-- The last card: a QR code for your phone. Cards: the QR is a link that
-- carries the year, and the phone draws the cards. Text: the year as text.
local qr = {}
local function qrWidget(text, size)
    if qr.text ~= text or qr.size ~= size then
        if qr.widget then qr.widget:free() end
        local ok, QRWidget = pcall(require, "ui/widget/qrwidget")
        qr.widget = ok and QRWidget:new{ text = text, width = size, height = size } or nil
        qr.text, qr.size = text, size
    end
    return qr.widget
end
M._freeQR = function() if qr.widget then qr.widget:free() end qr.widget, qr.text = nil, nil end

function CARDS.share(c, bb, x, y, w, h)
    local Share = require("bos_wrapped_share")
    local cy = y + S(10)
    local _bw, bh = big(bb, _("Share your year"), x, cy, 30)
    cy = cy + bh + S(16)
    -- Picture | Text
    local gap = S(12)
    local tw = math.floor((w - gap - Look.SHADOW_SMALL) / 2)
    local mode = c.share_mode or "phone"
    local rect = Look.button(bb, x, cy, tw, S(46), _("Cards"), { size = 12, on = mode == "phone" })
    c:hit(rect, function() c:shareMode("phone") end)
    rect = Look.button(bb, x + tw + gap, cy, tw, S(46), _("Text"), { size = 12, on = mode == "text" })
    c:hit(rect, function() c:shareMode("text") end)
    cy = cy + S(46) + S(22)
    -- the QR card (the cards' one is dense: it carries the whole year)
    local bw2 = w - Look.SHADOW
    local line = mode == "text"
        and _("Scan it with your phone's camera: your year as text, ready to paste anywhere.")
        or _("Scan it with your phone's camera: your phone draws every card, to save or share. Nothing is sent from this device.")
    local ky = y + h - S(60)
    local line_h = wrap(nil, line, serifI(16), x, 0, w, 3, S(26))
    -- (as big as the card leaves room for: the words under it and the keys)
    local room = ky - S(20) - line_h - S(18) - cy - S(40)
    local q = math.max(S(120), math.min(mode == "phone" and S(420) or S(330), bw2 - S(40), room))
    local box_h = q + S(40)
    Look.box(bb, x, cy, bw2, box_h, { shadow = Look.SHADOW })
    local qx, qy = x + math.floor((bw2 - q) / 2), cy + S(20)
    if mode == "phone" then c.share_link = c.share_link or Share.link(c.src or c.r) end
    local wdg = qrWidget(mode == "text" and Share.text(c.src or c.r) or c.share_link, q)
    if wdg then wdg:paintTo(bb, qx, qy) end
    wrap(bb, line, serifI(16), x, cy + box_h + S(18), w, 3, S(26))
    -- keys: again | Hardcover | done
    local HC = require("bos_hardcover")
    local keys = { { _("See it again"), function() c:go(1) end } }
    if HC.signedIn() then
        local posted = Store.get("wrapped_posted_" .. c.r.year)
        keys[#keys + 1] = { posted and _("On Hardcover") or _("Hardcover"), not posted and function()
            UIManager:show(InfoMessage:new{ text = _("Sending to Hardcover…"), timeout = 2 })
            HC.postWrapped(c.r.year, Share.link(c.src or c.r), (c.src or c.r).top, function(ok, why)
                if ok then
                    Store.set("wrapped_posted_" .. c.r.year, true)
                    UIManager:show(InfoMessage:new{ text = _("On Hardcover: a note on your book of the year. Friends with ShelfTechUI see it under their friends key."), timeout = 5 })
                    c:go(c.i)
                else
                    UIManager:show(InfoMessage:new{ text = why or _("Hardcover didn't answer."), timeout = 4 })
                end
            end)
        end, posted }
    end
    keys[#keys + 1] = { _("Done"), function() c:onClose() end }
    local kw = math.floor((w - gap * (#keys - 1) - Look.SHADOW_SMALL) / #keys)
    for i, k in ipairs(keys) do
        rect = Look.button(bb, x + (i - 1) * (kw + gap), ky, kw, S(52), k[1], { size = #keys > 2 and 12 or 13, on = k[3] })
        if k[2] then c:hit(rect, k[2]) end
    end
end

function CARDS.empty(c, bb, x, y, w, h)
    local cy = y + math.floor(h * 0.25)
    big(bb, period(c.r), x, cy, c.r.month and 48 or 72)
    cy = cy + S(110)
    wrap(bb, c.r.month and _("Not much to recap: this month had little reading in it.")
        or _("Not much to wrap yet: read a little more this year, and your year in books will be here."),
        serifI(20), x, cy, w, 4, S(30))
end

-- ---------------------------------------------------------------- the story

local Story = InputContainer:extend{
    name = "stui_wrapped",
    covers_fullscreen = true,
    r = nil,
}

function Story:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    local r = self.r
    if (r.secs or 0) < 600 then
        self.cards = { "empty" }
    else
        self.cards = { "cover", "time", "finished" }
        if #r.long_haul > 0 and not r.month then table.insert(self.cards, "long_haul") end
        if r.top then table.insert(self.cards, "top") end
        if #r.authors > 0 then table.insert(self.cards, "authors") end
        table.insert(self.cards, "habits")
        table.insert(self.cards, "persona")
        if r.highlights > 0 or r.notes > 0 or (r.words or 0) > 0 then table.insert(self.cards, "highlights") end
        table.insert(self.cards, "summary")
        -- (a friend's year: theirs to share, not yours)
        if not r.friend and not r.month then table.insert(self.cards, "share") end
    end
    self.i = 1
    local all = function() return self.dimen end
    self.ges_events = {
        WTap = { GestureRange:new{ ges = "tap", range = all } },
        WSwipe = { GestureRange:new{ ges = "swipe", range = all } },
        WHold = { GestureRange:new{ ges = "hold", range = all } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } }, Next = { { Device.input.group.PgFwd } },
            Prev = { { Device.input.group.PgBack } } }
    end
end

function Story:hit(rect, fn) table.insert(self.hits, { rect = rect, fn = fn }) end
function Story:crumb()
    return self.r.month and T(_("Recap · %1"), MONTHS[self.r.month]) or T(_("Wrapped · %1"), self.r.year)
end

--- One card, with its frame: the bars along the top, the year, ✕.
function Story:paintCard(bb, id, for_picture)
    -- (in Wrapped's fixed look, whatever the theme: the phone draws the same)
    if not Look.CLASSIC then return Look.classic(self.paintCard, self, bb, id, for_picture) end
    local W, H = Screen:getWidth(), Screen:getHeight()
    local dark = id == "persona"
    local paper, ink = dark and BLACK or Look.PAPER, dark and WHITE or Look.INK
    -- (the nav row stays on paper on the dark card: the card goes black under it)
    bb:paintRect(0, 0, W, H, for_picture and paper or Look.PAPER)
    local pad = S(24)
    local x, w = pad, W - 2 * pad
    local y
    if for_picture then
        y = S(34)
        Look.label(bb, self:crumb(), x, y, w, S(36), 11, { color = ink, keep_case = false })
        y = y + S(46)
    else
        -- the nav row every screen shares ([⌂] ‹  Wrapped · 2026), then
        -- the progress bars, one per card
        y = require("bos_page").navBar(bb, {
            crumb = self:crumb(),
            back = function() self:onClose() end,
            home = function() self:onClose() require("bos_shelf").home() end,
            hit = function(r, fn) self:hit(r, fn) end,
        }) + S(12)
        if dark then bb:paintRect(0, y - S(6), W, H - y + S(6), paper) end
        local n = #self.cards
        local gap = S(5)
        local sw = math.floor((w - (n - 1) * gap) / n)
        for k = 1, n do
            local sx = x + (k - 1) * (sw + gap)
            bb:paintRect(sx, y, sw, S(6), ink)
            if k > self.i then bb:paintRect(sx + 1, y + 1, sw - 2, S(6) - 2, paper) end
        end
        y = y + S(6) + S(16)
    end
    local foot = for_picture and S(10) or S(34)
    local ok, err = pcall(CARDS[id], self, bb, x, y, w, H - y - foot, for_picture)
    if not ok then logger.warn("ShelfTechUI: Wrapped card", id, err) end
    if not for_picture and id ~= "share" then
        if self.i > 1 then Look.label(bb, _("‹ back"), x, H - S(30), w, S(22), 10, { color = dark and WHITE or Look.GRAY }) end
        Look.label(bb, self.i < #self.cards and _("tap for the next card ›") or "", x, H - S(30), w, S(22), 10,
            { align = "right", color = dark and WHITE or Look.GRAY })
    end
end

function Story:paintTo(bb, x, y)
    self.hits = {}
    self:paintCard(bb, self.cards[self.i])
end

function Story:go(i)
    self.i = math.max(1, math.min(#self.cards, i))
    UIManager:setDirty(self, "full")
end

--- Cards (the link the phone draws them from) or Text.
function Story:shareMode(mode)
    self.share_mode = mode
    UIManager:setDirty(self, "full")
end

local function inside(p, r) return p and r and p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h end

function Story:onWTap(_, ges)
    for k = #(self.hits or {}), 1, -1 do
        local h = self.hits[k]
        if inside(ges.pos, h.rect) then
            UI.press(h.rect, h.fn, function(r)
                if UIManager:isWidgetShown(self) then UIManager:setDirty(self, function() return "ui", r end) end
            end)
            return true
        end
    end
    if ges.pos.x < Screen:getWidth() * 0.35 then self:onPrev() else self:onNext() end
    return true
end

function Story:onWSwipe(_, ges)
    local d = ges.direction
    if d == "south" or d == "north" then self:onClose()
    elseif d == "west" then self:onNext()
    elseif d == "east" then self:onPrev() end
    return true
end

function Story:onWHold() return true end
function Story:onNext() if self.i < #self.cards then self:go(self.i + 1) end return true end
function Story:onPrev() if self.i > 1 then self:go(self.i - 1) end return true end

function Story:onShow() UIManager:setDirty(self, "full") return true end
function Story:onCloseWidget()
    -- (home's Wrapped key: seen now, light)
    UIManager:nextTick(function()
        pcall(function()
            local bw = require("bos_shelf").shelfWidget()
            if bw then bw:_rebuild() UIManager:setDirty(bw, "ui") end
        end)
    end)
    M._freeQR()
    UIManager:setDirty(nil, "full")
end
function Story:onClose() UIManager:close(self) return true end

M.Story = Story

-- ---------------------------------------------------------------- the picture

--- The year on one page, as a PNG in the screenshots folder; returns its path.
local function shotDir()
    local dir
    pcall(function() dir = require("ui/widget/screenshoter"):getScreenshotDir() end)
    return dir or (require("datastorage"):getFullDataDir() .. "/screenshots")
end

--- One card as a PNG (without the bars, ✕ and hints); true if written.
local function writeCard(story, id, path)
    local W, H = Screen:getWidth(), Screen:getHeight()
    local bb = Blitbuffer.new(W, H, Screen.bb:getType())
    local saved_hits = story.hits
    story.hits = {}
    local ok, err = pcall(function() story:paintCard(bb, id, true) end)
    story.hits = saved_hits
    if ok then ok, err = pcall(function() bb:writePNG(path) end) end
    bb:free()
    if not ok then logger.warn("ShelfTechUI: Wrapped picture:", id, err) end
    return ok
end

--- The year on one page, as a PNG in the screenshots folder; returns its path.
function M.renderPicture(story)
    local dir = shotDir()
    require("util").makePath(dir)
    local r = story.r
    local path = r.month and string.format("%s/recap-%04d-%02d.png", dir, r.year, r.month) or T("%1/wrapped-%2.png", dir, r.year)
    return writeCard(story, "summary", path) and path or nil
end

--- The summary card as a picture, offered as the sleep screen.
function M.savePicture(story)
    local path = M.renderPicture(story)
    if not path then
        UIManager:show(InfoMessage:new{ text = _("The picture couldn't be saved."), timeout = 3 })
        return
    end
    UIManager:show(ConfirmBox:new{
        text = T(_("Saved as %1.\n\nUse it as your sleep screen?"), path),
        ok_text = _("Use it"),
        cancel_text = _("No"),
        ok_callback = function()
            G_reader_settings:saveSetting("screensaver_type", "document_cover")
            G_reader_settings:saveSetting("screensaver_document_cover", path)
            UIManager:show(InfoMessage:new{ text = _("It's your sleep screen now (Settings → Device → Screen → Sleep screen to change it)."), timeout = 4 })
        end,
    })
end

-- ---------------------------------------------------------------- open

M._busy = false

local function show(r)
    r.days_in_year = r.span_days or (os.date("*t").year == r.year) and tonumber(os.date("%j")) or 365
    -- (drawn from what the link carries, so the phone's cards are these)
    local Share = require("bos_wrapped_share")
    local s = Share.toR(Share.payload(r), nil, r)
    s.month, s.days, s.span_days = r.month, r.days, r.span_days
    UIManager:show(Story:new{ r = s, src = r })
end

--- A friend's Wrapped (its link, from Hardcover), as a story.
function M.openFriend(link, name)
    local Share = require("bos_wrapped_share")
    local d = Share.decode(link)
    if not d then
        return UIManager:show(InfoMessage:new{ text = _("This Wrapped couldn't be read."), timeout = 3 })
    end
    local r = Share.toR(d, name)
    r.days_in_year = 365
    UIManager:show(Story:new{ r = r })
end

--- Put the year (or a month: "2026-11", Recap) together (a background
--- process: seconds on a big library), keep it, and show it. A past one's
--- numbers are kept for good; the current one's are worked out again after
--- six hours.
function M.open(year)
    year = year or os.date("*t").year
    if M._busy then return end
    Store.set("wrapped_opened_" .. year, true)
    local kept = Data.cached(year)
    local this_year = os.date("*t").year == year or os.date("%Y-%m") == year
    if kept and (not this_year or os.time() - (kept.at or 0) < 6 * 3600) then
        show(kept)
        return
    end
    local ffiutil = require("ffi/util")
    local ok, pid = pcall(ffiutil.runInSubProcess, function()
        local okC, r = pcall(Data.compute, year)
        if okC and r then Data.save(year, r) else logger.warn("ShelfTechUI: Wrapped failed:", r) end
    end)
    if not ok or not pid then
        -- no background process here: work it out now
        local okC, r = pcall(Data.compute, year)
        if okC and r then Data.save(year, r) show(r) end
        return
    end
    M._busy = true
    local msg = InfoMessage:new{ text = T(_("Putting your %1 together…"), periodOf(year)) }
    UIManager:show(msg)
    local waited = 0
    local function poll()
        if not ffiutil.isSubProcessDone(pid) and waited < 120 then
            waited = waited + 1
            UIManager:scheduleIn(0.5, poll)
            return
        end
        M._busy = false
        UIManager:close(msg)
        local r = Data.cached(year)
        if r and (r.at or 0) >= os.time() - 300 then
            show(r)
        else
            UIManager:show(InfoMessage:new{ text = T(_("Your %1 couldn't be put together. Is Reading statistics on (Tools → Reading statistics)?"), periodOf(year)) })
        end
    end
    UIManager:scheduleIn(0.5, poll)
end

-- ---------------------------------------------------------------- the notification

-- (also any card on home with its own draw(bb, x, y, w): see M.copies)
local Note = InputContainer:extend{ name = "stui_wrapped_note", year = nil, again = false }

function Note:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.cw = W - 2 * S(40)
    self.ch = self.ch or S(400)
    self.card = Geom:new{ x = S(40), y = math.floor((H - self.ch) / 2) - S(40), w = self.cw, h = self.ch }
    local all = function() return self.dimen end
    self.ges_events = { NTap = { GestureRange:new{ ges = "tap", range = all } } }
end

function Note:region()
    local c = self.card
    return Geom:new{ x = c.x, y = c.y, w = c.w + S(10), h = c.h + S(10) }
end

function Note:paintTo(bb)
    local c = self.card
    self.hits = {}
    Look.box(bb, c.x, c.y, c.w, c.h, { shadow = S(8) })
    local bh = S(34)
    Look.stripes(bb, c.x + Look.LINE, c.y + Look.LINE + S(6), c.w - 2 * Look.LINE, bh - S(12))
    local cap = self.cap or _("Wrapped")
    local tw = Look.textWidth(Look.case(cap), 12) + S(20)
    bb:paintRect(c.x + math.floor((c.w - tw) / 2), c.y + Look.LINE + S(4), tw, bh - S(8), Look.PAPER)
    Look.label(bb, cap, c.x, c.y + Look.LINE + S(2), c.w, bh - S(4), 12, { align = "center" })
    bb:paintRect(c.x, c.y + bh, c.w, Look.LINE, Look.INK)
    local x, w = c.x + S(26), c.w - S(52)
    local y = c.y + bh + S(22)
    if self.draw then return self:draw(bb, x, y, w) end
    Look.label(bb, self.again and _("Still waiting for you") or _("Your year is ready"), x, y, w, S(22), 12, {})
    y = y + S(30)
    local _bw, h1 = big(bb, tostring(self.year), x, y, 40)
    y = y + h1
    local _bw2, h2 = big(bb, _("in books"), x, y, 40)
    y = y + h2 + S(12)
    wrap(bb, _("What you read, when you read, and the book that stayed with you. About a minute."), serifI(16), x, y, w, 3, S(24))
    local ky = c.y + c.h - S(80)
    local gap = S(14)
    local ow = math.floor((w - gap) * 0.6)
    local r1 = Look.button(bb, x, ky, ow, S(52), _("Open") .. " ›", { size = 14, on = true })
    local r2 = Look.button(bb, x + ow + gap, ky, w - ow - gap - Look.SHADOW_SMALL, S(52), _("Later"), { size = 14 })
    table.insert(self.hits, { rect = r1, fn = function() UIManager:close(self) M.open(self.year) end })
    table.insert(self.hits, { rect = r2, fn = function() UIManager:close(self) end })
end

function Note:onNTap(_, ges)
    for _i, h in ipairs(self.hits or {}) do
        if inside(ges.pos, h.rect) then UI.press(h.rect, h.fn) return true end
    end
    if not inside(ges.pos, self.card) and not self.modal then UIManager:close(self) end
    return true
end

function Note:onShow() UIManager:setDirty(self, function() return "ui", self:region() end) return true end
function Note:redraw() UIManager:setDirty(self, function() return "ui", self:region() end) end
function Note:onCloseWidget()
    local r = self:region()
    UIManager:setDirty(nil, function() return "ui", r end)
end

M.Note = Note

local function readerOpen()
    local R = package.loaded["apps/reader/readerui"]
    return R and R.instance ~= nil
end

--- On home, from 1 December: this year's card, once. In January: last
--- year's, once more, if it was never opened. Only with an hour of reading
--- or more to wrap.
--- The Wrapped that's ready now, for home's key: this year's from 1
--- December, last year's until 10 January (with an hour of reading in it).
--- Outside those days, last month's Recap ("2026-11") from the 1st to the
--- 10th (with half an hour in it; Settings → Reading → Monthly recap).
--- Returns year (or month), seen (opened once) -- or nil.
local ready_memo = {}
--- The last day of January the Wrapped key stays on home (0: it goes with
--- the old year; Settings → Reading → Wrapped key until).
function M.lastDay()
    return tonumber(Store.get("wrapped_until")) or 1
end

function M.ready(now)
    local d = os.date("*t", now or os.time())
    local year, need
    if d.month == 12 or (d.month == 1 and d.day <= M.lastDay()) then
        if Store.get("wrapped_notify") == false then return nil end
        year, need = d.month == 12 and d.year or d.year - 1, 3600
    elseif d.day <= 10 and Store.get("recap_on") ~= false then
        year, need = d.month == 1 and string.format("%04d-12", d.year - 1) or string.format("%04d-%02d", d.year, d.month - 1), 1800
    else return nil end
    -- (the reading asked once a day: it reads the statistics)
    local day = os.date("%Y-%m-%d", now or os.time())
    if ready_memo.day ~= day then
        ready_memo.day, ready_memo.ok = day, Data.secondsIn(year) >= need
    end
    if not ready_memo.ok then return nil end
    return year, Store.get("wrapped_opened_" .. year) and true or false
end

function M.maybeNotify(now)
    if Store.get("wrapped_notify") == false or readerOpen() then return false end
    local d = os.date("*t", now or os.time())
    local year, key, again
    if d.month == 12 then
        year, key = d.year, "wrapped_shown_" .. d.year
    elseif d.month == 1 then
        year, key, again = d.year - 1, "wrapped_reminded_" .. (d.year - 1), true
        if Store.get("wrapped_opened_" .. year) or d.day > M.lastDay() then return false end
    else
        return false
    end
    if Store.get(key) or Store.get("wrapped_opened_" .. year) then return false end
    if Data.secondsIn(year) < 3600 then return false end
    Store.set(key, true)
    UIManager:show(Note:new{ year = year, again = again })
    return true
end

-- ---------------------------------------------------------------- copies

local function dur(secs)
    local m = math.floor((secs or 0) / 60 + 0.5)
    if m < 60 then return T(_("%1 min"), m) end
    local h = math.floor(m / 60)
    return m % 60 == 0 and T(_("%1 h"), h) or T(_("%1 h %2 min"), h, m % 60)
end

--- Books read as more than one copy, asked about one at a time. On its own
--- (manual = nil), only when a book has come into the statistics since the
--- last look (one tiny query), never over a book, and with nothing new to
--- ask once you've answered; from Settings, every such book.
function M.copies(manual)
    if readerOpen() then
        if manual then UIManager:show(InfoMessage:new{ text = _("Close the book first: its reading is being counted."), timeout = 3 }) end
        return false
    end
    local last
    if not manual then
        if Store.get("copies_later") == os.date("%Y-%m-%d") then return false end
        last = Data.lastBookId()
        if last <= (Store.get("copies_seen_id") or 0) then return false end
    end
    local no = Store.get("copies_no") or {}
    local groups = {}
    for _i, g in ipairs(Data.copies()) do
        if manual or not no[g.sig] then groups[#groups + 1] = g end
    end
    if #groups == 0 then
        if manual then UIManager:show(InfoMessage:new{ text = _("No book was read as more than one copy."), timeout = 3 }) end
        if last then Store.set("copies_seen_id", last) end
        return false
    end
    local i, card = 0
    local ask
    local function nextOne(msg)
        if card then UIManager:close(card) card = nil end
        if msg then UIManager:show(InfoMessage:new{ text = msg, timeout = 3 }) end
        UIManager:scheduleIn(msg and 1 or 0, ask)
    end
    local ROW, KEY = S(64), S(52)
    -- one copy: its title, its time, and a bar for its share of the reading
    local function copyRow(bb, b, x, y, w, most, picked)
        if picked ~= nil then
            Look.box(bb, x, y, w, ROW - S(10), { fill = picked and BLACK or nil, shadow = picked and 0 or Look.SHADOW_SMALL })
        end
        local pad = picked ~= nil and S(14) or 0
        local fg = picked and WHITE or nil
        local tw = w - 2 * pad - S(130)
        wrap(bb, b.title or "?", Look.serif(16), x + pad, y + S(6), tw, 1, S(26), fg)
        Look.label(bb, dur(b.secs), x + w - pad - S(130), y + S(4), S(130), S(26), 12, { align = "right", keep_case = true, color = fg })
        local bw = w - 2 * pad
        local by = y + S(38)
        bb:paintRect(x + pad, by, bw, S(6), picked and Look.GRAY or Look.LIGHT)
        bb:paintRect(x + pad, by, math.max(S(4), math.floor(bw * b.secs / math.max(1, most))), S(6), picked and WHITE or Look.INK)
    end
    ask = function()
        i = i + 1
        local g = groups[i]
        if not g then
            if last then Store.set("copies_seen_id", last) end
            return
        end
        local ids, total, most = {}, 0, 0
        for k, b in ipairs(g.books) do
            ids[k] = b.id
            total = total + b.secs
            most = math.max(most, b.secs)
        end
        local who = tostring(g.books[1].authors or ""):match("[^\n]*")
        local name = tostring(g.books[#g.books].title or "?"):gsub("%s*[:(%[].*", "")
        local n = #g.books
        local picking, picked = false, nil
        card = Note:new{
            cap = _("Reading statistics"), modal = true,
            ch = S(34) + S(22) + S(30) + S(56) + S(34) + n * ROW + S(84) + KEY + S(14) + KEY + S(30),
            draw = function(self, bb, x, y, w)
                local c = self.card
                Look.label(bb, picking and _("Keep which copy's reading?") or T(_("One book, %1 copies?"), n), x, y, w, S(22), 12, {})
                y = y + S(30)
                local _bw, h1 = big(bb, name, x, y, 30, nil, w)
                y = y + h1 + S(4)
                wrap(bb, who, serifI(16), x, y, w, 1, S(26))
                y = y + S(40)
                for k, b in ipairs(g.books) do
                    local state = nil
                    if picking then state = picked == k end
                    copyRow(bb, b, x, y, w - Look.SHADOW_SMALL, most, state)
                    if picking then
                        table.insert(self.hits, { rect = Geom:new{ x = x, y = y, w = w, h = ROW - S(10) },
                            fn = function() picked = k self:redraw() end })
                    end
                    y = y + ROW
                end
                y = y + S(6)
                local note = picking
                    and (picked and T(_("The other copies' %1 is deleted. This can't be undone."), dur(total - g.books[picked].secs))
                        or _("Tap the copy whose reading stays."))
                    or _("KOReader counts each file as its own book. Merged, Insights and Wrapped count them as one.")
                wrap(bb, note, serifI(15), x, y, w, 2, S(24))
                local ky = c.y + c.h - S(30) - KEY - S(14) - KEY
                local gap = S(12)
                local full = w - Look.SHADOW_SMALL
                local function key(label, kx, kw, kyy, opts, fn)
                    local r = Look.button(bb, kx, kyy, kw, KEY, label, opts)
                    if fn and (not opts or opts.enabled ~= false) then table.insert(self.hits, { rect = r, fn = fn }) end
                end
                if picking then
                    key(_("Delete the others"), x, full, ky, { size = 13, on = picked ~= nil, enabled = picked ~= nil }, function()
                        local b = g.books[picked]
                        nextOne(Data.joinCopies(b.id, ids, true) and T(_("Kept: %1."), b.title or "?") or _("The statistics couldn't be changed."))
                    end)
                    key(_("Back"), x, full, ky + KEY + S(14), { size = 13 }, function() picking, picked = false, nil self:redraw() end)
                    return
                end
                key(_("Merge their reading") .. " ›", x, full, ky, { size = 13, on = true }, function()
                    nextOne(Data.joinCopies(g.books[1].id, ids, false) and T(_("One book now: %1 read."), dur(total)) or _("The statistics couldn't be changed."))
                end)
                local kw = math.floor((full - 2 * gap) / 3)
                local ky2 = ky + KEY + S(14)
                key(_("Keep one…"), x, kw, ky2, { size = 12 }, function() picking = true self:redraw() end)
                key(_("Not the same"), x + kw + gap, kw, ky2, { size = 12 }, function()
                    no[g.sig] = true
                    Store.set("copies_no", no)
                    nextOne()
                end)
                key(manual and _("Skip") or _("Later"), x + 2 * (kw + gap), full - 2 * (kw + gap), ky2, { size = 12 }, function()
                    if manual then return nextOne() end
                    Store.set("copies_later", os.date("%Y-%m-%d"))
                    UIManager:close(card) card = nil
                end)
            end,
        }
        UIManager:show(card)
    end
    ask()
    return true
end

-- ---------------------------------------------------------------- Settings → Reading

function M.settingsItems()
    local this = os.date("*t").year
    local d = os.date("*t")
    local last = d.month == 1 and string.format("%04d-12", d.year - 1) or string.format("%04d-%02d", d.year, d.month - 1)
    return {
        {
            text = T(_("Wrapped: this year so far (%1)"), this),
            callback = function() M.open(this) end,
        },
        {
            text = T(_("Wrapped: last year (%1)"), this - 1),
            enabled_func = function() return Data.secondsIn(this - 1) >= 600 end,
            callback = function() M.open(this - 1) end,
        },
        {
            text = _("Tell me in December"),
            description = _("On home from 1 December, once: your year is ready. If you haven't opened it by New Year, once more in January."),
            checked_func = function() return Store.get("wrapped_notify") ~= false end,
            callback = function() Store.set("wrapped_notify", Store.get("wrapped_notify") == false and true or false) end,
        },
        {
            text_func = function()
                local u = M.lastDay()
                return T(_("Wrapped key on home until: %1"), u == 0 and _("31 December") or T(_("%1 January"), u))
            end,
            description = _("Wrapped's banner at the top of the start menu comes on 1 December. Pick the last day it stays."),
            keep_menu_open = true,
            callback = function(touchmenu)
                local function show(v) return v == 0 and _("31 December") or T(_("%1 January"), v) end
                local original, dialog = M.lastDay(), nil
                local function set(v) Store.set("wrapped_until", v) if dialog then dialog:refresh() end end
                local function done(revert)
                    if revert then set(original) end
                    UIManager:close(dialog)
                    if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end
                end
                dialog = require("lib/bookshelf_page_dialog").show{
                    title = function() return _("Wrapped key until") .. ": " .. show(M.lastDay()) end,
                    page = function() return { blocks = {
                        { type = "slider", value = M.lastDay(), min = 0, max = 10, step = 1, default = 1,
                          format = show, on_change = set, no_value = true },
                    } } end,
                    at_bottom = true,
                    on_tap_outside = function() done(false) end,
                    footer = {
                        { text = _("Cancel"), callback = function() done(true) end },
                        { text = _("Default"), enabled_func = function() return M.lastDay() ~= 1 end, callback = function() set(1) end },
                        { text = _("Done"), primary = true, callback = function() done(false) end },
                    },
                    on_close = function() if touchmenu and touchmenu.updateItems then touchmenu:updateItems() end end,
                }
            end,
        },
        {
            text = T(_("Recap: last month (%1)"), periodOf(last)),
            enabled_func = function() return Data.secondsIn(last) >= 600 end,
            callback = function() M.open(last) end,
        },
        {
            text = _("Monthly recap on home"),
            description = _("The first ten days of each month (outside Wrapped's days): a key at the end of home's shelf tabs with last month in books, as Wrapped does for the year."),
            checked_func = function() return Store.get("recap_on") ~= false end,
            callback = function() Store.set("recap_on", Store.get("recap_on") == false and true or false) end,
        },
        {
            text = _("Books read as more than one copy"),
            description = _("Another edition or a better file of the same book counts as a new book. Merge their reading, or keep one copy's. You're asked on its own when it happens."),
            callback = function() M.copies(true) end,
        },
    }
end

return M
