--[[
Transfer: send books to the device (and take files off it) from any browser
on the same Wi-Fi. A small web server of ShelfTechUI's own, inside KOReader
(bos_transfer_server), with a page in ShelfTechUI's look (transfer/index.html).
It takes the place of the FilebrowserPlus plugin (and the File Browser program
it ran), keeping its settings: the folder, the port, the timer, on at start.

  Transfer.show()        the page: a QR code, the address and a code while
                         it's on, and its few settings; opening it turns it on
  Transfer.toggle()      on / off without the page (Quick Settings, gestures)
  Transfer.isRunning()

The QR code's address signs the phone in. Typed by hand, the address asks
for the 6-digit code on the page (a new one each time Transfer is turned
on), unless "Ask for a code" is off.

The address is this device's Wi-Fi one: taken from the wireless interface
(it used to be the first address KOReader listed, which on a Kindle can be
its USB network's, so the QR code led nowhere).
--]]

local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("gettext")

local Look = require("bos_look")
local Server = require("bos_transfer_server")
local BLACK, WHITE = Look.BLACK, Look.WHITE
local S = Look.S

local M = {}

local OLD_PID_FILE = "/tmp/filebrowserplus_koreader.pid" -- FilebrowserPlus's server, if one's still running

local function exists(path) return lfs.attributes(path, "mode") ~= nil end

--- Always here: the server is part of ShelfTechUI.

-- ---------------------------------------------------------------- settings

local function get(key, default)
    local v = G_reader_settings:readSetting("FilebrowserPlus_" .. key)
    if v == nil then return default end
    return v
end
local function set(key, value) G_reader_settings:saveSetting("FilebrowserPlus_" .. key, value) end

function M.port() return tonumber(get("port", 8080)) or 8080 end
function M.folder()
    local f = get("dataPath", nil)
    if f and f ~= "" then return f end
    return G_reader_settings:readSetting("home_dir") or require("apps/filemanager/filemanagerutil").getDefaultDir()
end
function M.autoStop() return tonumber(get("auto_stop_minutes", 30)) or 30 end
function M.noPassword() return get("allow_no_password", false) == true end

-- ---------------------------------------------------------------- the address

--- This device's address on the Wi-Fi: the wireless interface's IPv4 (the
--- first, when it has several), else any interface that isn't the USB
--- network's. Asked at most every 5 s.
local ip_cache = { at = 0 }
function M.ip()
    if os.time() - ip_cache.at < 5 and ip_cache.at > 0 then return ip_cache.ip end
    local best, other
    local ok, err = pcall(function()
        local NetInfo = require("ffi/netinfo")
        local ni = NetInfo:new()
        local list = ni:retrieve()
        ni:free()
        for _i, iface in ipairs(list) do
            local v4 = iface.ipv4 and iface.ipv4:match("^([%d%.]+)")
            if v4 and v4 ~= "127.0.0.1" and not v4:match("^169%.254%.") then
                local name = tostring(iface.name or "")
                if iface.wireless or name:match("^wlan") or name:match("^wl") then
                    best = best or v4
                elseif not name:match("^usb") and not name:match("^rndis") and not name:match("^lo") then
                    other = other or v4
                end
            end
        end
    end)
    if not ok then logger.warn("ShelfTechUI: transfer address:", err) end
    ip_cache.at, ip_cache.ip = os.time(), best or other
    return ip_cache.ip
end

function M.url(with_code, page)
    local ip = M.ip()
    if not ip then return nil end
    local port = M.port()
    local u = "http://" .. ip .. (port == 80 and "" or (":" .. port)) .. "/" .. (page or "")
    if with_code and M.code() then u = u .. "?k=" .. M.code() end
    return u
end

--- Hardcover's sign-in (bos_hardcover_ui): while `fn` is set, the page at
--- /hardcover takes an API key pasted in a browser and hands it to
--- fn(key, answer), which says answer(ok, name or why) when it's checked.
function M.hardcover(fn) Server.setKeyTaker(fn) end

-- ---------------------------------------------------------------- the server

local code -- this time's code (nil: none asked)
function M.code() return Server.running() and code or nil end

function M.isRunning() return Server.running() ~= nil end

-- The Kindle's firewall drops connections from other devices: Transfer's
-- port is let through while it's on (as KOReader's own servers do), with
-- three things a Kindle does handled:
--   * the rule goes first in the list (one added at the end can come after
--     a rule that drops everything, and never be reached);
--   * some Kindles' firewall has no "conntrack" (the usual rule is then
--     refused): a plain rule for the port instead;
--   * the Kindle loads its firewall again when Wi-Fi reconnects or it wakes,
--     which takes the rule away: looked at again then (M.onNetwork) and every
--     minute while Transfer is on, and put back if it's gone.
local IPT
local function iptables()
    if not IPT then
        IPT = "iptables"
        for _i, p in ipairs({ "/usr/sbin/iptables", "/sbin/iptables", "/bin/iptables" }) do
            if exists(p) then IPT = p break end
        end
    end
    return IPT
