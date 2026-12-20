--[[
A book's details from Hardcover, put on the file (hold a book → Edit →
Details from Hardcover): its title, authors, series and number, description
and genres, and if you like its cover. Kept as KOReader's own custom details
(custom_metadata.lua in the book's .sdr), so KOReader's Book information
shows them too and "Reset" there takes them off again.

The book is the one the file is linked to on Hardcover, else Hardcover's
closest match for its title and author (shown first, to say yes to).

  M.run(file, hint)   hint: { title, author } as home knows them
--]]

local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

local function info(text, timeout)
    UIManager:show(require("ui/widget/infomessage"):new{ text = text, timeout = timeout })
end

--- KOReader's properties of the file as they are now (title, authors…);
--- `open`: from the book itself when nothing has read them yet.
local function currentProps(file, open)
    local ok, props = pcall(function()
        -- (KOReader's book info of the UI that's up: it asks its UI)
        local ui = (package.loaded["apps/reader/readerui"] or {}).instance
            or (package.loaded["apps/filemanager/filemanager"] or {}).instance
        return ui.bookinfo:getDocProps(file, nil, not open)
    end)
    return ok and type(props) == "table" and props or {}
end

--- The details written as KOReader's custom metadata of `file`.
function M.write(file, d)
    local DocSettings = require("docsettings")
    local path = DocSettings:findCustomMetadataFile(file)
    local cds = DocSettings.openSettingsFile(path)
    if not path then
        -- (the first custom details: a copy of the file's own, as KOReader keeps)
        local orig = currentProps(file)
        orig.display_title = nil
        cds:saveSetting("doc_props", orig)
    end
    local props = cds:readSetting("custom_props", {})
    local title = d.title
    if title and d.subtitle and d.subtitle ~= "" then title = title .. ": " .. d.subtitle end
    if title and title ~= "" then props.title = title end
    if d.authors and #d.authors > 0 then props.authors = table.concat(d.authors, "\n") end
    if d.series and d.series ~= "" then
        props.series = d.series
        props.series_index = d.series_index
    end
    if d.description and d.description ~= "" then props.description = d.description end
    if d.genres and #d.genres > 0 then props.keywords = table.concat(d.genres, "\n") end
    if d.language and d.language ~= "" then props.language = d.language end
    cds:flushCustomMetadata(file)
    return true
end

--- Everything that shows the book reads it again: the same steps as Home's
--- own "Refresh metadata" (lib/bookshelf_widget.lua, refresh_btn). The
--- book's cached row (cover and details) is dropped, so it's read again
--- from the file and its custom details; the cover may be fetched again;
--- Home's caches of the book, its progress record and the top panel's
--- remembered book are dropped; then Home is built again, which queues the
--- book to be read. (Before, only the row was dropped: the top panel kept the
--- old details and, on the device, the book's cover didn't come back.)
local function changed(file)
    local Event = require("ui/event")
    pcall(function()
        local ok_bim, BIM = pcall(require, "bookinfomanager")
        if ok_bim and BIM and BIM.deleteBookInfo then BIM:deleteBookInfo(file) end
    end)
    local okR, Repo = pcall(require, "lib/bookshelf_book_repository")
    if okR then
        pcall(Repo.forgetBook, file)
        pcall(function() Repo.invalidateLightMeta() end)
        pcall(function() Repo.invalidateProgressCache(file) end)
        pcall(function() Repo.invalidateBookCache("hardcover-details") end)
    end
    pcall(function() require("lib/bookshelf_scaled_cover_cache"):drop(file) end)
    local bw
    pcall(function() bw = require("bos_shelf").shelfWidget() end)
    if bw then
        pcall(function() bw:_allowCoverFetch(file) end)
        if bw._hero_current_memo and bw._hero_current_memo.fp == file then bw._hero_current_memo = nil end
        -- Home notes the books it has checked as fully read ("cover-ok") and
        -- doesn't look at them again; the note is cleared through a hook tied
        -- to one Home widget, which may not be the one showing. Cleared here
        -- on the live one, or the book is never read again: no cover, and
        -- the old details (what the Kindle showed).
        local memo = bw._bim_check_memo
        if memo then
            local prefix = file .. "|"
            for k in pairs(memo) do
                if k:sub(1, #prefix) == prefix then memo[k] = nil end
            end
        end
    end
    UIManager:broadcastEvent(Event:new("InvalidateMetadataCache", file))
    UIManager:broadcastEvent(Event:new("BookMetadataChanged", { filepath = file }))
    if bw then
        pcall(function()
            bw:_rebuild()
            UIManager:setDirty(bw, "ui")
        end)
    end
end

--- The cover from Hardcover, as the book's custom cover; cb(ok).
local function setCover(file, d, cb)
    if not d.image then return cb(false) end
    local tmp = require("datastorage"):getDataDir() .. "/cache/stui_hc_cover_" .. d.id .. ".jpg"
    require("bos_store").Async.run(function()
        return require("lib/bookshelf_cover_fetch").download(d.image, tmp, nil, nil, { block_timeout = 10, total_timeout = 30 })
    end, function(ok, got)
        local done = false
        if ok and got then
            local DocSettings = require("docsettings")
            local old = DocSettings:findCustomCoverFile(file)
            if old then os.remove(old) end
            done = DocSettings:flushCustomCover(file, tmp) and true or false
            os.remove(tmp)
        end
        cb(done)
    end, 45)
end

local function summary(d)
    local lines = { d.title or "" }
    if d.authors and #d.authors > 0 then lines[#lines + 1] = T(_("by %1"), table.concat(d.authors, ", ")) end
    if d.series then
        lines[#lines + 1] = d.series_index and T(_("%1, book %2"), d.series, (tostring(d.series_index):gsub("%.0$", ""))) or d.series
    end
    if d.year then lines[#lines + 1] = tostring(d.year) end
    if d.genres and #d.genres > 0 then
        local g = {}
        for i = 1, math.min(4, #d.genres) do g[i] = d.genres[i] end
        lines[#lines + 1] = table.concat(g, " · ")
    end
    return table.concat(lines, "\n")
end

--- Ask, then write: Hardcover's book in the book card (its cover, title,
--- authors, series, year, genres, description); the key at the bottom right
--- takes its details and cover, ⋯ has details only, another edition,
--- another book. `again(opts)` runs the search again (opts.edition/pick).
local function offer(file, d, sure, again)
    local Detail = require("bos_bookdetail")
    local HC = require("bos_hardcover")
    local h
    local function apply(with_cover)
        if h then h:close() end
        local ok, err = pcall(M.write, file, d)
        if not ok then
            logger.warn("ShelfTechUI: Hardcover details:", err)
            return info(_("The details couldn't be written."), 4)
        end
        -- (a book that wasn't linked, or another one picked: linked to this one now)
        local link = HC.linkFor(file)
        if not link or link.id ~= d.id then
            link = { id = d.id, title = d.title, author = d.authors and d.authors[1], pages = d.pages }
        end
        -- (noted: the download key greys out once it has them)
        link.details_at, link.edition = os.time(), d.edition or link.edition
        HC.setLink(file, link)
        local function finish(cover_ok)
            changed(file)
            info(with_cover and not cover_ok and _("Details from Hardcover saved. The cover couldn't be downloaded.")
                or _("Details from Hardcover saved."), 3)
        end
        if with_cover then setCover(file, d, finish) else finish() end
    end
    local facts = {}
    if not sure then facts[#facts + 1] = _("Hardcover's closest match") end
    if d.series then
        facts[#facts + 1] = d.series_index and T(_("%1, book %2"), d.series, (tostring(d.series_index):gsub("%.0$", ""))) or d.series
    end
    if d.year then facts[#facts + 1] = tostring(d.year) end
    if d.genres and #d.genres > 0 then
        local g = {}
        for i = 1, math.min(3, #d.genres) do g[i] = d.genres[i] end
        facts[#facts + 1] = table.concat(g, ", ")
    end
    local cover = { id = d.id, image = d.image }
    local menu = {}
    if d.image then menu[#menu + 1] = { text = _("Details only (keep the cover)"), callback = function() apply(false) end } end
    if again then
        menu[#menu + 1] = { text = _("Another edition…"), callback = function() h:close() again({ edition = true }) end }
        menu[#menu + 1] = { text = _("Another book…"), callback = function() h:close() again({ pick = true }) end }
    end
    local function spec()
        return {
            caption = _("From Hardcover"),
            book = { title = d.title, author = d.authors and table.concat(d.authors, ", "), cover_path = HC.coverPath(cover) },
            line = table.concat(facts, "  \u{00B7}  "),
            tabs = { { id = "description", label = _("About"),
                html = Detail.html((d.description and d.description ~= "") and d.description or _("No description.")) } },
            action = d.image and { label = _("Use details and cover"), on_tap = function() apply(true) end }
                or { label = _("Use these details"), on_tap = function() apply(false) end },
            menu = menu,
        }
    end
    h = Detail.window(spec())
    -- (its cover, when it comes)
    if d.image and not HC.coverPath(cover) then
        HC.fetchCovers({ cover }, function() if h and not h.closed then h:set{ book = spec().book } end end, 1)
    end
end

--- Whether `file` has its details from Hardcover already.
function M.has(file)
    local link = require("bos_hardcover").linkFor(file)
    return link and link.details_at ~= nil or false
end

--- The book's editions to choose from, then that edition's details.
local function chooseEdition(file, id, sure, msg, again)
    local HC = require("bos_hardcover")
    HC.editions(id, function(list, why)
        UIManager:close(msg)
        if not list then return info(why or _("Hardcover didn't answer."), 4) end
        if #list == 0 then return info(_("Hardcover lists no editions of this book."), 4) end
        local current = (HC.linkFor(file) or {}).edition
        local rows = {}
        for _i, e in ipairs(list) do
            local bits = {}
            for _j, v in ipairs({ e.format, e.year and tostring(e.year), e.pages and T(_("%1 pages"), e.pages), e.language, e.publisher }) do
                if v and v ~= "" then bits[#bits + 1] = v end
            end
            rows[#rows + 1] = { title = e.title or "?", sub = table.concat(bits, "  \u{00B7}  "), on = e.id == current,
                tap = function()
                    local wait = require("ui/widget/infomessage"):new{ text = _("Asking Hardcover…") }
                    UIManager:show(wait)
                    HC.details(id, function(d, why2)
                        UIManager:close(wait)
                        if not d then return info(why2 or _("Hardcover didn't answer."), 4) end
                        offer(file, d, sure, again)
                    end, e)
                end }
        end
        require("bos_bookdetail").listCard{ caption = _("Editions"),
            note = T(_("%1 editions on Hardcover. Its details and cover come from the one you pick."), #list), rows = rows }
    end)
end

--- Hardcover's matches for a search, to pick the book from (the one the
--- file is linked to ticked); "Search for something else…" types another.
--- pick(id) with the chosen one.
local function chooseBook(file, query, msg, pick)
    local HC = require("bos_hardcover")
    HC.search(query, function(list, why)
        UIManager:close(msg)
        local linked = (HC.linkFor(file) or {}).id
        local rows = {}
        for _i, b in ipairs(list or {}) do
            local bits = {}
            for _j, v in ipairs({ b.author, b.year and tostring(b.year), b.pages and T(_("%1 pages"), b.pages) }) do
                if v and v ~= "" then bits[#bits + 1] = v end
            end
            rows[#rows + 1] = { title = b.title or "?", sub = table.concat(bits, "  \u{00B7}  "), on = b.id == linked,
                tap = function() pick(b.id) end }
        end
        if not list and why then info(why, 4) end
        require("bos_bookdetail").listCard{ caption = _("On Hardcover"),
            note = T(_("Matches for “%1”"), query), rows = rows,
            keys = { { glyph = "\u{F002}", text = _("Search for something else"), fn = function()
                local InputDialog = require("ui/widget/inputdialog")
                local dlg
                dlg = InputDialog:new{
                    title = _("Search Hardcover"),
                    input = query,
                    buttons = { {
                        { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
                        { text = _("Search"), is_enter_default = true, callback = function()
                            local q = dlg:getInputText()
                            UIManager:close(dlg)
                            local wait = require("ui/widget/infomessage"):new{ text = _("Asking Hardcover…") }
                            UIManager:show(wait)
                            chooseBook(file, q, wait, pick)
                        end },
                    } },
                }
                UIManager:show(dlg)
                dlg:onShowKeyboard()
            end } } }
    end)
end

--- Find the book on Hardcover and offer its details for `file`. With
--- opts.pick, Hardcover's matches are listed to pick the book from (even
--- when the file is linked already); with opts.edition, the book's
--- editions are listed then, to take one's.
function M.run(file, hint, opts)
    local HC = require("bos_hardcover")
    if not HC.signedIn() then
        return info(_("Sign in to Hardcover first (Settings → Discover → Hardcover)."), 4)
    end
    local msg = require("ui/widget/infomessage"):new{ text = _("Asking Hardcover…") }
    UIManager:show(msg)
    local function again(o2) UIManager:nextTick(function() M.run(file, hint, o2) end) end
    local function got(id, sure)
        if opts and opts.edition then return chooseEdition(file, id, sure, msg, again) end
        HC.details(id, function(d, why)
            UIManager:close(msg)
            if not d then return info(why or _("Hardcover didn't answer."), 4) end
            offer(file, d, sure, again)
        end)
    end
    local link = HC.linkFor(file)
    if link and link.id and not (opts and opts.pick) then return got(link.id, true) end
    hint = hint or {}
    local props = currentProps(file)
    local stem = (file:match("([^/]+)$") or ""):gsub("%.[^.]+$", "")
    if not hint.title and (not props.title or props.title == stem) then props = currentProps(file, true) end
    local title = hint.title or props.title or props.display_title
    if not title or title == "" then
        title = (file:match("([^/]+)$") or ""):gsub("%.[^.]+$", "")
    end
    local author = tostring(hint.author or props.authors or ""):gsub("\n.*", "")
    -- ("Melville, Herman" → "Herman Melville")
    local last, first = author:match("^([^,]+),%s*(.+)$")
    if last then author = first .. " " .. last end
    if opts and opts.pick then
        local query = (title .. " " .. author):gsub("%s+$", "")
        return chooseBook(file, query, msg, function(id)
            local wait = require("ui/widget/infomessage"):new{ text = _("Asking Hardcover…") }
            UIManager:show(wait)
            msg = wait
            got(id, true)
        end)
    end
    HC.match(title, author, function(hb, sure)
        if not hb then
            UIManager:close(msg)
            return info(T(_("“%1” wasn't found on Hardcover."), title), 4)
        end
        got(hb.id, sure)
    end)
end

return M
