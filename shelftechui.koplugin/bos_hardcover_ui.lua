--[[
Hardcover, inside home (the talking to Hardcover is bos_hardcover). There is
no app of its own: its shelves are home's, its books open in the book window,
its numbers are Insights', the readers you follow are a key on home's bar.

  M.friends(anchor)      the readers you follow, as a list under home's key:
                         what each is reading and how far; Find people first
  M.findPeople()         search Hardcover's readers by name; one opens their page
  M.openProfile(who)     a reader's page: Insights for them (their library,
                         then their figures)
  M.drawReader(page, bb, x, y, w, o)   that library: reading now, finished lately
  M.open()               signed in: your figures (Insights); else signing in
  M.signIn()             the sign-in card (a link code, or an API key)
  M.openBook(book, file) a book, in the book window
  M.openForFile(book)    the window of a book of yours on Hardcover: the one
                         it's linked to, else found and linked
  M.rateDialog(title, cur, done)   five stars, by halves
  M.settings()           Hardcover's settings
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local HC = require("bos_hardcover")
local Look = require("bos_look")
local Page = require("bos_page")
local UI = require("bos_ui")
local Screen = Device.screen
local S = Look.S
local BLACK = Blitbuffer.COLOR_BLACK

local M = {}


local STATUS_NAME = { [1] = _("Want to read"), [2] = _("Reading"), [3] = _("Read"), [4] = _("Paused"), [5] = _("Did not finish") }

local function notify(text)
    pcall(function() require("ui/widget/notification"):notify(text) end)
end

local function count(n)
    n = tonumber(n) or 0
    if n >= 1000000 then return string.format("%.1fM", n / 1000000) end
    if n >= 1000 then return (string.format("%.1fk", n / 1000):gsub("%.0k", "k")) end
    return tostring(n)
end

-- ---------------------------------------------------------------- covers

local img_cache, img_order = {}, {}
local function imageAt(path, w, h)
    local key = path .. "@" .. w .. "x" .. h
    if img_cache[key] ~= nil then return img_cache[key] or nil end
    local ok, bb = pcall(function() return require("ui/renderimage"):renderImageFile(path, false, w, h) end)
    img_cache[key] = (ok and bb) or false
    table.insert(img_order, key)
    while #img_order > 24 do
        local old = table.remove(img_order, 1)
        local e = img_cache[old]
        img_cache[old] = nil
        if e then pcall(function() e:free() end) end
    end
    return img_cache[key] or nil
end

function M.freeImages()
    for _k, e in pairs(img_cache) do if e then pcall(function() e:free() end) end end
    img_cache, img_order = {}, {}
end

local function drawCover(bb, b, x, y, w, h)
    Look.box(bb, x, y, w, h, { shadow = Look.SHADOW_SMALL, border = math.max(1, S(1)) })
    local path = HC.coverPath(b)
    local img = path and imageAt(path, w - 2, h - 2)
    if img then
        bb:blitFrom(img, x + math.floor((w - img:getWidth()) / 2), y + math.floor((h - img:getHeight()) / 2),
            0, 0, img:getWidth(), img:getHeight())
        local d = math.max(1, S(1))
        bb:paintRect(x, y, w, d, Look.INK) bb:paintRect(x, y + h - d, w, d, Look.INK)
        bb:paintRect(x, y, d, h, Look.INK) bb:paintRect(x + w - d, y, d, h, Look.INK)
    else
        local fs = math.max(8, math.floor(w / 9))
        Page.wrap(bb, b.title or "", Look.serif(fs, true), x + S(6), y + S(8), w - S(12), 4, math.floor(fs * 1.5))
        if b.author and h > S(110) then
            Look.label(bb, b.author, x + S(6), y + h - S(22), w - S(12), S(16), math.max(7, math.floor(w / 14)), { color = Look.GRAY })
        end
    end
end

--- "★ 4.2" in small control text; returns its width.
local function ratingText(b)
    if not (b.rating and b.rating > 0) then return nil end
    return string.format("\u{2605} %.1f", b.rating)
end

-- ---------------------------------------------------------------- signing in

local function typeKey(done)
    local InputDialog = require("ui/widget/inputdialog")
    local dlg
    dlg = InputDialog:new{
        title = _("Hardcover key"),
        description = _("The API key from hardcover.app (Account → API). It's long: pasting it from a phone or a computer, through Transfer, is easier."),
        input = "",
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local key = dlg:getInputText()
                UIManager:close(dlg)
                done(key)
            end },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

--- The sign-in screen's body. `st` is the page's sign-in state.
local function drawSignIn(self, bb, y, w)
    local x = self.pad
    local st = self.signin
    y = y + Page.wrap(bb, _("Your Hardcover shelves, what your friends are reading, and what readers say about a book. Books you read here go on your shelves by themselves."),
        Look.serif(16, false, true), x, y, w, 4, S(24), Look.GRAY) + S(16)
    if not HC.connected() then
        Look.box(bb, x, y, w - Look.SHADOW, S(110), { shadow = Look.SHADOW })
        Page.wrap(bb, _("Connect to Wi-Fi to sign in."), Look.serif(17, true), x + S(18), y + S(18), w - S(40), 2, S(26))
        local r = Look.button(bb, x + S(18), y + S(58), S(180), S(38), _("Wi-Fi"), { size = 13, on = true })
        self:hit(r, function()
            pcall(function()
                require("ui/network/manager"):runWhenOnline(function() if not self.closed then self:startSignIn() self:refresh("ui") end end)
            end)
        end)
        return
    end
    local card_h = S(270)
    Look.box(bb, x, y, w - Look.SHADOW, card_h, { shadow = Look.SHADOW })
    local q = S(190)
    local qx, qy = x + S(20), y + S(22)
    local tx = qx + q + S(22)
    local tw = x + w - Look.SHADOW - S(16) - tx
    local function qr(url)
        if st.qr_url ~= url then
            if st.qr then st.qr:free() end
            local ok, QRWidget = pcall(require, "ui/widget/qrwidget")
            st.qr = ok and QRWidget:new{ text = url, width = q, height = q } or nil
            st.qr_url = url
        end
        if st.qr then st.qr:paintTo(bb, qx, qy) end
    end
    if st.mode == "link" then
        -- a code to approve on hardcover.app/link
        if st.link then
            qr(st.link.qr)
            Look.label(bb, _("Scan, or go to"), tx, y + S(22), tw, S(20), 10, { color = Look.GRAY })
            Page.wrap(bb, (st.link.uri:gsub("^https?://", "")), Look.serif(19, true), tx, y + S(46), tw, 2, S(27))
            Look.label(bb, _("and enter"), tx, y + S(108), tw, S(20), 10, { color = Look.GRAY })
            local big = require("ui/widget/textwidget"):new{ text = st.link.code, face = Look.serif(28, true), fgcolor = BLACK }
            big:paintTo(bb, tx, y + S(130))
            big:free()
            Look.label(bb, st.note or _("Waiting for you to approve…"), tx, y + S(186), tw, S(20), 10, { color = Look.GRAY })
        else
            Page.wrap(bb, st.note or _("Asking Hardcover for a code…"), Look.serif(17, false, true), x + S(20), y + S(26), w - S(50), 4, S(26))
        end
    else
        -- an API key, pasted into Transfer's page
        local url = st.transfer_url
        if url then
            qr(url)
            Look.label(bb, _("1 · Scan, or open in a browser"), tx, y + S(22), tw, S(20), 10, { color = Look.GRAY })
            Page.wrap(bb, st.transfer_shown or url, Look.serif(16, true), tx, y + S(46), tw, 3, S(23))
            if st.transfer_code then
                Look.label(bb, T(_("Code %1"), st.transfer_code), tx, y + S(120), tw, S(20), 11)
            end
            Page.wrap(bb, _("2 · On that page, get a key from Hardcover and paste it."), Look.serif(14, false, true), tx, y + S(150), tw, 3, S(21), Look.GRAY)
            Look.label(bb, st.note or _("Waiting for the key…"), x + S(20), y + card_h - S(34), w - S(60), S(20), 10, { color = Look.GRAY })
        else
            Page.wrap(bb, st.note or _("Starting Transfer…"), Look.serif(17, false, true), x + S(20), y + S(26), w - S(50), 4, S(26))
        end
    end
    y = y + card_h + Look.SHADOW + S(18)
    local bw = math.floor((w - S(14)) / 2) - Look.SHADOW_SMALL
    local r1 = Look.button(bb, x, y, bw, S(42), _("Type the key here"), { size = 12 })
    self:hit(r1, function()
        typeKey(function(key)
            st.note = _("Checking the key…")
            self:refresh("ui")
            HC.setKey(key, function(user, why)
                if self.closed then return end
                if user then self:signedIn() else st.note = why self:refresh("ui") end
            end)
        end)
    end)
    if HC.clientId() then
        local other = st.mode == "link" and _("Use a key instead") or _("Use a link code")
        local r2 = Look.button(bb, x + bw + S(14) + Look.SHADOW_SMALL, y, bw, S(42), other, { size = 12 })
        self:hit(r2, function()
            st.mode = st.mode == "link" and "key" or "link"
            self:startSignIn()
            self:refresh("ui")
        end)
    end
end

-- ---------------------------------------------------------------- signing in

local SignIn = Page:extend{ name = "stui_hardcover", caption = "Hardcover" }

function SignIn:init()
    self.card = { h = S(560), radius = S(26) }
    Page.init(self)
    self.signin = { mode = HC.clientId() and "link" or "key" }
    self.draw = function(page, bb, y, w) drawSignIn(page, bb, y, w) end
    self.on_close = function(page)
        HC.link.cancel()
        if page.signin.qr then page.signin.qr:free() end
        if page.transfer_started then pcall(function() require("bos_transfer").hardcover(nil) end) end
    end
    self:startSignIn()
end

function SignIn:signedIn()
    HC.link.cancel()
    pcall(function() require("bos_transfer").hardcover(nil) end)
    local u = HC.user()
    notify(T(_("Hardcover: signed in as %1"), u and (u.name or u.username) or "?"))
    self:onClose()
    -- recommendations (FOR YOU, the store) take Hardcover's from now on;
    -- Reading takes your Hardcover shelves, the friends key shows
    pcall(function() require("bos_online").refreshInBackground(true) end)
    pcall(function() HC.socialTouch() HC.mineTouch() end)
    pcall(function() require("bos_home").refresh() end)
end

--- Begin (or begin again) the way of signing in that's chosen.
function SignIn:startSignIn()
    local st = self.signin
    st.note, st.link, st.transfer_url = nil, nil, nil
    HC.link.cancel()
    if not HC.connected() then return end
    if st.mode == "link" then
        HC.link.start(function(link, why)
            if self.closed then return end
            if not link then st.note = why self:refresh("ui") return end
            st.link = link
            self:refresh("ui")
            local function poll()
                if self.closed or st.link ~= link or HC.signedIn() then return end
                HC.link.poll(function(what, arg)
                    if self.closed or st.link ~= link then return end
                    if what == "done" then return self:signedIn() end
                    if what == "over" then st.link, st.note = nil, arg self:refresh("ui") return end
                    UIManager:scheduleIn((HC.link.state and HC.link.state.every) or link.every, poll)
                end)
            end
            UIManager:scheduleIn(link.every, poll)
        end)
    else
        -- Transfer's page takes the key (it's long: pasted, not typed)
        local ok, err = pcall(function()
            local Transfer = require("bos_transfer")
            local started, why = Transfer.start()
            if not started then st.note = why return end
            self.transfer_started = true
            Transfer.hardcover(function(key, answer)
                HC.setKey(key, function(user, why2)
                    answer(user ~= nil, user and (user.name or user.username) or why2)
                    if self.closed then return end
                    if user then self:signedIn() else st.note = why2 self:refresh("ui") end
                end)
            end)
            st.transfer_url = Transfer.url(true, "hardcover")
            st.transfer_shown = Transfer.url(false, "hardcover")
            st.transfer_code = Transfer.code()
            if not st.transfer_url then st.note = _("No Wi-Fi address yet. Connect to Wi-Fi, or type the key here.") end
        end)
        if not ok then logger.warn("ShelfTechUI: Hardcover sign-in:", err) st.note = _("Transfer couldn't start. Type the key here.") end
    end
