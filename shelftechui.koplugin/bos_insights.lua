--[[
Insights, from this device: KOReader's reading statistics (M.gather) and the
pieces the one Insights page (bos_insights_app) draws them with -- the days
you read (M.heatmap), when in the day (M.hours), the year's goal (M.goal,
Hardcover's when you're signed in there), when you'll finish the book you're
on (M.forecast). Your longest streak, best day and pages an hour are in
M.gather's answer too.
--]]

local logger = require("logger")
local T = require("ffi/util").template
local _ = require("gettext")

local Look = require("bos_look")
local BLACK, WHITE = Look.BLACK, Look.WHITE
local S = Look.S

local M = {}

local function withDB(fn)
    local DataStorage = require("datastorage")
    local lfs = require("libs/libkoreader-lfs")
    local path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    if not lfs.attributes(path, "mode") then return nil end
    local SQ3 = require("lua-ljsqlite3/init")
    local conn = SQ3.open(path)
    local ok, res = pcall(fn, conn)
    conn:close()
    if not ok then logger.warn("ShelfTechUI: insights query failed:", res) return nil end
    return res
end

local function dayKey(t) return os.date("%Y-%m-%d", t) end

--- Everything the page shows (cached for 10 minutes).
local cache = { at = 0 }
function M.gather()
    if cache.data and os.time() - cache.at < 600 then return cache.data end
    local d = { days = {}, hours = {}, weeks = 26 }
    for h = 0, 23 do d.hours[h] = 0 end
    local now = os.time()
    withDB(function(conn)
        local since = now - (d.weeks * 7 + 7) * 86400
        local res = conn:exec(string.format([[SELECT strftime('%%Y-%%m-%%d', start_time, 'unixepoch', 'localtime'),
            sum(min(duration, 120)) FROM page_stat_data WHERE start_time >= %d GROUP BY 1;]], since))
        if res and res[1] then
            for i = 1, #res[1] do d.days[res[1][i]] = tonumber(res[2][i]) or 0 end
        end
        res = conn:exec(string.format([[SELECT CAST(strftime('%%H', start_time, 'unixepoch', 'localtime') AS INTEGER),
            sum(min(duration, 120)) FROM page_stat_data WHERE start_time >= %d GROUP BY 1;]], now - 90 * 86400))
        if res and res[1] then
            for i = 1, #res[1] do d.hours[tonumber(res[1][i]) or 0] = tonumber(res[2][i]) or 0 end
        end
        -- records, over everything
        res = conn:exec([[SELECT strftime('%Y-%m-%d', start_time, 'unixepoch', 'localtime') AS day,
            sum(min(duration, 120)) FROM page_stat_data GROUP BY day ORDER BY day;]])
        local best, streak, longest, prev = 0, 0, 0, nil
        if res and res[1] then
            for i = 1, #res[1] do
                local secs = tonumber(res[2][i]) or 0
                best = math.max(best, secs)
                local y, m, dd = res[1][i]:match("(%d+)-(%d+)-(%d+)")
                local t = os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(dd), hour = 12 }
                if prev and math.floor((t - prev) / 86400 + 0.5) == 1 then streak = streak + 1 else streak = 1 end
                longest = math.max(longest, streak)
                prev = t
            end
        end
        d.best_day, d.longest = best, longest
        local row = conn:exec(string.format("SELECT count(*), sum(min(duration, 120)) FROM page_stat_data WHERE start_time >= %d;",
            now - 90 * 86400))
        local pages, secs = tonumber(row and row[1] and row[1][1]), tonumber(row and row[2] and row[2][1])
        if pages and secs and secs > 600 then d.pages_hr = math.floor(pages / secs * 3600 + 0.5) end
    end)
    -- the year's goal (a tap on it in Insights sets it), books finished this year
    d.goal = 24
    pcall(function()
        local v = require("bos_settings_store").get("reading_goal")
            or require("lib/bookshelf_settings_store").read("micromodule_reading_goal_yearly")
        if tonumber(v) then d.goal = tonumber(v) end
    end)
    d.done = 0
    pcall(function()
        local year = os.date("%Y")
        for _i, b in ipairs(require("bos_recs").library().books or {}) do
            if b.state == "finished" then
                local Repo = require("lib/bookshelf_book_repository")
                local on = Repo.finishedOn and Repo.finishedOn(b.filepath)
                if on and tostring(on):sub(1, 4) == year then d.done = d.done + 1 end
            end
        end
    end)
    -- the book you're on, and when you'll finish it
    pcall(function()
        for _i, e in ipairs(require("readhistory").hist or {}) do
            local f = require("bos_reading").forecastFile(e.file)
            if f then
                d.forecast = f
                d.forecast_title = (e.text or e.file:match("([^/]+)$") or ""):gsub("%.%w+$", "")
                break
            end
        end
    end)
    cache = { at = os.time(), data = d }
    return d
end

-- ---------------------------------------------------------------- drawing
-- (pieces of the one Insights page, bos_insights_app)

local function boxTitle(bb, x, y, w, left, right)
    Look.label(bb, left, x + S(10), y + S(6), w - S(20), S(18), 9)
    if right then Look.label(bb, right, x + S(10), y + S(6), w - S(20), S(18), 9, { align = "right" }) end
end
M.boxTitle = boxTitle