end
local function sh(args)
    local r = os.execute(iptables() .. " " .. args .. " >/dev/null 2>&1")
    return r == 0 or r == true
end
local function rules(port)
    return {
        { "INPUT", ("-p tcp --dport %d -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT"):format(port), ("-p tcp --dport %d -j ACCEPT"):format(port) },
        { "OUTPUT", ("-p tcp --sport %d -m conntrack --ctstate ESTABLISHED -j ACCEPT"):format(port), ("-p tcp --sport %d -j ACCEPT"):format(port) },
    }
end
local fw_port -- the port let through now (nil: none)

--- Is the port still let through? (`-C` asks; a Kindle whose iptables is too
--- old for it answers no, and the rule is just put back.)
local function fwPresent(port)
    local r = rules(port)[1]
    return sh("-C INPUT " .. r[2]) or sh("-C INPUT " .. r[3])
end

local function firewall(open)
    if not Device:isKindle() then return true end
    local port = fw_port or M.port()
    -- ours go first (left by an earlier run or an older version too)
    for _i, r in ipairs(rules(port)) do
        for k = 2, 3 do
            for _n = 1, 6 do if not sh("-D " .. r[1] .. " " .. r[k]) then break end end
        end
    end
    fw_port = nil
    if not open then return true end
    port = M.port()
    local ok = true
    for _i, r in ipairs(rules(port)) do
        if not (sh("-I " .. r[1] .. " 1 " .. r[2]) or sh("-I " .. r[1] .. " 1 " .. r[3])) then ok = false end
    end
    fw_port = port
    if not ok then logger.warn("ShelfTechUI: transfer: the Kindle's firewall didn't take the rule for port", port) end
    return ok
end

local function fwCheck()
    if not (fw_port and Server.running()) then return end
    if not fwPresent(fw_port) then
        logger.info("ShelfTechUI: transfer: the Kindle's firewall was reloaded; opening port", fw_port, "again")
        firewall(true)
    end
    UIManager:scheduleIn(60, fwCheck)
end

--- Wi-Fi came back, or the device woke: the firewall may have been loaded
--- again.
function M.onNetwork()
    if not (Device:isKindle() and fw_port and Server.running()) then return end
    UIManager:scheduleIn(2, function() pcall(function()
        if not fwPresent(fw_port) then firewall(true) end
    end) end)
end

--- FilebrowserPlus's server, if one is still running from before: it holds
--- the port.
local function stopOldServer()
    local f = io.open(OLD_PID_FILE, "r")
    if not f then return end
    local pid = f:read("*n")
    f:close()
    if pid and exists("/proc/" .. pid) then
        os.execute("kill " .. pid .. " 2>/dev/null")
        for _i = 1, 10 do
            if not exists("/proc/" .. pid) then break end
            require("ffi/util").usleep(100000)
        end
        if exists("/proc/" .. pid) then os.execute("kill -9 " .. pid .. " 2>/dev/null") end
    end
    os.remove(OLD_PID_FILE)
end

