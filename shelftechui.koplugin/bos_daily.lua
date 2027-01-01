--[[
Daily things for home (Aleph ideas B7, B8, B9):

  wordOfDay()      a word you looked up (KOReader's Vocabulary builder), a new
                   one each day: { word, context, book }
  showWord(w)      the word in a sheet, with its sentence and LOOK UP
  installSleepQuote()  the quote of the day on KOReader's sleep screen
                   (Store "sleep_quote"): a card under the cover picture, or
                   alone on white when the sleep screen shows nothing
  xrayActions()    X-Ray's actions (xray.koplugin), when it's installed: for
                   the Quick Settings tiles
--]]

local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("gettext")

local Look = require("bos_look")
local Page = require("bos_page")
local Screen = Device.screen
local BLACK, WHITE = Look.BLACK, Look.WHITE
local S = Look.S

local M = {}

-- ---------------------------------------------------------------- a sheet

--- A retro sheet over the lower part of the screen. spec: caption, title,
--- body (italic serif), note, sub, buttons = { { text, callback, dark, stay } }
--- (stay: the sheet stays open), dim (what's behind it grayed, so the sheet
--- stands alone), on_close (run once it's gone, after a button's callback),
--- progress = fn() -> fraction (0..1, or nil: not known), text: a bar under
--- the title, redrawn every half second (not known: a block sweeping
--- across), modal (a tap outside does nothing; × runs close instead, when
--- given). Returns the sheet.
local function sheet(spec)
    local Sheet = InputContainer:extend{ name = "stui_daily_sheet" }
    local W, H = Screen:getWidth(), Screen:getHeight()
    local w = W - 2 * S(14) - Look.SHADOW
    function Sheet:init()
        self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
        self.ges_events = { SheetTap = { GestureRange:new{ ges = "tap", range = self.dimen } } }
        if Device:hasKeys() then self.key_events = { Close = { { Device.input.group.Back } } } end
        -- measure
        local iw = w - 2 * S(16)
        local h = S(30) + S(14)
        if spec.title then h = h + Page.wrap(nil, spec.title, Page.serif(17, true), 0, 0, iw, 2, S(26)) + S(8) end
        if spec.body then h = h + Page.wrap(nil, spec.body, Page.serif(15, false, true), 0, 0, iw, 14, S(24)) + S(10) end
        if spec.note then h = h + Page.wrap(nil, spec.note, Page.serif(14), 0, 0, iw - S(70), 5, S(22)) + S(26) end
        if spec.sub then h = h + S(24) end
        if spec.progress then h = h + S(22) + S(32) end
        h = h + S(16) + S(40) + S(16)
        self.h = math.min(h, H - S(60))
        self.rect = Geom:new{ x = S(14), y = H - self.h - S(14) - Look.SHADOW, w = w, h = self.h }
    end
    function Sheet:paintTo(bb)
        local r = self.rect
        self.hits = {}
        -- (once, when the whole screen is drawn: a bar's redraw grays nothing
        -- again, or the screen would go black)
        if spec.dim and not self.ticking then bb:darkenRect(0, 0, W, H, 0.45) end
        self.ticking = nil
        Look.box(bb, r.x, r.y, r.w, r.h, { shadow = Look.SHADOW })
        local strip = S(30)
        Look.stripes(bb, r.x + Look.LINE, r.y + Look.LINE + S(3), r.w - 2 * Look.LINE, strip - S(6))
        bb:paintRect(r.x, r.y + strip, r.w, Look.LINE, BLACK)
        local cap = require("bos_look").case(tostring(spec.caption or ""))
        local cw = Look.textWidth(cap, 10) + S(16)
        Look.box(bb, r.x + S(10), r.y + S(4), cw, strip - S(8))
        Look.label(bb, cap, r.x + S(10), r.y + S(4), cw, strip - S(8), 10, { align = "center" })
        Look.box(bb, r.x + r.w - S(40), r.y + S(4), S(30), strip - S(8))
        Look.label(bb, "\u{00D7}", r.x + r.w - S(40), r.y + S(4), S(30), strip - S(8), 13, { align = "center" })
        self.close_rect = Geom:new{ x = r.x + r.w - S(54), y = r.y, w = S(54), h = strip + S(8) }
        local x, y = r.x + S(16), r.y + strip + S(14)
        local iw = r.w - 2 * S(16)
        local foot = r.y + r.h - S(16) - S(40)
        if spec.title then y = y + Page.wrap(bb, spec.title, Page.serif(17, true), x, y, iw, 2, S(26)) + S(8) end
        if spec.body then
            local lines = math.max(2, math.floor((foot - y - (spec.note and S(70) or 0) - (spec.sub and S(30) or 0)) / S(24)))
            local h = Page.wrap(bb, spec.body, Page.serif(15, false, true), x + S(10), y, iw - S(10), lines, S(24))
            bb:paintRect(x, y + S(2), Look.LINE, h - S(4), BLACK)
            y = y + h + S(10)
        end
        if spec.note then
            local nh = Page.wrap(nil, spec.note, Page.serif(14), 0, 0, iw - S(70), 3, S(22)) + S(12)
            Look.box(bb, x, y, iw, nh)
            Look.label(bb, _("Note"), x + S(8), y + S(6), S(56), S(18), 9)
            Page.wrap(bb, spec.note, Page.serif(14), x + S(64), y + S(6), iw - S(70), 3, S(22))
            y = y + nh + S(10)
        end
        if spec.sub then Look.label(bb, spec.sub, x, y, iw, S(20), 10, { color = Look.GRAY }) y = y + S(24) end
        if spec.progress then
            -- (an outlined track; known: filled that far; not known: a block
            -- sweeping across, a step each redraw)
            local frac, text = spec.progress()
            local bh = S(22)
            self.bar_rect = Geom:new{ x = x - S(2), y = y + S(4) - S(2), w = iw + S(4), h = bh + S(32) }
            bb:paintRect(x, y + S(4), iw, bh, WHITE)
            Look.box(bb, x, y + S(4), iw, bh)
            -- (the fill inset evenly, its corners the track's)
            local pad = Look.LINE + S(3)
            local inner, ih = iw - 2 * pad, bh - 2 * pad
            local fx, fy = x + pad, y + S(4) + pad
            if frac then
                local fw = math.floor(inner * math.max(0, math.min(1, frac)))
                if fw >= ih then Look.box(bb, fx, fy, fw, ih, { border = 0, fill = BLACK }) end
            else
                self.sweep = ((self.sweep or -1) + 1) % 5
                local seg = math.floor(inner / 4)
                Look.box(bb, fx + math.floor((inner - seg) * self.sweep / 4), fy, seg, ih, { border = 0, fill = BLACK })
            end
            if text then Look.label(bb, text, x, y + bh + S(8), iw, S(20), 10, { keep_case = true }) end
        end
        local bx = x
        for _i, b in ipairs(spec.buttons or {}) do
            local bw = Look.textWidth(require("bos_look").case(b.text), 11) + S(24)
            local rr = Look.button(bb, bx, foot, bw, S(40), b.text, { on = b.dark, size = 11 })
            table.insert(self.hits, { rect = rr, fn = b.callback, stay = b.stay })
            bx = bx + bw + S(14)
        end
    end
    function Sheet:onSheetTap(_, ges)
        if Page.inside(ges.pos, self.close_rect) and spec.close then spec.close() return true end
        if Page.inside(ges.pos, self.close_rect) or (not spec.modal and not Page.inside(ges.pos, self.rect)) then
            UIManager:close(self)
            return true
        end
        for _i, h in ipairs(self.hits or {}) do
            if Page.inside(ges.pos, h.rect) then
                if h.stay then pcall(h.fn) return true end
                self.action = h.fn
                UIManager:close(self)
                return true
            end
        end
        return true
    end
    function Sheet:onClose()
        if spec.close then spec.close() else UIManager:close(self) end
        return true
    end
    function Sheet:region()
        if spec.dim then return Geom:new{ x = 0, y = 0, w = W, h = H } end
        return Geom:new{ x = 0, y = self.rect.y - S(4), w = W, h = H - self.rect.y + S(4) }
    end
    function Sheet:onShow()
        UIManager:setDirty(self, "ui", self:region())
        if spec.progress then
            self.tick = function()
                if self.bar_rect then self.ticking = true UIManager:setDirty(self, "ui", self.bar_rect) end
                UIManager:scheduleIn(0.5, self.tick)
            end
            UIManager:scheduleIn(0.5, self.tick)
        end
        return true
    end
    function Sheet:onCloseWidget()
        if self.tick then UIManager:unschedule(self.tick) end
        UIManager:setDirty(nil, "ui", self:region())
        local fn = self.action
        UIManager:nextTick(function()
            if fn then
                local ok, err = pcall(fn)
                if not ok then logger.warn("ShelfTechUI: sheet action failed:", err) end
            end
            if spec.on_close then pcall(spec.on_close) end
        end)
    end
    local it = Sheet:new{}
    UIManager:show(it)
    return it
end
M.sheet = sheet

-- ---------------------------------------------------------------- B7: the highlight of the day

--- The quote on the sleep screen: KOReader's own screen, with a card added
--- to it as it goes up (under a cover or a picture; on white, alone, when
--- it shows nothing). Other kinds of sleep screen (book status, progress)
--- are left alone.
function M.installSleepQuote()
    local Screensaver = require("ui/screensaver")
    if Screensaver._stui_quote then return end
    Screensaver._stui_quote = true
    local orig = Screensaver.show
    Screensaver.show = function(self, ...)
        local Store = require("bos_settings_store")
        local kind = self.screensaver_type
        if not Store.get("sleep_quote") or (self.prefix or "") ~= ""
            or not (kind == "cover" or kind == "random_image" or kind == "disable") then
            return orig(self, ...)
        end
        local Quotes = require("lib/bookshelf_quotes")
        Quotes.opened = (Quotes.opened or 0) + 1
        local ok, q = pcall(Quotes.ofTheDay)
        if not ok or not q or not q.text then return orig(self, ...) end
        -- the quote instead of KOReader's sleep message ("Sleeping"): no
        -- message under a cover; with nothing to show, the message's screen,
        -- its content swapped for the quote
        local alone = kind == "disable"
        local had_msg = self.show_message
        self.show_message = alone
        local ui_show = UIManager.show
        UIManager.show = function(um, w, ...)
            if w and w == self.screensaver_widget and w[1] then
                local okC, card = pcall(M.sleepCard, q)
                if okC and card then
                    local W, H = Screen:getWidth(), Screen:getHeight()
                    local Container = require(alone and "ui/widget/container/centercontainer"
                        or "ui/widget/container/bottomcontainer")
                    local placed = Container:new{ dimen = Geom:new{ w = W, h = alone and H or H - S(70) }, card }
                    if alone then
                        w[1][1] = placed
                        w[1].background = WHITE
                        w.covers_fullscreen = true
                    else
                        w[1][1] = require("ui/widget/overlapgroup"):new{
                            dimen = Geom:new{ w = W, h = H }, w[1][1], placed }
                    end
                end
            end
            return ui_show(um, w, ...)
        end
        local res = { pcall(orig, self, ...) }
        UIManager.show = ui_show
        self.show_message = had_msg
        if not res[1] then error(res[2]) end
        return unpack(res, 2)
    end
end

--- The sleep screen's card: the quote in italics, the book and author under it.
function M.sleepCard(q)
    local Frame = require("ui/widget/container/framecontainer")
    local VGroup = require("ui/widget/verticalgroup")
    local VSpan = require("ui/widget/verticalspan")
    local TextBox = require("ui/widget/textboxwidget")
    local W = Screen:getWidth()
    local inner = math.floor(W * 0.80) - 2 * S(28)
    local who = {}
    if q.title and q.title ~= "" then who[#who + 1] = q.title end
    if q.author and q.author ~= "" then who[#who + 1] = q.author end
    local group = VGroup:new{ align = "center",
        TextBox:new{ text = "\u{201C}" .. q.text .. "\u{201D}", face = Look.serif(15, false, true),
            width = inner, alignment = "center", fgcolor = BLACK },
    }
    if #who > 0 then
        group[#group + 1] = VSpan:new{ width = S(14) }
        group[#group + 1] = TextBox:new{ text = "\u{2014} " .. table.concat(who, ", "),
            face = Look.serif(11), width = inner, alignment = "center", fgcolor = BLACK }
    end
    return Frame:new{ background = WHITE, color = BLACK, bordersize = Look.LINE, radius = S(10),
        padding = S(28), group }
end

--- The quote on the sleep screen, its settings (KOReader menu items, for Settings →
--- Home): where quotes come from, how often a new one, books and highlight
--- colours left out, and a scan of the library for highlights.
function M.quoteItems()
    local Quotes = require("lib/bookshelf_quotes")
    local Store = require("lib/bookshelf_settings_store")
    local function radio(text, read, value, set)
        return { text = text, radio = true, keep_menu_open = true,
            checked_func = function() return read() == value end, callback = function() set(value) end }
    end
    local items = {
        { text = _("On the sleep screen"), keep_menu_open = true,
            checked_func = function() return require("bos_settings_store").get("sleep_quote") ~= false end,
            callback = function()
                local St = require("bos_settings_store")
                St.set("sleep_quote", St.get("sleep_quote") == false)
            end },
        { text = _("Quotes from"), sub_item_table = {
            radio(_("Your highlights"), Quotes.readSource, "highlights", Quotes.setSource),
            radio(_("Quotes files"), Quotes.readSource, "files", Quotes.setSource),
            radio(_("Both"), Quotes.readSource, "both", Quotes.setSource),
            { text = T(_("Quotes files go in %1"), Quotes.quotesDirs()[1] or "?"), enabled = false },
        } },
        { text = _("A new quote"), sub_item_table = {
            radio(_("Once a day"), Quotes.readRefresh, "daily", function(v) Store.save(Quotes.REFRESH_KEY, v) end),
            radio(_("Each time the Kindle sleeps"), Quotes.readRefresh, "open", function(v) Store.save(Quotes.REFRESH_KEY, v) end),
        } },
        { text = _("Books left out"),
            mandatory_func = function() return tostring(Quotes.skippedBookCount()) end,
            sub_item_table_func = function()
                local out = { { text = _("Their highlights are never the quote. Tap one to bring it back."), enabled = false } }
                for _i, b in ipairs(Quotes.skippedBooks()) do
                    out[#out + 1] = { text = b.title, callback = function() Quotes.unskipBook(b.fp) end }
                end
                return out
            end },
        { text = _("Highlight colors"), sub_item_table_func = function()
            local out = {}
            for _i, c in ipairs(Quotes.coloursInUse()) do
                out[#out + 1] = { text = c:gsub("^%l", string.upper), keep_menu_open = true,
                    checked_func = function() return not Quotes.isColorSkipped(c) end,
                    callback = function() Quotes.setColorSkipped(c, not Quotes.isColorSkipped(c)) end }
            end
            if #out == 0 then out[1] = { text = _("No highlight colors yet."), enabled = false } end
            return out
        end },
        { text = _("Look for highlights in every book"), keep_menu_open = true, callback = function()
            local Trapper = require("ui/trapper")
            Trapper:wrap(function()
                local Repo = require("lib/bookshelf_book_repository")
                local books, quotes = Quotes.scanLibrary(Repo.getAllFilepaths and Repo.getAllFilepaths() or {}, function(i, n)
                    if i % 10 == 1 or i == n then
                        return Trapper:info(T(_("Looking for highlights: book %1 of %2"), i, n)) and nil or false
                    end
                end)
                Trapper:clear()
                UIManager:show(require("ui/widget/infomessage"):new{
                    text = T(_("Found %1 highlights in %2 books."), quotes or 0, books or 0), timeout = 4 })
            end)
        end },
    }
    return items
end

-- ---------------------------------------------------------------- B8: a word of the day

function M.showWord(w)
    if not w then return end
    sheet{ caption = _("Word of the day"), title = w.word, body = w.context, sub = w.book,
        buttons = {
            { text = _("Look up"), dark = true, callback = function()
                local ui = require("apps/reader/readerui").instance or require("apps/filemanager/filemanager").instance
                if ui and ui.dictionary then ui.dictionary:onLookupWord(w.word) end
            end },
            { text = _("Another word"), callback = function() M.showWord(M.wordOfDay(true)) end },
        } }
end

-- ---------------------------------------------------------------- B9: X-Ray

--- X-Ray's Dispatcher actions ({ id, title }), when xray.koplugin is installed.
function M.xrayActions()
    local out = {}
    pcall(function()
        local Dispatcher = require("dispatcher")
        local list
        for i = 1, 60 do
            local n, v = debug.getupvalue(Dispatcher.registerAction, i)
            if not n then break end
            if n == "settingsList" and type(v) == "table" then list = v break end
        end
        for id, spec in pairs(list or {}) do
            if type(id) == "string" and id:lower():find("xray", 1, true) and type(spec) == "table" then
                table.insert(out, { id = id, title = spec.title or id })
            end
        end
        table.sort(out, function(a, b) return tostring(a.title) < tostring(b.title) end)
    end)
    return out
end

function M.runAction(id)
    pcall(function() require("dispatcher"):execute({ [id] = true }) end)
end

return M