end

function M.signIn()
    local p = SignIn:new{}
    p:show()
    return p
end

--- Hardcover's "page" for you: your figures (Insights), or signing in.
function M.open()
    if not HC.signedIn() then return M.signIn() end
    return require("bos_insights_app").open()
end

-- ---------------------------------------------------------------- the readers you follow

local function stars(r) return "\u{2605} " .. (string.format("%.1f", r):gsub("%.0$", "")) end

--- "42% · page 130" for a book someone is in the middle of.
local function howFar(row)
    local parts = {}
    if row.percent then parts[#parts + 1] = T(_("%1%"), row.percent) end
    if row.page and row.page > 0 then parts[#parts + 1] = T(_("page %1"), row.page) end
    return #parts > 0 and table.concat(parts, "  ·  ") or nil
end

--- A reader's library, for their page (Insights for them, its first page):
--- their name, Follow, their counts, what they're reading now and how far,
--- what they finished lately with their stars. `o`: { who, full, err }.
--- The page's `self`, for its taps.
function M.drawReader(self, bb, x, y, w, o)
    local y0 = y
    local u = o.full or o.who
    local H = o.bottom or Screen:getHeight()
    y = y + Page.wrap(bb, u.name or u.username or "?", Look.serif(22, true), x, y, w - S(150), 1, S(32))
    if u.username then Look.label(bb, "@" .. u.username, x, y, w - S(150), S(18), 10, { color = Look.GRAY, keep_case = true }) y = y + S(22) end
    -- [FOLLOW] / [✓ FOLLOWING] (a tap on Following stops)
    local following = HC.isFollowing(u.id)
    local fl = o.following_busy and _("…") or (following and ("\u{2713} " .. _("Following")) or _("Follow"))
    local rf = Look.button(bb, x + w - S(140) - Look.SHADOW_SMALL, y - S(48), S(140), S(36), fl,
        { size = 11, on = not following and not o.following_busy })
    self:hit(rf, function()
        if o.following_busy then return end
        local function send(on)
            o.following_busy = true
            self:refresh("ui")
            HC.follow(u.id, on, function(ok, why)
                o.following_busy = nil
                if ok then notify(on and T(_("Following %1"), u.name or u.username) or T(_("No longer following %1"), u.name or u.username))
                else notify(why or _("Hardcover didn't take that.")) end
                pcall(function() HC.social(function() end, true) end)
                if not self.closed then self:refresh("ui") end
            end)
        end
        if not following then return send(true) end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dlg
        dlg = ButtonDialog:new{ title = T(_("Stop following %1?"), u.name or u.username), title_align = "center",
            buttons = { { { text = _("Cancel"), callback = function() UIManager:close(dlg) end },
                { text = _("Stop following"), callback = function() UIManager:close(dlg) send(false) end } } } }
        UIManager:show(dlg)
    end)
    local facts = {}
    if u.books then facts[#facts + 1] = T(_("%1 books"), count(u.books)) end
    if u.want then facts[#facts + 1] = T(_("%1 to read"), count(u.want)) end
    if u.followers then facts[#facts + 1] = T(_("%1 followers"), count(u.followers)) end
    if #facts > 0 then Look.label(bb, table.concat(facts, "  ·  "), x, y, w - S(160), S(20), 10) y = y + S(26) end
    if u.bio then y = y + Page.wrap(bb, u.bio, Look.serif(13, false, true), x, y, w - S(160), 2, S(20), Look.GRAY) + S(6) end
    y = math.max(y, y0 + S(90))
    y = y + S(8)
    if o.err and not o.full then
        Page.wrap(bb, o.err, Look.serif(15, false, true), x, y, w, 3, S(23), Look.GRAY)
        return
    end
    -- READING NOW
    local reading = u.reading or {}
    Page.heading(bb, #reading > 0 and _("Reading now") or _("Not reading anything just now"), x, y, w)
    y = y + S(30)
    local rh = S(86)
    for k = 1, math.min(#reading, 3) do
        local row = reading[k]
        local ch = rh - S(14)
        local cw = math.floor(ch / 1.5)
        drawCover(bb, row.book, x, y, cw, ch)
        local tx, tw = x + cw + S(16), w - cw - S(16)
        Page.wrap(bb, row.book.title, Look.serif(15, true), tx, y, tw, 1, S(22))
        if row.book.author then Page.wrap(bb, row.book.author, Look.serif(12, false, true), tx, y + S(22), tw, 1, S(18), Look.GRAY) end
        local far = howFar(row)
        if row.percent then
            Look.slimTrack(bb, tx, y + S(50), math.min(tw, S(240)), S(10), row.percent / 100)
            if far then Look.label(bb, far, tx + math.min(tw, S(240)) + S(12), y + S(44), tw - S(252), S(20), 9, { color = Look.GRAY }) end
        elseif far then
            Look.label(bb, far, tx, y + S(46), tw, S(18), 9, { color = Look.GRAY })
        end
        self:hit(Geom:new{ x = x, y = y, w = w, h = rh - S(6) }, function() M.openBook(row.book) end)
        y = y + rh
    end
    y = y + S(6)
    -- RECENTLY FINISHED: covers with their stars
    local done = u.finished or {}
    if #done > 0 then
        Page.heading(bb, _("Finished lately"), x, y, w)
        y = y + S(30)
        local cols, gap = 5, S(14)
        local cw = math.floor((w - (cols - 1) * gap - Look.SHADOW_SMALL) / cols)
        local ch = math.floor(cw * 1.5)
        local rowh = ch + S(34)
        local rows = math.max(1, math.floor((H - y - S(10)) / rowh))
        for k = 1, math.min(#done, rows * cols) do
            local row = done[k]
            local cx = x + ((k - 1) % cols) * (cw + gap)
            local cy = y + math.floor((k - 1) / cols) * rowh
            drawCover(bb, row.book, cx, cy, cw, ch)
            if row.rating then Look.label(bb, stars(row.rating), cx, cy + ch + S(6), cw, S(16), 9, { color = Look.GRAY }) end
            self:hit(Geom:new{ x = cx - S(4), y = cy - S(4), w = cw + S(8), h = rowh - S(2) }, function() M.openBook(row.book) end)
        end
    elseif not o.full then
        Look.label(bb, _("Loading…"), x, y, w, S(22), 10, { color = Look.GRAY })
    end
end

--- A reader's page: Insights for them -- their library, then their figures.
function M.openProfile(who)
    return require("bos_insights_app").open({ id = who.id, name = who.name or who.username, who = who })
end

--- What a reader's page needs from Hardcover: their profile, and the covers
--- of their books; done() when anything came.
function M.loadReader(o, done)
    local function covers(u)
        local books = {}
        for _i, r in ipairs(u.reading or {}) do books[#books + 1] = r.book end
        for _i, r in ipairs(u.finished or {}) do books[#books + 1] = r.book end
        HC.fetchCovers(books, done, 16)
    end
    if o.who.reading then covers(o.who) end
    HC.profile(o.who.id, function(full, why)
        if full then o.full = full covers(full) else o.err = why end
        done()
    end)
end

--- The readers you follow, under home's key: each with what they're reading
--- and how far (or what they finished last); Find people first. A tap on
--- one opens their page.
function M.friends(anchor)
    if not HC.signedIn() then return M.signIn() end
    local items = { { text = "\u{F002}  " .. _("Find people…"), callback = function() M.findPeople() end } }
    local people = HC.socialCached().people or {}
    for i, who in ipairs(people) do
        local row = who.reading and who.reading[1]
        local last = not row and who.finished and who.finished[1]
        local line = row and (row.book.title .. (row.percent and ("  ·  " .. T(_("%1%"), row.percent)) or ""))
            or (last and (_("Finished") .. ": " .. last.book.title)) or _("Nothing lately")
        items[#items + 1] = { text = (who.name or who.username or "?") .. "  \u{2014}  " .. line,
            separator_before = i == 1,
            callback = function() M.openProfile(who) end }
    end
    if #people == 0 then
        items[#items + 1] = { text = _("The readers you follow show here."), enabled = false, separator_before = true, callback = function() end }
    end
    -- friends' Wrapped, like stories, on top (when Hardcover has any)
    local menu
    HC.friendsWrapped(function(list)
        if #list == 0 then return end
        items[1].separator_before = true
        for i = #list, 1, -1 do
            local w = list[i]
            local name = w.who.name or w.who.username or "?"
            table.insert(items, 1, { text = "\u{F06B}  " .. T(_("%1's year, wrapped"), name), callback = function()
                require("bos_wrapped").openFriend(w.link, name)
            end })
        end
        -- (an answer from the network: the list again, with them)
        if menu and UIManager:isWidgetShown(menu) then
            UIManager:close(menu)
            menu = UI.openList(items, anchor, function() end)
        end
    end)
    menu = UI.openList(items, anchor, function() end)
    -- (fresh for the next time)
    pcall(HC.socialTouch)
end

--- Hardcover's readers by name: a list, one opens their page.
function M.findPeople()
    local InputDialog = require("ui/widget/inputdialog")
    local dlg
    dlg = InputDialog:new{
        title = _("Find people on Hardcover"),
        input = "", input_hint = _("A name or @username"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local q = dlg:getInputText()
                UIManager:close(dlg)
                if not q or q:match("^%s*$") then return end
                HC.searchPeople((q:gsub("^@", "")), function(list, why)
                    if not list then return notify(why or _("Hardcover didn't answer.")) end
                    local items = {}
                    for _i, who in ipairs(list) do
                        local facts = {}
                        if who.username then facts[#facts + 1] = "@" .. who.username end
                        if who.books then facts[#facts + 1] = T(_("%1 books"), count(who.books)) end
                        if HC.isFollowing(who.id) then facts[#facts + 1] = _("Following") end
                        items[#items + 1] = { text = (who.name or who.username or "?") .. (#facts > 0 and ("  \u{2014}  " .. table.concat(facts, "  ·  ")) or ""),
                            callback = function() M.openProfile(who) end }
                    end
                    if #items == 0 then items[1] = { text = T(_("No one called “%1”."), q), enabled = false, callback = function() end } end
                    UI.openList(items, nil, function() end)
                end)
            end },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

--- This device's reading, to Hardcover (Insights' SYNC): for the books
--- already linked there, at once -- finished ones to Read, how far you are
--- in the others, your stars where they differ; then the books not on
--- Hardcover yet (asked first, with the numbers: see bos_hardcover.
--- sendHistory for what is and isn't touched). done() when it's sent.
function M.sync(done)
    if not HC.signedIn() then notify(_("Sign in to Hardcover first.")) return end
    local list, done_n, going_n = {}, 0, 0
    local linked = { status = 0, progress = 0, rating = 0 }
    pcall(function()
        local L = require("bos_recs").library()
        local Repo = require("lib/bookshelf_book_repository")
        for _i, b in ipairs(L and L.books or {}) do
            local fp = b.filepath
            local pct, status, rating = Repo.readProgress(fp)
            pct, rating = tonumber(pct), tonumber(rating)
            local finished = status == "complete"
            local link = fp and HC.linkFor(fp)
            if link and not link.removed then
                if finished and link.status ~= 3 then HC.status(fp, 3) linked.status = linked.status + 1
                elseif not finished and pct and pct > 0.02 then HC.progress(fp, pct) linked.progress = linked.progress + 1 end
                if rating and rating > 0 and link.rating ~= rating then HC.ratingNow(fp, rating) linked.rating = linked.rating + 1 end
            elseif fp and b.title and (finished or (pct and pct > 0.02)) and not link then
                local on
                if finished then pcall(function() on = Repo.finishedOn and Repo.finishedOn(fp) end) end
                on = type(on) == "string" and on:match("^%d%d%d%d%-%d%d%-%d%d") or nil
                list[#list + 1] = { file = fp, title = b.title, author = b.authors and b.authors[1] or nil,
                    done = finished, finished_on = on, percent = pct }
                if finished then done_n = done_n + 1 else going_n = going_n + 1 end
            end
        end
    end)
    pcall(HC.flush)
    local said = T(_("Hardcover: %1 finished, %2 progress, %3 ratings sent."), linked.status, linked.progress, linked.rating)
    if #list == 0 then
        notify(said)
        if done then done() end
        return
    end
    local ButtonDialog = require("ui/widget/buttondialog")
    local dlg
    dlg = ButtonDialog:new{
        title = said .. "\n\n" .. T(_("Also send the books Hardcover doesn't have from you yet: %1 finished, %2 in progress?\nOnly books Hardcover has under the same title and author."), done_n, going_n),
        title_align = "center",
        buttons = { {
            { text = _("Not now"), callback = function() UIManager:close(dlg) if done then done() end end },
            { text = _("Send"), callback = function()
                UIManager:close(dlg)
                notify(_("Sending your reading history… you can carry on."))
                HC.sendHistory(list, function(out, why)
                    if not out then notify(why or _("Hardcover didn't take it.")) return end
                    local msg = T(_("Hardcover: %1 added, %2 already there, %3 not found."), out.sent, out.already, out.unmatched)
                    if (out.left or 0) > 0 then msg = msg .. " " .. T(_("%1 more: sync again."), out.left) end
                    notify(msg)
                    if done then done() end
                end)
            end },
        } },
    }
    UIManager:show(dlg)
end

-- ---------------------------------------------------------------- five stars

--- Your rating, by halves: [−] ★★★★☆ 4 [+], No rating, Save.
function M.rateDialog(title, current, done)
    local ButtonDialog = require("ui/widget/buttondialog")
    local value = current or 0
    local dlg
    local function show()
        if dlg then UIManager:close(dlg) end
        -- (five places, spaced: in the theme's fonts the stars come from a
        -- fallback font, wider than a letter, and touching ones overlapped)
        local stars = _("No rating")
        if value > 0 then
            local cells = {}
            for i = 1, 5 do
                cells[i] = value >= i and "\u{2605}" or (value >= i - 0.5 and "\u{00BD}" or "\u{2606}")
            end
            stars = table.concat(cells, "  ") .. "   " .. (string.format("%.1f", value):gsub("%.0$", ""))
        end
        dlg = ButtonDialog:new{
            title = title,
            title_align = "center",
            buttons = {
                {
                    { text = "\u{2212}", enabled = value > 0, callback = function() value = math.max(0, value - 0.5) show() end },
                    { text = stars, enabled = false },
                    { text = "+", enabled = value < 5, callback = function() value = math.min(5, value + 0.5) show() end },
                },
                {
                    { text = "1", callback = function() value = 1 show() end },
                    { text = "2", callback = function() value = 2 show() end },
                    { text = "3", callback = function() value = 3 show() end },
                    { text = "4", callback = function() value = 4 show() end },
                    { text = "5", callback = function() value = 5 show() end },
                },
                {
                    { text = _("Cancel"), callback = function() UIManager:close(dlg) end },
                    { text = _("Save"), is_enter_default = true, callback = function() UIManager:close(dlg) done(value) end },
                },
            },
        }
        UIManager:show(dlg)
    end
    show()
end

-- ---------------------------------------------------------------- a book

--- What a book's body draws; shared by the book page and the book
--- window's tab. `o`: { book (as known so far), full (once fetched), err,
--- section, pg, compact }.
--- A review or quote of a book, whole: in KOReader's text viewer, its
--- author (and rating, likes) as the title.
function M.showWhole(it, is_quote, b)
    local who = it.who and (it.who.name ~= "" and it.who.name or it.who.username) or nil
    local bits = {}
    if it.rating then bits[#bits + 1] = "\u{2605} " .. (string.format("%.1f", it.rating):gsub("%.0$", "")) end
    if who then bits[#bits + 1] = who end
    if (it.likes or 0) > 0 then bits[#bits + 1] = T(it.likes == 1 and _("%1 like") or _("%1 likes"), it.likes) end
    local title = #bits > 0 and table.concat(bits, "  ·  ")
        or (is_quote and _("Quote") or _("Review"))
    local text = tostring(it.text or ""):gsub("<[^>]+>", ""):gsub("\r", "")
    if b and b.title then text = text .. "\n\n— " .. b.title .. (b.author and (", " .. b.author) or "") end
    UIManager:show(require("ui/widget/textviewer"):new{
        title = title,
        text = text,
        justified = false,
    })
end

local function fetchBook(o, redraw)
    HC.book(o.book.id, function(full, why)
        if full then
            o.full = full
            if o.book.mine and not full.mine then full.mine = o.book.mine end
            HC.fetchCovers({ full }, redraw, 1)
        else
            o.err = why
        end
        redraw()
    end)
end

--- A book on Hardcover, in the book window (bos_bookdetail.window): your
--- shelf for it and your stars as pills, then About, Quotes and Reviews;
--- `linked_to`: a file of yours that is this book (putting it on a shelf
--- there keeps the link up to date).
function M.openBook(book, linked_to)
    local Detail = require("bos_bookdetail")
    local o = { book = book }
    local h
    local function update() if h and not h.closed then h:set(o.spec()) end end
    local function setStatus(b, key)
        HC.setStatus(b.id, key, function(entry, why)
            if entry then
                b.mine = b.mine or {}
                b.mine.id, b.mine.status = entry.id, entry.status
                if o.book ~= b then o.book.mine = b.mine end
                notify(T(_("Hardcover: %1"), STATUS_NAME[key]))
                if o.on_change then o.on_change(b) end
            else
                notify(why or _("Hardcover didn't take that."))
            end
            update()
        end)
    end
    local function remove(b)
        local mine = b.mine
        local ButtonDialog = require("ui/widget/buttondialog")
        local dlg
        dlg = ButtonDialog:new{
            title = T(_("Take “%1” off your Hardcover shelves?\nYour rating, dates and progress for it there go too. The book on this device isn't touched."), b.title or ""),
            title_align = "center",
            buttons = { { { text = _("Cancel"), callback = function() UIManager:close(dlg) end },
                { text = _("Remove"), callback = function()
                    UIManager:close(dlg)
                    HC.removeBook(mine.id, b.id, function(ok, why)
                        if ok then
                            b.mine = nil
                            if o.book ~= b then o.book.mine = nil end
                            notify(_("Hardcover: removed from your shelves"))
                            if o.on_change then o.on_change(b) end
                        else
                            notify(why or _("Hardcover didn't take that."))
                        end
                        update()
                    end)
                end } } } }
        UIManager:show(dlg)
    end
    function o.spec()
        local b = o.full or o.book
        local mine = b.mine
        -- what it is, and where it stands for you (the same words as the
        -- shelf and the store: bos_bookdetail.status)
        local st, words = Detail.status(linked_to and { filepath = linked_to, mine = mine } or b)
        local facts = {}
        if words then facts[#facts + 1] = words end
        if b.year then facts[#facts + 1] = tostring(b.year) end
        if b.pages then facts[#facts + 1] = T(_("%1 pages"), b.pages) end
        if ratingText(b) then facts[#facts + 1] = ratingText(b) .. " · " .. T(_("%1 readers"), count(b.readers)) end
        -- About: its genres and moods, the readers you follow who have it,
        -- the description
        local lead = {}
        for k, g in ipairs(b.genres or {}) do if k <= 4 then lead[#lead + 1] = g end end
        for k, m in ipairs(b.moods or {}) do if k <= 3 then lead[#lead + 1] = m end end
        local also = HC.friendsWith(b.title, b.id)
        local friends = {}
        for k = 1, math.min(#(also or {}), 3) do
            local e = also[k]
            friends[#friends + 1] = (e.who.name or e.who.username or "?") .. " "
                .. (e.status == 2 and (e.percent and T(_("%1%"), e.percent) or _("reading")) or (e.rating and ratingText(e) or _("read")))
        end
        local about
        if o.err then about = Detail.html(o.err)
        elseif not o.full then about = Detail.html(_("Loading…"))
        else
            local text = (b.description and b.description ~= "") and b.description or _("Hardcover has no description for this book.")
            if #friends > 0 then text = _("Friends") .. ": " .. table.concat(friends, ", ") .. "\n\n" .. text end
            about = Detail.html(text, table.concat(lead, " · "))
        end
        local tabs = { { id = "description", label = _("About"), html = about } }
        if o.full then
            tabs[#tabs + 1] = { id = "quotes", label = _("Quotes"), html = Detail.htmlList(o.full.quotes,
                _("No one has shared a quote from this book yet. Yours can be the first: highlight a passage while reading and choose Hardcover."), true) }
            tabs[#tabs + 1] = { id = "reviews", label = _("Reviews"), html = Detail.htmlList(o.full.reviews, _("No reviews without spoilers yet.")) }
        end
        -- the pills: your shelf, your stars, the book itself
        local pills = {}
        pills[#pills + 1] = { label = (mine and STATUS_NAME[mine.status] or _("Add to a shelf")) .. " \u{25BE}", on_tap = function()
            local items = {}
            for key = 1, 5 do
                items[#items + 1] = { text = ((mine and mine.status == key) and "\u{2713} " or "    ") .. STATUS_NAME[key],
                    callback = function() if not (mine and mine.status == key) then setStatus(b, key) end end }
            end
            if mine and mine.id then
                items[#items + 1] = { text = _("Remove from your shelves"), separator_before = true, callback = function() remove(b) end }
            end
            UI.openList(items, Geom:new{ x = math.floor(Screen:getWidth() / 2) - S(130), y = math.floor(Screen:getHeight() / 3), w = S(260), h = S(1) })
        end }
        if mine and mine.id then
            pills[#pills + 1] = { label = mine.rating and ("\u{2605} " .. (string.format("%.1f", mine.rating):gsub("%.0$", ""))) or _("Rate"),
                on_tap = function()
                    M.rateDialog(b.title or "", mine.rating, function(v)
                        HC.rate(mine.id, v, b.id, function(entry, why)
                            if entry then mine.rating = entry.rating notify(_("Hardcover: rating saved")) else notify(why or _("Hardcover didn't take that.")) end
                            update()
                        end)
                    end)
                end }
        end
        if st.fp then
            pills[#pills + 1] = { label = _("Read"), on_tap = function()
                if h then h:close() end
                UIManager:nextTick(function() require("bos_shelf").open(st.fp) end)
            end }
        else
            pills[#pills + 1] = { label = _("Get"), on_tap = function()
                if h then h:close() end
                -- (the store looks for it in your libraries, by title and author)
                UIManager:nextTick(function()
                    local okS, err = pcall(function()
                        require("bos_store").open{ book = { title = b.title, author = b.author, year = b.year, cover_path = HC.coverPath(b),
                            pick = { title = b.title, author = b.author, year = b.year, description = b.description or false } } }
                    end)
                    if not okS then logger.warn("ShelfTechUI: Hardcover to the store:", err) end
                end)
            end }
        end
        return { book = { title = b.title, author = b.author, cover_path = HC.coverPath(b) },
            line = table.concat(facts, "  \u{00B7}  "), tabs = tabs, pills = pills }
    end
    o.on_change = function(nb)
        o.changed = true
        if linked_to and nb then
            local l = HC.linkFor(linked_to) or { id = nb.id, title = nb.title, author = nb.author, pages = nb.pages }
            if nb.mine then l.entry, l.status = nb.mine.id, nb.mine.status end
            HC.setLink(linked_to, l)
        end
    end
    local spec = o.spec()
    spec.on_close = function()
        -- your shelves may have changed: home's Hardcover shelves again
        if o.changed then pcall(function() require("bos_hardcover_library")._refresh() end) end
    end
    h = Detail.window(spec)
    fetchBook(o, update)
    return h
end

-- ---------------------------------------------------------------- from a book of yours

--- Hardcover's search for a book of yours, to pick the right one by hand;
--- the one picked is linked to the file and opened.
local function chooseFor(book)
    local InputDialog = require("ui/widget/inputdialog")
    local dlg
    dlg = InputDialog:new{
        title = _("Find this book on Hardcover"),
        input = book.title or "",
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local q = dlg:getInputText()
                UIManager:close(dlg)
                HC.search(q, function(list, why)
                    if not list or #list == 0 then
                        UIManager:show(InfoMessage:new{ text = why or _("Nothing found."), timeout = 3 })
                        return
                    end
                    local items = {}
                    for i = 1, math.min(8, #list) do
                        local b = list[i]
                        items[#items + 1] = { text = b.title .. (b.author and ("  ·  " .. b.author) or "") .. (b.year and ("  ·  " .. b.year) or ""),
                            callback = function()
                                HC.setLink(book.filepath, { id = b.id, title = b.title, author = b.author, pages = b.pages })
                                M.openBook(b, book.filepath)
                            end }
                    end
                    UI.openList(items, nil)
                end)
            end },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

--- A book of yours (Bookshelf's record of it) on Hardcover: the book it's
--- linked to, else the likeliest by title and author (linked when it's
--- certain, asked when it isn't), else a search. Signed out: the app, to
--- sign in.
function M.openForFile(book)
    if type(book) ~= "table" or type(book.filepath) ~= "string" then return end
    if not HC.signedIn() then return M.open() end
    local link = HC.linkFor(book.filepath)
    if link and link.id then
        return M.openBook({ id = link.id, title = link.title, author = link.author, pages = link.pages }, book.filepath)
    end
    local msg = InfoMessage:new{ text = _("Looking on Hardcover…") }
    UIManager:show(msg)
    local author = book.author or (type(book.authors) == "table" and book.authors[1]) or nil
    HC.match(book.title, author, function(b, sure, why)
        UIManager:close(msg)
        if not b then
            UIManager:show(require("ui/widget/confirmbox"):new{
                text = why or _("Hardcover doesn't seem to have this book. Search for it?"),
                ok_text = _("Search"),
                ok_callback = function() chooseFor(book) end,
            })
        elseif sure then
            HC.setLink(book.filepath, { id = b.id, title = b.title, author = b.author, pages = b.pages })
            M.openBook(b, book.filepath)
        else
            UIManager:show(require("ui/widget/multiconfirmbox"):new{
                text = T(_("Is it this one?\n\n%1\n%2"), b.title or "", b.author or ""),
                choice1_text = _("No, search"),
                choice1_callback = function() chooseFor(book) end,
                choice2_text = _("Yes"),
                choice2_callback = function()
                    HC.setLink(book.filepath, { id = b.id, title = b.title, author = b.author, pages = b.pages })
                    M.openBook(b, book.filepath)
                end,
            })
        end
    end)
end

-- ---------------------------------------------------------------- settings

--- Hardcover's settings, as a short list (also under Settings → Connect).
function M.settings()
    local function yesno(key, default) return HC.get(key, default) and _("Yes") or _("No") end
    local items
    local function build()
        local u = HC.user()
        items = {
            -- (your page there -- profile, the readers you follow, your
            -- goal -- now that its shelves and books are home's)
            { text = HC.signedIn() and T(_("Your Hardcover page (%1)…"), u and (u.name or u.username) or "?") or _("Sign in to Hardcover…"),
                callback = function() M.open() end },
            { text = T(_("Shelve books as you read them: %1"), yesno("auto_status", true)), callback = function()
                HC.set("auto_status", not HC.get("auto_status", true)) M.settings() end },
            { text = T(_("Send how far along you are: %1"), yesno("auto_progress", true)), callback = function()
                HC.set("auto_progress", not HC.get("auto_progress", true)) M.settings() end },
            { text = T(_("Quotes you share are: %1"), ({ _("Public"), _("For followers"), _("Private") })[HC.get("quote_privacy", 1)] or _("Public")),
                callback = function() HC.set("quote_privacy", HC.get("quote_privacy", 1) % 3 + 1) M.settings() end },
            { text = T(_("Friends on home's covers: %1"), yesno("home_badges", true)), callback = function()
                HC.set("home_badges", not HC.get("home_badges", true))
                HC.links_gen = (HC.links_gen or 0) + 1
                pcall(function() require("bos_home").refresh() end)
                M.settings() end },
            { text = T(_("Reading on Hardcover, on home's Reading shelf: %1"), yesno("reading_ghosts", true)), callback = function()
                HC.set("reading_ghosts", not HC.get("reading_ghosts", true))
                pcall(function() require("bos_home").refresh() end)
                M.settings() end },
            { text = T(_("What friends are reading, in For you: %1"), yesno("friends_picks", true)), callback = function()
                HC.set("friends_picks", not HC.get("friends_picks", true))
                pcall(function() require("lib/bookshelf_sources").changed("stui_online") end)
                M.settings() end },
            { text = T(_("On Home, your books not on this device: %1"),
                ({ reading_want = _("Reading and Want to read"), reading = _("Reading"), off = _("None") })[HC.get("library_ghosts", "off")] or _("None")),
                callback = function()
                    local nxt = { reading_want = "reading", reading = "off", off = "reading_want" }
                    HC.set("library_ghosts", nxt[HC.get("library_ghosts", "off")] or "off")
                    pcall(function() require("bos_home").refresh() end)
                    M.settings() end },
            { text = T(_("Hardcover keys in a book's window: %1"), HC.get("tab_hidden") and _("No") or _("Yes")), callback = function()
                HC.set("tab_hidden", not HC.get("tab_hidden") and true or nil) M.settings() end },
            { text = _("Sync this device's reading…"), callback = function() M.sync() end },
            { text = HC.clientId() and _("App ID: set (link codes)") or _("App ID: none (sign in with a key)"), callback = function() M.askClientId() end },
        }
    end
    build()
    UI.openList(items, nil)
end

function M.askClientId()
    local InputDialog = require("ui/widget/inputdialog")
    local dlg
    dlg = InputDialog:new{
        title = _("Hardcover app ID"),
        description = _("With an app ID from Hardcover (Account → API → Developer Apps: a \"Mobile, desktop, or CLI\" app with Device Authorization on), signing in is a short code approved on a phone, with no key to paste. Leave empty to sign in with a key."),
        input = HC.clientId() or "",
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local v = (dlg:getInputText() or ""):gsub("%s", "")
                HC.set("client_id", v ~= "" and v or nil)
                UIManager:close(dlg)
            end },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

return M