-- While Transfer is on, the Wi-Fi is kept awake. An e-reader's Wi-Fi dozes
-- between page turns to save the battery, and a dozing one can miss the
-- first knock of a device that hasn't talked to it before (a phone that
-- just scanned the code), which then says the page can't be reached. So:
-- power saving off for the Wi-Fi while Transfer is on (back on after), and
-- a few bytes to the router every few seconds.
local function wifiName()
    local name
    pcall(function()
        local NetInfo = require("ffi/netinfo")
        local ni = NetInfo:new()
        for _i, iface in ipairs(ni:retrieve()) do
            local n = tostring(iface.name or "")
            if iface.ipv4 and (iface.wireless or n:match("^wl")) then name = name or n end
        end
        ni:free()
    end)
    return name
end

local function gateway()
    local f = io.open("/proc/net/route", "r")
    if not f then return nil end
    local gw
    for line in f:lines() do
        local dest, hex = line:match("^%S+%s+(%x+)%s+(%x+)")
        if dest == "00000000" and hex and hex ~= "00000000" and #hex == 8 then
            -- (little-endian, as the kernel prints it)
            gw = string.format("%d.%d.%d.%d", tonumber(hex:sub(7, 8), 16), tonumber(hex:sub(5, 6), 16),
                tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(1, 2), 16))
            break
        end
    end
    f:close()
    return gw
end

local awake = {}
local function nudge()
    if not M.isRunning() then return end
    pcall(function()
        awake.gw = awake.gw or gateway()
        if not awake.gw then return end
        awake.udp = awake.udp or require("socket").udp()
        awake.udp:settimeout(0)
        awake.udp:sendto("stui", awake.gw, 9)
    end)
    UIManager:scheduleIn(4, nudge)
end

local function keepAwake(on)
    UIManager:unschedule(nudge)
    if on then
        awake.gw = nil
        if Device:isKindle() or Device:isKobo() or Device:isPocketBook() or Device:isCervantes() or Device:isRemarkable() then
            awake.iface = wifiName()
            if awake.iface and awake.iface:match("^[%w_%-]+$") then
                os.execute(string.format("(iw dev %s set power_save off || iwconfig %s power off) >/dev/null 2>&1", awake.iface, awake.iface))
            end
        end
        nudge()
    else
        if awake.iface then
            os.execute(string.format("(iw dev %s set power_save on || iwconfig %s power on) >/dev/null 2>&1", awake.iface, awake.iface))
            awake.iface = nil
        end
        if awake.udp then pcall(function() awake.udp:close() end) awake.udp = nil end
    end
end

--- The Wi-Fi network's name, when the device tells (nil otherwise).
function M.network()
    -- (bos_status asks a Kindle in the background: its Wi-Fi service can
    -- take seconds to answer)
    return require("bos_status").networkName()
end

local stop_at
local function autoStopCheck()
    if not M.isRunning() or not stop_at then return end
    -- never in the middle of a file coming in or going out
    if os.time() >= stop_at and not Server.busy() and os.time() - Server.lastActivity() > 30 then
        M.stop(true)
        pcall(function() require("ui/widget/notification"):notify(_("Transfer turned itself off")) end)
        return
    end
    UIManager:scheduleIn(math.min(60, math.max(5, stop_at - os.time())), autoStopCheck)
end

local function armAutoStop()
    UIManager:unschedule(autoStopCheck)
    local m = M.autoStop()
    stop_at = m > 0 and (os.time() + m * 60) or nil
    if stop_at then autoStopCheck() end
end

