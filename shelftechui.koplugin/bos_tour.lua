--[[
Guides: how to get around ShelfTechUI, and each new feature, a step at a
time over the screen itself. The screen goes dark but for what a step is
about, outlined; a card says what it does, with a slim black ribbon on it
("GUIDE · 2 / 9"). A tap anywhere: the next step; a swipe right: the one
before; Skip ends it.

Each guide asks first, once, where it belongs (home, or a book): a card
"Show me" / "Not now". Either way it isn't asked again; Settings → System →
Guides runs any of them again. A new feature ships with a guide here
(M.GUIDES; its steps point at the real thing).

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
end

-- where the step points, now (nil: nothing, the card in the middle)
function Tour:target()
    local st = self.steps[self.i]
    local ok, r = pcall(function() return st.at and st.at() end)
    if ok and r and r.w and r.w > 0 and r.h > 0 and r.x then return r end
end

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
    local rib, foot = S(30), S(56)
    local ch = S(16) + rib + S(14) + th + S(10) + bh + S(14) + foot
    local cy
    if not r then cy = math.floor((H - ch) / 2)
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
    -- Skip · Back · Next (Done)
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
    self.next_rect = Look.button(bb, cx + cw - S(22) - bw, fy, bw, bh2, last and _("Done") or _("Next ›"),
        { on = true, size = 11, keep_case = true }) or Geom:new{ x = cx + cw - S(22) - bw, y = fy, w = bw, h = bh2 }
    self.skip_rect = nil
    if not last then
        self.skip_rect = Geom:new{ x = cx + S(12), y = fy, w = S(110), h = bh2 }
        Look.label(bb, _("Skip"), cx + S(22), fy, S(100), bh2, 11, { keep_case = true, color = Look.GRAY })
    end
    self.back_rect = nil
    if self.i > 1 then
        self.back_rect = Geom:new{ x = cx + cw - S(22) - bw - S(130), y = fy, w = S(120), h = bh2 }
        Look.label(bb, _("‹ Back"), self.back_rect.x, fy, self.back_rect.w, bh2, 11, { keep_case = true, align = "center" })
    end
end

local function inside(p, r) return r and p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h end

function Tour:go(i)
    if i < 1 then return end
    if i > #self.steps then return self:finish() end
    self.i = i
    UIManager:setDirty("all", "ui")
end

function Tour:finish()
    UIManager:close(self)
    UIManager:setDirty(nil, "full")
    if self.done then self.done() end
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
    self:go(self.i + 1)
    return true
end

function Tour:onSwipeTour(_, ges)
    if self.prompt then return true end
    if ges.direction == "east" then self:go(self.i - 1)
    elseif ges.direction == "west" then self:go(self.i + 1) end
    return true
end

function Tour:onHoldTour() return true end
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

local HOME = {
    { title = _("Welcome to ShelfTechUI"),
      text = _("A quick tour of how to get around. Tap anywhere for the next step, swipe right to go back.") },
    { title = _("Your shelves"),
      text = _("The tabs along the bottom are your shelves. Tap one to switch to it."),
      at = function() local bw = home() local cb = bw and bw._chip_bar return cb and cb.dimen end },
    { title = _("Hold a tab for its menu"),
      text = _("Add a tab after it, rearrange your tabs, edit one (its name, icon, and what it shows), or remove it."),
      at = function() local bw = home() return bw and chipRect(bw.chip) end },
    { title = _("Your books"),
      text = _("Tap a cover to read. Hold one for its card: details, collections, select more books, delete. Pinch to make covers bigger or smaller; swipe down to refresh."),
      at = function()
          local bw, bar = home(), require("bos_home").bar
          if not (bw and bw._dock_rect) then return end
          local top = bar and bar.dimen and bar.dimen.y and (bar.dimen.y + bar.dimen.h + S(8)) or S(80)
          return Geom:new{ x = S(12), y = top, w = Screen:getWidth() - S(24), h = bw._dock_rect.y - top - S(12) }
      end },
    { title = _("The start menu"),
      text = _("The newspaper opens the start menu: today's news, your apps and plugins, your profile and friends, Wrapped, and power."),
      at = function() local bw = home() return bw and bw._burger_dimen and bw._burger_dimen.x and bw._burger_dimen end },
    { title = _("News"),
      text = _("In the start menu, tap a headline to read it. Hold one to pin it (kept when news is deleted) or delete it. Swipe left or right for more."),
      at = function() local bw = home() return bw and bw._burger_dimen and bw._burger_dimen.x and bw._burger_dimen end },
    { title = _("The News tab"),
      text = _("Articles you've opened are kept here, each with its own front page as the cover, and left off your other shelves."),
      at = function() return chipRect("stui_news") end },
    { title = _("Wrapped"),
      text = _("Your year in books, at the bottom of the start menu from 1 December. The rest of the year it's last month's recap."),
      at = function() local bw = home() return bw and bw._burger_dimen and bw._burger_dimen.x and bw._burger_dimen end },
    { title = _("Search and settings"),
      text = _("The bar at the top: search your books, and the cog for Settings. Its keys are yours to choose (Settings → Home → Status bar)."),
      at = function() return barChip("settings") or (require("bos_home").bar and require("bos_home").bar.dimen) end },
    { title = _("Swipe down for your summary"),
      text = _("A swipe down from the top of home shows your reading summary. Open a book for a few tips there too."),
      at = function() return Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = S(70) } end },
}

local BOOK = {
    { title = _("Reading"),
      text = _("A few tips for reading. Tap anywhere for the next one."), },
    { title = _("The reading toolbar"),
      text = _("Tap the middle of the page for the toolbar: Home and Search, the book's card, a track to skim chapters, then Contents · Notebook · Pages and Glimpse · Pin · Stats."),
      at = function()
          local W, H = Screen:getWidth(), Screen:getHeight()
          return Geom:new{ x = math.floor(W / 4), y = math.floor(H / 3), w = math.floor(W / 2), h = math.floor(H / 3) }
      end },
    { title = _("Quick Settings"),
      text = _("Swipe down from the top of the page: light, warmth, Wi-Fi, night mode, rotation."),
      at = function() return Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = S(70) } end },
    { title = _("Select text"),
      text = _("Hold a word, then drag the handles. A bar comes up: Highlight · Note · Copy · Look up, and ⋯ for the rest."), },
    { title = _("The start menu, from a book"),
      text = _("The newspaper in the corner opens the start menu over your book: news, apps, Wrapped, and Close book."),
      at = function()
          local RB = require("lib/bookshelf_reader_buttons")
          return RB.showMenu() and RB.tapRect()
      end },
}

local NEWS = {
    { title = _("The news, in the start menu"),
      text = _("Tap the newspaper. Today's headlines from your sources are at the top: tap one to read it as a book, with a front page for its cover."),
      at = function() local bw = home() return bw and bw._burger_dimen and bw._burger_dimen.x and bw._burger_dimen end },
    { title = _("Pin or delete"),
      text = _("Hold a headline for its ribbon: Pin keeps it however the news is deleted, Delete removes it and its book. Swipe left or right for more headlines."),
      at = function() local bw = home() return bw and bw._burger_dimen and bw._burger_dimen.x and bw._burger_dimen end },
    { title = _("The News tab"),
      text = _("Articles you've opened are kept here, and left off your other shelves."),
      at = function() return chipRect("stui_news") end },
    { title = _("How often, and how long"),
      text = _("Settings → Home → News: your sources, how often to check for new items, and when old news deletes itself. ⟳ in the start menu always checks at once."),
      at = function() return barChip("settings") end },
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
