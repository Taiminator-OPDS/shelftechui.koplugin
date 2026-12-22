--[[
Guides: how to get around ShelfTechUI, and each new feature, as a tutorial
over the screen itself. The screen goes dark but for what a step is about,
outlined; a card with a slim black ribbon ("GUIDE · 2 / 9") says what to do.

A step with an action (act: a tap, a hold or a swipe, on the outlined part)
is tried for real: the guide steps aside, the gesture goes to what's under
it (the tab switches, the menu opens, your summary shows), and when that's
closed again the guide comes back at the next step. Another gesture gets a
nudge; "Skip step" goes on without it. A step without one: a tap anywhere.

Each guide asks first, once, where it belongs (home, or a book): "Show me" /
"Not now". Settings → System → Guides runs any of them again. A new feature
ships with a guide here (M.GUIDES).

  M.maybe(where)   on home or in a book: the first guide there not asked yet
  M.run(id)        a guide now (one for a book, with no book open: the next
                   book it opens)
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local Look = require("bos_look")
local Store = require("bos_settings_store")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen
local S = Look.S
local WHITE = Blitbuffer.COLOR_WHITE

local M = {}

-- (not covers_fullscreen: what's under it is painted fresh each step, and
-- the step darkens that, not the step before)
local Tour = InputContainer:extend{ name = "stui_tour" }

function Tour:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events = {
        TapTour = { GestureRange:new{ ges = "tap", range = self.dimen } },
        SwipeTour = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        HoldTour = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    self.i = 1
    -- (what's under it: home, or the book; an action's done when it's back on top)
    local stack = UIManager._window_stack
    self.base = stack[#stack] and stack[#stack].widget
end

local function act(self) local st = self.steps and self.steps[self.i] return not self.prompt and st and st.act end

-- where a step points, now (nil: nothing, the card in the middle)
function Tour:targetOf(i)
    local st = self.steps[i]
    local ok, r = pcall(function() return st and st.at and st.at() end)
    if ok and r and r.w and r.w > 0 and r.h > 0 and r.x then return r end
end
function Tour:target() return self:targetOf(self.i) end

function Tour:paintTo(bb)
    local W, H = self.dimen.w, self.dimen.h
    local st = self.steps[self.i]
    local r = self:target()
    -- the screen dark, but for the target, framed
    if r then
        local pad = S(6)
        local x0, y0 = math.max(0, r.x - pad), math.max(0, r.y - pad)
        local x1, y1 = math.min(W, r.x + r.w + pad), math.min(H, r.y + r.h + pad)
        bb:darkenRect(0, 0, W, y0, 0.55)
        bb:darkenRect(0, y1, W, H - y1, 0.55)
        bb:darkenRect(0, y0, x0, y1 - y0, 0.55)
        bb:darkenRect(x1, y0, W - x1, y1 - y0, 0.55)
        local t = math.max(3, S(4))
        for k = 0, t - 1 do bb:paintBorder(x0 - k, y0 - k, x1 - x0 + 2 * k, y1 - y0 + 2 * k, 1, Look.INK) end
        for k = t, t + S(2) do bb:paintBorder(x0 - k, y0 - k, x1 - x0 + 2 * k, y1 - y0 + 2 * k, 1, WHITE) end
    else
        bb:darkenRect(0, 0, W, H, 0.55)
    end
    if r and act(self) then M.hint(bb, r, act(self)) end
    -- the card: above the target or below it, whichever has room
    local cw = math.min(W - 2 * S(24), S(560))
    local cx = math.floor((W - cw) / 2)
    local Page = require("bos_page")
    local tface, bface = Look.text(13, true), Look.text(11)
    local inner = cw - 2 * S(22)
    local function measure(text, face)
        local TB = require("ui/widget/textboxwidget")
        local tb = TB:new{ text = text, face = face, width = inner, line_height = 0.2 }
        local h = tb:getSize().h
        tb:free()
        return h
    end
    local th, bh = measure(st.title, tface), measure(st.text, bface)
    local nudge = act(self) and self.nudge and _("Try it on the outlined part, or Skip step.")
    local nh = nudge and (measure(nudge, Look.text(10, false, true)) + S(8)) or 0
    local rib, foot = S(30), S(56)
    local ch = S(16) + rib + S(14) + th + S(10) + bh + nh + S(14) + foot
    local cy
    local a = act(self)
    if r and a and a.ges == "swipe" and a.dir == "south" then
        -- (under the arrow, which runs down past the outlined part)
        cy = math.min(H - ch - S(16), r.y + S(14) + S(150) + S(34) + S(28))
    elseif not r then cy = math.floor((H - ch) / 2)
    elseif r.y + r.h / 2 > H / 2 then cy = math.max(S(16), r.y - S(28) - ch)
    else cy = math.min(H - ch - S(16), r.y + r.h + S(28)) end
    local sh = Look.SHADOW
    bb:paintRect(cx + sh, cy + sh, cw, ch, Look.INK)
    bb:paintRect(cx, cy, cw, ch, WHITE)
    bb:paintBorder(cx, cy, cw, ch, math.max(2, S(2)), Look.INK)
    -- its ribbon: from the left edge in, notched at its end
    local rtext = (self.prompt and _("New") or T(_("Guide · %1 / %2"), self.i, #self.steps)):upper()
    local rw = Look.textWidth(rtext, 9, true) + S(44)
    local ry = cy + S(16)
    local nd = S(8)
    bb:paintRect(cx - S(10), ry, rw, rib, Look.INK)
    for yy = 0, rib - 1 do
        local cut = nd - math.floor(math.abs(yy - (rib - 1) / 2) * 2 * nd / rib)
        if cut > 0 then bb:paintRect(cx - S(10) + rw - cut, ry + yy, cut, 1, WHITE) end
    end
    for k = 0, S(10) - 1 do bb:paintRect(cx - k - 1, ry + rib + k, k + 1, 1, Look.INK) end
    Look.label(bb, rtext, cx + S(22), ry, rw - S(44), rib, 9, { color = WHITE, keep_case = true, bold = true })
    local y = ry + rib + S(14)
    Page.wrap(bb, st.title, tface, cx + S(22), y, inner)
    y = y + th + S(10)
    Page.wrap(bb, st.text, bface, cx + S(22), y, inner)
    if nudge then Page.wrap(bb, nudge, Look.text(10, false, true), cx + S(22), y + bh + S(8), inner, nil, nil, Look.GRAY) end
    self.card_rect = Geom:new{ x = cx, y = cy, w = cw, h = ch }
    -- Skip · Back · Next (Done; Skip step, on a step with an action)
    local fy = cy + ch - foot + S(6)
    local bw, bh2 = S(128), S(42)
    local last = self.i == #self.steps
    if self.prompt then
        self.next_rect = Look.button(bb, cx + cw - S(22) - bw, fy, bw, bh2, _("Show me"),
            { on = true, size = 11, keep_case = true }) or Geom:new{ x = cx + cw - S(22) - bw, y = fy, w = bw, h = bh2 }
        self.skip_rect = Geom:new{ x = cx + S(12), y = fy, w = S(150), h = bh2 }
        Look.label(bb, _("Not now"), cx + S(22), fy, S(140), bh2, 11, { keep_case = true, color = Look.GRAY })
        self.back_rect = nil
        return
    end
    local doing = act(self)
    if doing then bw = math.max(bw, Look.textWidth(_("Skip step"), 11, true) + S(36)) end
    self.next_rect = Look.button(bb, cx + cw - S(22) - bw, fy, bw, bh2,
        doing and _("Skip step") or (last and _("Done") or _("Next ›")),
        { on = not doing, size = 11, keep_case = true }) or Geom:new{ x = cx + cw - S(22) - bw, y = fy, w = bw, h = bh2 }
    self.skip_rect = nil
    if not last then
        self.skip_rect = Geom:new{ x = cx + S(12), y = fy, w = S(150), h = bh2 }
        Look.label(bb, _("End guide"), cx + S(22), fy, S(140), bh2, 11, { keep_case = true, color = Look.GRAY })
    end
    self.back_rect = nil
    if self.i > 1 then
        self.back_rect = Geom:new{ x = cx + cw - S(22) - bw - S(120), y = fy, w = S(110), h = bh2 }
        Look.label(bb, _("‹ Back"), self.back_rect.x, fy, self.back_rect.w, bh2, 11, { keep_case = true, align = "center" })
    end
end

local function inside(p, r) return r and p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h end

function Tour:go(i)
    if i < 1 then return end
    -- (a step to try on something that isn't on screen, the newspaper
    -- switched off, say: passed over, the way it was going)
    local dir = i < self.i and -1 or 1
    while self.steps[i] and self.steps[i].act and not self:targetOf(i) do i = i + dir end
    if i < 1 then return end
    if i > #self.steps then return self:finish() end
    self.i, self.nudge = i, nil
    UIManager:setDirty("all", "ui")
end

function Tour:finish()
    self.ended = true
    UIManager:close(self)
    UIManager:setDirty(nil, "full")
    if self.done then self.done() end
end

--- The step's gesture, for real: the guide steps aside, the gesture goes
--- to what's under it, and the guide comes back once that's done. A step
--- that opens something (want = "open") comes back when it's closed again,
--- or the same step if nothing opened; else after a moment.
function Tour:passThrough(ges)
    local a = act(self)
    UIManager:close(self)
    self.hidden = true
    UIManager:sendEvent(require("ui/event"):new("Gesture", ges))
    local base, opened, waited = self.base, false, 0
    local function check()
        if self.ended then return end
        local stack = UIManager._window_stack
        local top = stack[#stack] and stack[#stack].widget
        if top ~= base then opened = true end
        waited = waited + 1
        local back = top == base and (opened or (a.want ~= "open" and waited >= 3) or waited >= 5)
        if not back then return UIManager:scheduleIn(0.4, check) end
        self.hidden = false
        UIManager:show(self)
        if a.want == "open" and not opened then
            self.nudge = true
            UIManager:setDirty("all", "ui")
        else self:go(self.i + 1) end
    end
    UIManager:scheduleIn(0.5, check)
    return true
end

-- the gesture this step asks for, on the outlined part?
function Tour:matches(kind, ges)
    local a = act(self)
    if not a or a.ges ~= kind then return false end
    if kind == "swipe" and a.dir and ges.direction ~= a.dir then return false end
    local r = self:target()
    return r ~= nil and inside(ges.pos, r)
end

function Tour:wrong()
    if not self.nudge then self.nudge = true UIManager:setDirty("all", "ui") end
    return true
end

function Tour:onTapTour(_, ges)
    if self.prompt then
        -- (asking: Show me starts the guide, Not now ends it; elsewhere, nothing)
        if inside(ges.pos, self.next_rect) then
            self.prompt, self.steps, self.i = nil, self.guide.steps, 1
            UIManager:setDirty("all", "ui")
        elseif inside(ges.pos, self.skip_rect) then self:finish() end
        return true
    end
    if inside(ges.pos, self.skip_rect) then return self:finish() or true end
    if inside(ges.pos, self.back_rect) then self:go(self.i - 1) return true end
    if inside(ges.pos, self.next_rect) then self:go(self.i + 1) return true end
    if self:matches("tap", ges) then return self:passThrough(ges) end
    if act(self) then return self:wrong() end
    if not inside(ges.pos, self.card_rect) then self:go(self.i + 1) end
    return true
end

function Tour:onSwipeTour(_, ges)
    if self.prompt then return true end
    if self:matches("swipe", ges) then return self:passThrough(ges) end
    if act(self) then return self:wrong() end
    if ges.direction == "east" then self:go(self.i - 1)
    elseif ges.direction == "west" then self:go(self.i + 1) end
    return true
end

function Tour:onHoldTour(_, ges)
    if self:matches("hold", ges) then return self:passThrough(ges) end
    if act(self) then return self:wrong() end
    return true
end

--- What to do, drawn on the outlined part: a ring for a tap, two for a
--- hold, an arrow for a swipe; white with a black edge, on light or dark.
function M.hint(bb, r, a)
    local cx, cy = r.x + math.floor(r.w / 2), r.y + math.floor(r.h / 2)
    local function ring(rad, t)
        bb:paintCircle(cx, cy, rad + S(2), Look.INK, t + S(4))
        bb:paintCircle(cx, cy, rad, WHITE, t)
    end
    if a.ges == "tap" then
        ring(S(22), S(5))
        bb:paintCircle(cx, cy, S(7), Look.INK)
    elseif a.ges == "hold" then
        ring(S(30), S(4))
        ring(S(16), S(4))
        bb:paintCircle(cx, cy, S(6), Look.INK)
    elseif a.ges == "swipe" then
        -- (from the start of the part, the way to swipe, past its edge)
        local len, t = S(150), S(10)
        local dx = (a.dir == "east" and 1) or (a.dir == "west" and -1) or 0
        local dy = (a.dir == "south" and 1) or (a.dir == "north" and -1) or 0
        local sx = dx ~= 0 and (cx - dx * math.floor(len / 2)) or cx
        local sy = dy ~= 0 and (dy > 0 and r.y + S(14) or r.y + r.h - S(14)) or cy
        local function seg(c, w)
            if dy ~= 0 then bb:paintRect(sx - math.floor(w / 2), math.min(sy, sy + dy * len), w, len, c)
            else bb:paintRect(math.min(sx, sx + dx * len), sy - math.floor(w / 2), len, w, c) end
        end
        seg(Look.INK, t + S(6))
        seg(WHITE, t)
        -- the head: a filled triangle at the end
        local ex, ey = sx + dx * len, sy + dy * len
        local hl, hw = S(34), S(30)
        for k = 0, hl do
            local half = math.floor(hw * (hl - k) / hl)
            if dy ~= 0 then
                local yy = ey + dy * k
                bb:paintRect(ex - half - S(3), yy, 2 * half + S(6), 1, Look.INK)
                if half > S(3) then bb:paintRect(ex - half + S(3), yy, 2 * half - S(6), 1, WHITE) end
            else
                local xx = ex + dx * k
                bb:paintRect(xx, ey - half - S(3), 1, 2 * half + S(6), Look.INK)
                if half > S(3) then bb:paintRect(xx, ey - half + S(3), 1, 2 * half - S(6), WHITE) end
            end
        end
    end
end
function Tour:onClose() self:finish() return true end

-- ------------------------------------------------------------------ the steps

local function home() return require("bos_shelf").shelfWidget() end
local function barChip(id)
    local bar = require("bos_home").bar
    for _i, c in ipairs(bar and bar.chips or {}) do if c.id == id and c._rect then return c._rect end end
end
local function chipRect(key)
    local bw = home()
    local cb = bw and bw._chip_bar
    local d = cb and cb._chip_dimens and cb._chip_dimens[key]
    if d and cb.dimen and cb.dimen.x then return Geom:new{ x = cb.dimen.x + d.x, y = cb.dimen.y, w = d.w, h = cb.dimen.h } end
end

local function newsKey() local bw = home() return bw and bw._burger_dimen and bw._burger_dimen.x and bw._burger_dimen end
local function tabs() local bw = home() local cb = bw and bw._chip_bar return cb and cb.dimen end
local function topBand() return Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = S(70) } end
local function books()
    local bw, bar = home(), require("bos_home").bar
    if not (bw and bw._dock_rect) then return end
    local top = bar and bar.dimen and bar.dimen.y and (bar.dimen.y + bar.dimen.h + S(8)) or S(80)
    return Geom:new{ x = S(12), y = top, w = Screen:getWidth() - S(24), h = bw._dock_rect.y - top - S(12) }
end

-- (act: the gesture to try; want "open": it opens something, and the guide
-- comes back when that's closed)
local HOME = {
    { title = _("Welcome to ShelfTechUI"),
      text = _("A quick tutorial: you'll try each thing for real. Tap anywhere to start.") },
    { title = _("Tap a tab"),
      text = _("The tabs along the bottom are your shelves. Tap one to switch to it."),
      at = tabs, act = { ges = "tap" } },
    { title = _("Hold a tab"),
      text = _("Holding a tab gives its menu: add a tab, rearrange them, edit one, or remove it. Close the menu to carry on."),
      at = function() local bw = home() return bw and chipRect(bw.chip) end, act = { ges = "hold", want = "open" } },
    { title = _("Hold a book"),
      text = _("Holding a cover gives its card: details, collections, select more books, delete. Close the card to carry on. (A tap opens the book.)"),
      at = books, act = { ges = "hold", want = "open" } },
    { title = _("Tap the newspaper"),
      text = _("It opens the start menu: today's news, your apps, your profile and friends, Wrapped, and power. Hold a headline there to pin or delete it. Close it to carry on."),
      at = newsKey, act = { ges = "tap", want = "open" } },
    { title = _("The News tab"),
      text = _("Articles you've opened are kept here, each with its own front page as the cover, and left off your other shelves."),
      at = function() return chipRect("stui_news") end },
    { title = _("Swipe down from the top"),
      text = _("Your reading summary: what you're reading, your figures, words to review. Close it to carry on."),
      at = topBand, act = { ges = "swipe", dir = "south", want = "open" } },
    { title = _("Tap the cog"),
      text = _("Settings, in sections. The bar's keys are yours to choose (Settings → Home → Status bar). Close Settings to carry on."),
      at = function() return barChip("settings") end, act = { ges = "tap", want = "open" } },
    { title = _("That's it"),
      text = _("Open a book for a few reading tips. Settings → System → Guides runs any guide again.") },
}

local BOOK = {
    { title = _("Reading"),
      text = _("A few things to try while you read. Tap anywhere to start.") },
    { title = _("Tap the middle of the page"),
      text = _("The reading toolbar: Home and Search, the book's card, a track to skim chapters, Contents · Notebook · Pages. Close it to carry on."),
      at = function()
          local W, H = Screen:getWidth(), Screen:getHeight()
          return Geom:new{ x = math.floor(W / 3), y = math.floor(H / 3), w = math.floor(W / 3), h = math.floor(H / 3) }
      end, act = { ges = "tap", want = "open" } },
    { title = _("Swipe down from the top"),
      text = _("Quick Settings: light, warmth, Wi-Fi, night mode, rotation. Close it to carry on."),
      at = topBand, act = { ges = "swipe", dir = "south", want = "open" } },
    { title = _("Hold a word"),
      text = _("Its meaning, from your dictionaries. To highlight, note or copy, hold and drag over more words: a bar comes up with Highlight · Note · Copy · Look up. Close the dictionary to carry on."),
      at = function()
          local W, H = Screen:getWidth(), Screen:getHeight()
          return Geom:new{ x = S(30), y = math.floor(H * 0.25), w = W - S(60), h = math.floor(H * 0.4) }
      end, act = { ges = "hold", want = "open" } },
    { title = _("Tap the newspaper"),
      text = _("The start menu, over your book: news, apps, Wrapped, and Close book. Close it to carry on."),
      at = function()
          local RB = require("lib/bookshelf_reader_buttons")
          return RB.showMenu() and RB.tapRect()
      end, act = { ges = "tap", want = "open" } },
    { title = _("Happy reading"),
      text = _("Settings → System → Guides runs this again.") },
}

local NEWS = {
    { title = _("Tap the newspaper"),
      text = _("The start menu opens on today's headlines from your sources: tap one to read it as a book, with a front page for its cover. Hold one to pin or delete it; swipe left or right for more. Close it to carry on."),
      at = newsKey, act = { ges = "tap", want = "open" } },
    { title = _("Tap the News tab"),
      text = _("Articles you've opened are kept here, and left off your other shelves."),
      at = function() return chipRect("stui_news") end, act = { ges = "tap" } },
    { title = _("How often, and how long"),
      text = _("Settings → Home → News: your sources, how often to check for new items, and when old news deletes itself. ⟳ in the start menu always checks at once.") },
}

--- Every guide, where it's asked, and what it says when it asks. covered:
--- a guide whose steps already teach this one (answered, this one is too).
M.GUIDES = {
    { id = "home", name = _("Getting around"), where = "home", steps = HOME,
      ask = _("A quick guide to getting around: your shelves and tabs, books, the start menu, news and settings.") },
    { id = "book", name = _("Reading"), where = "book", steps = BOOK,
      ask = _("A few tips for reading: the toolbar, Quick Settings, selecting text, the start menu.") },
    { id = "news", name = _("News"), where = "home", steps = NEWS, covered = "home",
      ask = _("News: headlines in the start menu, pin or delete them, and a News tab for what you've read.") },
}

local function guide(id) for _i, g in ipairs(M.GUIDES) do if g.id == id then return g end end end
local function asked(g) return Store.get("guide_" .. g.id) end

local function show(g, prompt)
    local t = Tour:new{ guide = g, prompt = prompt, steps = prompt and { { title = g.name, text = g.ask } } or g.steps,
        done = function()
            Store.set("guide_" .. g.id, true)
            for _i, o in ipairs(M.GUIDES) do if o.covered == g.id then Store.set("guide_" .. o.id, true) end end
        end }
    UIManager:show(t, "full")
    return t
end

--- On home or in a book: the first guide there not asked yet, asked (or,
--- one run from Settings for the next book, shown).
function M.maybe(where)
    if where == "book" and Store.get("guide_next_book") then
        Store.set("guide_next_book", nil)
        return show(guide("book"))
    end
    if where == "home" then
        local bw = home()
        local stack = UIManager._window_stack
        if not (bw and stack[#stack] and stack[#stack].widget == bw) then return end
    end
    for _i, g in ipairs(M.GUIDES) do
        if g.where == where and not asked(g) then return show(g, true) end
    end
end

--- Settings → System → Guides: one now. Home's over home (what's over it
--- closed first); a book's in the book, or with no book open, the next one.
function M.run(id)
    local g = guide(id)
    if not g then return end
    local reading = require("apps/reader/readerui").instance
    if g.where == "book" and not (reading and reading.document) then
        Store.set("guide_next_book", true)
        UIManager:show(require("ui/widget/notification"):new{ text = _("It'll show in the next book you open") })
        return
    end
    UIManager:nextTick(function()
        if g.where == "home" then
            local bw = home()
            local stack = UIManager._window_stack
            while bw and stack[#stack] and stack[#stack].widget ~= bw do UIManager:close(stack[#stack].widget) end
        else
            local stack = UIManager._window_stack
            while stack[#stack] and stack[#stack].widget ~= reading do UIManager:close(stack[#stack].widget) end
        end
        show(g)
    end)
end

return M