--- Minutes until it turns itself off (nil: it won't).
function M.minutesLeft()
    if not stop_at then return nil end
    return math.max(1, math.ceil((stop_at - os.time()) / 60))
end

-- Books that came in: home sees them (once the sending has stopped for a
-- moment, so a dozen books make one refresh, not twelve).
local received = {}
local function refreshLibrary()
    if Server.busy() then UIManager:scheduleIn(2, refreshLibrary) return end
    local n = #received
    received = {}
    pcall(function()
        local Repo = require("lib/bookshelf_book_repository")
        if Repo.invalidateWalkCache then Repo.invalidateWalkCache() end
        if Repo.invalidateLightMeta then Repo.invalidateLightMeta() end
    end)
    pcall(function() require("bos_recs").invalidate() end)
    pcall(function() require("bos_home").refresh() end)
    if n > 0 then
        pcall(function() require("ui/widget/notification"):notify(n == 1 and _("1 book received") or T(_("%1 books received"), n)) end)
    end
end

local function onReceived(path)
    table.insert(received, path)
    M.status = T(_("Received: %1"), (path:match("([^/]+)$") or path))
    if M._page then M._page:refresh("ui") end
    UIManager:unschedule(refreshLibrary)
    UIManager:scheduleIn(2, refreshLibrary)
    armAutoStop() -- (in use: the timer starts again)
end

local function onChange()
    UIManager:unschedule(refreshLibrary)
    UIManager:scheduleIn(2, refreshLibrary)
end

function M.start()
    if M.isRunning() then
        if not stop_at then armAutoStop() end
        return true
    end
    local folder = M.folder()
    if not exists(folder) then
        os.execute("mkdir -p '" .. folder:gsub("'", "'\\''") .. "'")
        if not exists(folder) then return false, T(_("The folder %1 can't be made."), folder) end
    end
    stopOldServer()
    code = nil
    if not M.noPassword() then
        math.randomseed(os.time() + math.floor(os.clock() * 1e6))
        code = string.format("%06d", math.random(0, 999999))
    end
    local device = ""
    pcall(function() device = Device.model or "" end)
    local ok, why = Server.start{ root = folder, port = M.port(), code = code, device = device,
        on_received = onReceived, on_change = onChange,
        on_visit = function(ip)
            M.status = T(_("Opened from %1"), ip)
            if M._page then M._page:refresh("ui") end
        end }
    if not ok then
        code = nil
        if why == "busy" then
            return false, T(_("Port %1 is in use by something else. Choose another in Transfer's settings."), M.port())
        end
        return false, T(_("Transfer couldn't start: %1"), tostring(why))
    end
    local fw_ok = firewall(true)
    keepAwake(true)
    M.status = nil
    if not fw_ok then M.status = _("The Kindle's firewall may block other devices: see Transfer's tips.") end
    UIManager:unschedule(fwCheck)
    if Device:isKindle() then UIManager:scheduleIn(60, fwCheck) end
    armAutoStop()
    logger.info("ShelfTechUI: transfer on port", M.port(), "for", folder)
    return true
end

function M.stop(quiet)
    UIManager:unschedule(autoStopCheck)
    stop_at = nil
    if M.isRunning() then
        Server.stop()
        UIManager:unschedule(fwCheck)
        firewall(false)
        keepAwake(false)
    end
    code = nil
    M.status = nil
    if not quiet then
        pcall(function() require("ui/widget/notification"):notify(_("Transfer is off")) end)
    end
    if M._page then M._page:refresh("ui") end
end

function M.toggle()
    if M.isRunning() then return M.stop() end
    local ok, why = M.start()
    local InfoMessage = require("ui/widget/infomessage")
    if not ok then
        UIManager:show(InfoMessage:new{ text = why, icon = "notice-warning" })
        return
    end
    local url = M.url()
    UIManager:show(InfoMessage:new{ timeout = 5,
        text = url and (T(_("Transfer is on.\n%1"), url) .. (M.code() and ("\n" .. T(_("Code: %1"), M.code())) or ""))
            or _("Transfer is on. Connect to Wi-Fi to use it.") })
end

--- At start: on, if it's set to be.
function M.resume()
    stopOldServer()
    if get("autostart", false) == true and not M.isRunning() then M.start() end
end

local AUTO_STOPS = { { 15, _("15 min") }, { 30, _("30 min") }, { 60, _("1 hour") }, { 0, _("Never") } }

local function pickFolder(done)
    require("bos_folders").choose(M.folder(), function(path)
        set("dataPath", path)
        done()
    end, _("Folder to share"))
end

local function askPort(done)
    local InputDialog = require("ui/widget/inputdialog")
    local dlg
    dlg = InputDialog:new{
        title = _("Port"),
        description = _("The number after the colon in the address. 8080 works everywhere; 80 (no number to type) needs a device that allows it."),
        input = tostring(M.port()), input_type = "number",
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dlg) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local v = tonumber(dlg:getInputText())
                if v and v > 0 and v < 65536 then
                    set("port", math.floor(v))
                    UIManager:close(dlg)
                    done()
                end
            end },
        } },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