--- The days you read, as many weeks as fit `w` (small squares: blank, some,
--- a lot), with `right` in its title line. Returns its height.
function M.heatmap(bb, x, y, w, d, right)
    local cell, gap = S(11), S(2)
    local weeks = math.max(4, math.min(52, math.floor((w - S(20) + gap) / (cell + gap))))
    local h = S(30) + 7 * (cell + gap) + S(8)
    Look.box(bb, x, y, w, h, { shadow = Look.SHADOW })
    local read_days, maxs = 0, 1
    for _k, v in pairs(d.days) do maxs = math.max(maxs, v) end
    local now = os.time()
    local start = now - ((weeks - 1) * 7 + tonumber(os.date("%w", now))) * 86400
    for wk = 0, weeks - 1 do
        for wd = 0, 6 do
            local t = start + (wk * 7 + wd) * 86400
            if t <= now then
                local secs = d.days[dayKey(t)] or 0
                local cx = x + S(10) + wk * (cell + gap)
                local yy = y + S(28) + wd * (cell + gap)
                if secs > 0 then read_days = read_days + 1 end
                bb:paintRect(cx, yy, cell, cell, BLACK)
                if secs < math.max(1800, maxs * 0.45) then
                    bb:paintRect(cx + 1, yy + 1, cell - 2, cell - 2, WHITE)
                    if secs > 0 then
                        for k = 0, cell - 3, 2 do bb:paintRect(cx + 1, yy + 1 + k, cell - 2, 1, BLACK) end
                    end
                end
            end
        end
    end
    boxTitle(bb, x, y, w, T(require("gettext").ngettext("%1 day read in %2 weeks", "%1 days read in %2 weeks", read_days), read_days, weeks), right)
    return h
end

--- When in the day you read (the last 90 days), 24 bars.
function M.hours(bb, x, y, w, h, d)
    Look.box(bb, x, y, w, h, { shadow = Look.SHADOW })
    local maxh, peak = 0, 0
    for hr = 0, 23 do if d.hours[hr] > maxh then maxh, peak = d.hours[hr], hr end end
    local mostly
    if maxh > 0 then
        local function fmt(hr)
            local t = os.time{ year = 2000, month = 1, day = 1, hour = hr }
            return require("datetime").secondsToHour(t, G_reader_settings:isTrue("twelve_hour_clock"))
        end
        mostly = T(_("%1–%2"), fmt(peak), fmt((peak + 2) % 24))
    end
    boxTitle(bb, x, y, w, _("When you read"), mostly)
    local chart_y, chart_h = y + S(30), h - S(30) - S(26)
    local slot = (w - S(20)) / 24
    for hr = 0, 23 do
        local bh2 = maxh > 0 and math.max(S(2), math.floor(chart_h * d.hours[hr] / maxh)) or S(2)
        bb:paintRect(x + S(10) + math.floor(hr * slot), chart_y + chart_h - bh2, math.max(2, math.floor(slot) - S(1)), bh2, BLACK)
    end
    for _i, l in ipairs{ { 0, "12a" }, { 6, "6a" }, { 12, "12p" }, { 18, "6p" } } do
        Look.label(bb, l[2], x + S(10) + math.floor(l[1] * slot), chart_y + chart_h + S(5), S(40), S(16), 7)
    end
end

--- The year's goal: `done` of `goal` books, with where pace says you should
--- be.
function M.goal(bb, x, y, w, h, done, goal, from)
    local Page = require("bos_page")
    Look.box(bb, x, y, w, h, { shadow = Look.SHADOW })
    boxTitle(bb, x, y, w, T(_("%1 goal"), os.date("%Y")), from)
    local tw = require("ui/widget/textwidget"):new{ text = tostring(done), face = Page.serif(22, true) }
    tw:paintTo(bb, x + S(10), y + S(26))
    local bw_ = tw:getSize().w
    tw:free()
    Look.label(bb, T(_("of %1 books"), goal), x + S(16) + bw_, y + S(32), w - bw_ - S(26), S(22), 11, { keep_case = true })
    local by, barw = y + S(62), w - S(20)
    Look.slimTrack(bb, x + S(10), by, barw, S(12), math.min(1, done / math.max(1, goal)))
    local yday = tonumber(os.date("%j"))
    local px = x + S(10) + Look.LINE + math.floor((barw - 2 * Look.LINE) * yday / 365)
    bb:paintRect(px, by - S(4), math.max(2, S(2)), S(20), BLACK)
    local ahead = done - math.floor(goal * yday / 365 + 0.5)
    Look.label(bb, T(_("%1 · %2 weeks left"), ahead >= 0 and T(_("%1 ahead of pace"), ahead) or T(_("%1 behind pace"), -ahead),
        math.max(0, math.ceil((365 - yday) / 7))), x + S(10), y + h - S(22), w - S(20), S(16), 8, { color = Look.GRAY })
end

--- When you'll finish the book you're on.
function M.forecast(bb, x, y, w, h, d)
    local Page = require("bos_page")
    Look.box(bb, x, y, w, h, { shadow = Look.SHADOW })
    boxTitle(bb, x, y, w, _("Finish forecast"))
    if d.forecast and d.forecast.day_long then
        Page.wrap(bb, (d.forecast.day_long:gsub("^%l", string.upper)), Page.serif(18, true), x + S(10), y + S(28), w - S(20), 1, S(28))
        Look.label(bb, T("%1 · %2", d.forecast_title or "", require("bos_reading").hm(d.forecast.left_secs)),
            x + S(10), y + h - S(26), w - S(20), S(18), 8, { color = Look.GRAY })
    else
        Look.label(bb, _("Read a little more to see it."), x + S(10), y + S(34), w - S(20), S(40), 9, { color = Look.GRAY })
    end
end

return M