--- Changing a setting restarts a running server, so it takes effect at once.
local function apply(page, change)
    local was = M.isRunning()
    if was then M.stop(true) end
    change()
    if was then
        local ok, why = M.start()
        if not ok then
            UIManager:show(require("ui/widget/infomessage"):new{ text = why, icon = "notice-warning" })
        end
    end
    if not page.closed then page:refresh("ui") end
end

function M.show()
    if M._page then return end
    local Page = require("bos_page")
    local InfoMessage = require("ui/widget/infomessage")
    local function phoneHelp()
        UIManager:show(InfoMessage:new{ text = _("When the page opens, this screen says \"Opened from…\". If it never does, the phone isn't reaching this device:\n\n1. Turn off any VPN on the phone (on a Pixel, \"VPN by Google\" too: Settings › Network & internet › VPN).\n2. The phone must be on the same Wi-Fi as this device (not mobile data, not a guest network).\n3. iPhone: use Safari, or allow your browser in Settings › Privacy & Security › Local Network.\n4. Type the address into the browser instead of scanning.\n5. Some routers keep Wi-Fi devices apart (\"client isolation\", \"AP isolation\"): turn that off, or use a computer.") .. (Device:isKindle() and _("\n6. Kindle: turn Transfer off and on again (that opens the Kindle's firewall afresh).") or "") })
    end
    -- opening the page is asking for it: on at once
    -- (the page shows first, "Starting…"; the server starts just after)
    local why
    local starting = not M.isRunning()

    local qr_cache = {}
    -- The card's look (Material-like): each part of it in its own rounded,
    -- outlined box on white -- the state with its switch, the QR code in a
    -- square of its own beside the address and code, the help line, the
    -- settings -- and keys as rounded pills.
    local R = S(18)                           -- a section's corners
    local LINE = math.max(1, S(1))
    local function box(bb, x, y, w, h, opts)
        opts = opts or {}
        local r = math.min(opts.r or R, math.floor(math.min(w, h) / 2))
        bb:paintRoundedRect(x, y, w, h, opts.fill or WHITE, r)
        local bw = opts.border
        if bw == nil then bw = LINE end
        if bw then bb:paintBorder(x, y, w, h, bw, opts.color or BLACK, r) end
    end
    -- a pill key: filled (the main action) or outlined; returns its rect
    local function pill(bb, x, y, w, h, text, filled)
        box(bb, x, y, w, h, { r = math.floor(h / 2), fill = filled and BLACK or WHITE,
            border = (not filled) and math.max(1, S(2)) or false })
        Look.label(bb, text, x, y, w, h, 12, { align = "center", color = filled and WHITE or BLACK })
        return Geom:new{ x = x, y = y, w = w, h = h }
    end
    local function draw(self, bb, y, w)
        local x = self.pad
        local on = M.isRunning()
        local url = on and M.url(true)
        local shown = on and M.url()
        local inset = S(16)
        local gap = S(12)

        -- 1. the state, and the switch
        local sh = S(64)
        box(bb, x, y, w, sh)
        local state = starting and _("Starting…") or (on and _("On") or _("Off"))
        local left = on and M.minutesLeft()
        if on and left then state = T(_("On · off in %1 min"), left) end
        local bw = S(132)
        Look.label(bb, state, x + inset, y, w - bw - 3 * inset, sh, 15)
        local r = pill(bb, x + w - bw - inset, y + math.floor((sh - S(40)) / 2), bw, S(40),
            on and _("Turn off") or _("Turn on"), not on)
        self:hit(r, function()
            if M.isRunning() then M.stop(true) else
                local ok, err = M.start()
                if not ok then UIManager:show(InfoMessage:new{ text = err, icon = "notice-warning" }) end
            end
            self:refresh("ui")
        end)
        y = y + sh + gap

        -- 2. connecting: the QR code in its own square, the address and code
        local card_h = S(232)
        box(bb, x, y, w, card_h)
        local q = S(176)
        local qpad = S(10)
        local qx, qy = x + inset, y + math.floor((card_h - q - 2 * qpad) / 2)
        box(bb, qx, qy, q + 2 * qpad, q + 2 * qpad, { r = S(14), fill = WHITE })
        local tx = qx + q + 2 * qpad + S(18)
        local tw = x + w - inset - tx
        if url then
            if qr_cache.url ~= url then
                if qr_cache.widget then qr_cache.widget:free() end
                local ok, QRWidget = pcall(require, "ui/widget/qrwidget")
                qr_cache.widget = ok and QRWidget:new{ text = url, width = q, height = q } or nil
                qr_cache.url = url
            end
            if qr_cache.widget then qr_cache.widget:paintTo(bb, qx + qpad, qy + qpad) end
            Look.label(bb, _("Scan, or type in a browser"), tx, y + S(18), tw, S(20), 10, { color = Look.GRAY })
            Page.wrap(bb, shown, Page.serif(19, true), tx, y + S(42), tw, 3, S(26))
            -- (the network's name, when the device tells: the phone must be on this one)
            if qr_cache.net == nil then qr_cache.net = M.network() or false end
            Look.label(bb, qr_cache.net and T(_("Phone on Wi-Fi: %1"), qr_cache.net) or _("Same Wi-Fi as this device"),
                tx, y + S(124), tw, S(20), 10, { color = Look.GRAY, keep_case = qr_cache.net and true or nil })
            if M.code() then
                -- typed in instead of scanning: the browser asks for this,
                -- on a white chip of its own
                Look.label(bb, _("Code"), tx, y + S(150), tw, S(20), 10, { color = Look.GRAY })
                local big = require("ui/widget/textwidget"):new{ text = M.code(), face = Page.serif(24, true), fgcolor = BLACK }
                local bsz = big:getSize()
                box(bb, tx, y + S(172), bsz.w + S(24), bsz.h + S(8), { r = S(10), fill = WHITE })
                big:paintTo(bb, tx + S(12), y + S(176))
                big:free()
            end
        else
            local msg
            if starting then msg = _("Starting the server…")
            elseif not on then msg = why or _("Transfer is off. Turn it on to get an address.")
            else msg = _("No Wi-Fi address yet. Connect to Wi-Fi: the address appears here.") end
            Page.wrap(bb, msg, Page.serif(16, false, true), tx, y + S(50), tw, 6, S(25))
        end
        y = y + card_h + gap

        -- 3. what's coming in, or the usual reasons a phone can't reach it
        local th = S(40)
        if on and M.status then
            box(bb, x, y, w, th)
            Look.label(bb, M.status, x + inset, y, w - 2 * inset, th, 10, { keep_case = true })
        else
            box(bb, x, y, w, th)
            local tip = on and (_("Phone can't open it? Same Wi-Fi, and any VPN off") .. "  \u{203A}")
                or (_("A phone can't open it?") .. "  \u{203A}")
            Look.label(bb, tip, x + inset, y, w - 2 * inset, th, 10, { color = Look.GRAY })
            self:hit(Geom:new{ x = x, y = y, w = w, h = th }, function() phoneHelp() end)
        end
        y = y + th + gap

        -- 4. the settings, each a row: NAME ........ (value)
        local rh = S(44)
        local rows_h = 3 * rh + S(40) + 2 * S(8)
        box(bb, x, y, w, rows_h)
        local ry = y + S(8)
        local function row(name, value, fn, last)
            Look.label(bb, name, x + inset, ry, w * 0.5 - inset, rh, 12)
            local vw = math.max(S(100), Look.textWidth(Look.case(value), 11) + S(28))
            vw = math.min(vw, math.floor(w * 0.5) - inset)
            box(bb, x + w - inset - vw, ry + S(7), vw, rh - S(14), { r = math.floor((rh - S(14)) / 2), fill = WHITE })
            Look.label(bb, value, x + w - inset - vw, ry + S(7), vw, rh - S(14), 11, { align = "center" })
            self:hit(Geom:new{ x = x, y = ry, w = w, h = rh }, fn)
            if not last then bb:paintRect(x + inset, ry + rh, w - 2 * inset, 1, Look.LIGHT) end
            ry = ry + rh
        end
        local folder = M.folder()
        row(_("Opens in"), #folder > 22 and ("…" .. folder:sub(-21)) or folder, function()
            pickFolder(function() apply(self, function() end) end)
        end)
        local stops = {}
        for _i, a in ipairs(AUTO_STOPS) do stops[a[1]] = a[2] end
        row(_("Turns itself off after"), stops[M.autoStop()] or T(_("%1 min"), M.autoStop()), function()
            local cur, nxt = M.autoStop(), AUTO_STOPS[1][1]
            for i, a in ipairs(AUTO_STOPS) do
                if a[1] == cur then nxt = AUTO_STOPS[i % #AUTO_STOPS + 1][1] end
            end
            set("auto_stop_minutes", nxt)
            if M.isRunning() then armAutoStop() end
            self:refresh("ui")
        end)
        row(_("Ask for a code"), M.noPassword() and _("No") or _("Yes"), function()
            -- (a plain switch: what turning it off means is said below it)
            local off = not M.noPassword()
            apply(self, function() set("allow_no_password", off) end)
        end, true)
        Page.wrap(bb, M.noPassword()
            and _("Without a code, anyone on this Wi-Fi can open the page: it stays inside the folder it opens in.")
            or _("With a code, the page can reach every folder on the device."),
            Page.serif(12, false, true), x + inset, ry, w - 2 * inset, 2, S(18), Look.GRAY)
        return y + rows_h
    end

    local page
    -- a large card over Home (or wherever it was opened), not a whole screen
    page = Page:new{ caption = _("Transfer"), draw = draw, card = { h = S(650), radius = S(26) },
        on_close = function()
            M._page = nil
            if qr_cache.widget then qr_cache.widget:free() end
        end,
        on_more = function(self, rect)
            require("bos_ui").openList({
                { text = _("A phone can't open it?"), callback = function() phoneHelp()
                end },
                -- (set once and left: here, not on the card)
                { text = T(_("Port: %1"), M.port()), callback = function()
                    askPort(function() apply(self, function() end) end)
                end },
                { text = T(_("On when KOReader starts: %1"), get("autostart", false) == true and _("Yes") or _("No")),
                  callback = function()
                    set("autostart", not (get("autostart", false) == true))
                end },
                { text = _("About Transfer"), callback = function()
                    UIManager:show(InfoMessage:new{ text = _("Transfer is a small web server inside KOReader, on only while you want it: a browser on the same Wi-Fi can send books, download them and delete them. The page opens in the folder you choose and, while a code is asked for, can go to any folder on the device (and show hidden ones). Nothing goes over the internet. It takes the place of FilebrowserPlus, keeping its folder, port and timer.") })
                end },
            }, rect)
        end }
    M._page = page
    page:show()
    -- the minutes count down while the page is open
    local function tick()
        if M._page ~= page then return end
        page:refresh("ui")
        UIManager:scheduleIn(60, tick)
    end
    UIManager:scheduleIn(60, tick)
    if starting then
        UIManager:nextTick(function()
            local ok, err = M.start()
            starting = false
            why = not ok and err or nil
            if M._page == page then page:refresh("ui") end
            if not ok and err then UIManager:show(InfoMessage:new{ text = err, icon = "notice-warning" }) end
        end)
    end
end

return M
