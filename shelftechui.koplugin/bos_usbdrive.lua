--[[
USB drive on a Kindle, without leaving KOReader by hand.

KOReader lives on the partition a computer takes over in USB drive mode, so it
can't stay open meanwhile (KOReader's own launcher holds the Kindle's USB
drive mode back while it runs). So: what's open is saved, KOReader closes, the
Kindle's own USB drive mode takes over, and when the computer lets go
(ejected, or unplugged) KOReader starts again by itself (usbdrive.sh, from a
copy in /var/tmp), back where you were.

  * Plugged in: asked once each time ("USB drive" / "Just charge"), only
    when it's a computer (or straight into USB drive mode, usb_ask "drive"). What it's plugged into is told by the USB port
    (a computer talks to it: the port is "configured", at a speed; a charger
    only gives power) and by the charger's own report (SDP/CDP: a computer,
    DCP: a wall charger); when neither says, it asks as before. What was
    seen is written to koreader/stui_usbprobe.log. Settings → Device →
    Plugged into a computer: ask, USB drive without asking, or nothing.
  * Any time: the USB drive control (Quick Settings tile, home chip), its
    row in Settings, and a gesture action.

Kindle only (Kobo has KOReader's own USB storage).

  M.available()
  M.start(ask)     ask: show the question first
  M.onPlugged()    the device started charging
--]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Store = require("bos_settings_store")

local M = {}

local PLUGIN_DIR = (debug.getinfo(1, "S").source:gsub("^@(.*)/[^/]*$", "%1"))

function M.available()
    return Device:isKindle() or os.getenv("STUI_USBDRIVE_TEST") ~= nil
end

-- Whether a cable is in: the kernel's charger and USB port files (any power
-- supply but the battery online, or the port configured by a computer).
-- KOReader's isCharging asks the Kindle's power service, which can take ten
-- seconds to answer while USB is being set up; only where there are no such
-- files is it asked.
local function plugged()
    local found = false
    local okL, lfs = pcall(require, "libs/libkoreader-lfs")
    local function read(path)
        local f = io.open(path, "r")
        if not f then return nil end
        local v = f:read("*l")
        f:close()
        return v
    end
    if okL and not os.getenv("STUI_USBDRIVE_TEST") then
        local on = false
        pcall(function()
            for name in lfs.dir("/sys/class/power_supply") do
                if name ~= "." and name ~= ".." then
                    local dir = "/sys/class/power_supply/" .. name
                    local t = read(dir .. "/type")
                    local o = read(dir .. "/online")
                    if t and o then
                        found = true
                        if o == "1" and t ~= "Battery" and t ~= "USB_WET" then on = true end
                    end
                end
            end
            for name in lfs.dir("/sys/class/udc") do
                if name ~= "." and name ~= ".." then
                    local st = read("/sys/class/udc/" .. name .. "/state")
                    if st then
                        found = true
                        if st == "configured" then on = true end
                    end
                end
            end
        end)
        if found then return on end
    end
    local ok, on = pcall(function() return Device:getPowerDevice():isCharging() end)
    return ok and on
end

--- KOReader's folder (koreader.sh runs it from there).
local function koDir()
    return os.getenv("KOREADER_DIR") or require("libs/libkoreader-lfs").currentdir()
end

--- The flags KOReader was started with that it should start with again.
local function flags()
    if os.getenv("STOP_FRAMEWORK") == "yes" then return "--framework_stop" end
    return ""
end

local function shq(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

--- The helper, copied out of the shared partition and started on its own.
function M.launchHelper()
    local src = PLUGIN_DIR .. "/usbdrive.sh"
    local dst = os.getenv("STUI_USBDRIVE_TMP") or "/var/tmp/stui_usbdrive.sh"
    local fi = io.open(src, "rb")
    if not fi then return false, "no helper" end
    local body = fi:read("*a")
    fi:close()
    local fo = io.open(dst, "wb")
    if not fo then return false, "can't write " .. dst end
    fo:write(body)
    fo:close()
    os.execute("chmod 755 " .. shq(dst))
    -- (twice in the background: it outlives KOReader and its launcher)
    local cmd = string.format("sh -c %s </dev/null >/dev/null 2>&1",
        shq(string.format("sh %s %s %s </dev/null >/dev/null 2>&1 &", shq(dst), shq(koDir()), flags())))
    local r = os.execute(cmd)
    return r == 0 or r == true
end

--- Save, start the helper, close KOReader.
function M.go()
    local ok, why = M.launchHelper()
    if not ok then
        logger.warn("ShelfTechUI: USB drive helper didn't start:", why)
        UIManager:show(require("ui/widget/infomessage"):new{
            text = _("USB drive mode couldn't start. Close KOReader and plug the cable in again."), timeout = 5 })
        return
    end
    logger.info("ShelfTechUI: closing KOReader for USB drive mode")
    if M._test_quit then return M._test_quit() end
    M._going = true   -- (the closing screen says where KOReader is going)
    UIManager:flushSettings()
    UIManager:broadcastEvent(require("ui/event"):new("Close"))
    UIManager:quit(0)
end

function M.start(ask)
    if not M.available() then return end
    if not plugged() then
        UIManager:show(require("ui/widget/infomessage"):new{
            text = _("Plug the Kindle into the computer first, then choose USB drive."), timeout = 4 })
        return
    end
    if ask == false then return M.go() end
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = _("Use as a USB drive?\n\nKOReader closes while the computer has the Kindle, and opens again by itself when you eject it, where you were."),
        ok_text = _("USB drive"),
        ok_callback = function() M.go() end,
    })
end

-- ---------------------------------------------------------------- computer or charger?

-- What the kernel says about the USB port and the charger, as "path=value"
-- lines (one shell, a few small files).
local PROBE = [[
for f in /sys/class/udc/*/state /sys/class/udc/*/current_speed \
         /sys/class/power_supply/*/type /sys/class/power_supply/*/usb_type /sys/class/power_supply/*/real_type \
         /sys/class/power_supply/*/online /sys/class/power_supply/*/charge_type /sys/class/power_supply/*/charger_type \
         /sys/class/power_supply/*/chg_type /sys/devices/platform/charger/charger_type /sys/devices/platform/charger/type; do
  [ -r "$f" ] && echo "$f=$(head -c 120 "$f" 2>/dev/null | tr '\n' ' ')"
done 2>/dev/null
]]

function M.probe()
    if os.getenv("STUI_USB_PROBE") then return os.getenv("STUI_USB_PROBE") end
    local okP, out = pcall(function()
        local f = io.popen(PROBE)
        if not f then return "" end
        local s2 = f:read("*a") or ""
        f:close()
        return s2
    end)
    return okP and out or ""
end

--- "computer" | "charger" | nil (can't tell), from the probe's lines.
function M.classify(text)
    local computer, charger = false, false
    for line in tostring(text or ""):gmatch("[^\n]+") do
        local path, value = line:match("^(.-)=(.*)$")
        if path then
            value = value:gsub("%s+$", "")
            local low = value:lower()
            -- the selected one of a list ("Unknown [SDP] DCP CDP") or the value
            local sel = (value:match("%[([^%]]+)%]") or value):upper()
            if path:match("/udc/.*/state$") then
                if low == "configured" or low == "addressed" then computer = true end
            elseif path:match("/udc/.*/current_speed$") then
                if low ~= "" and low ~= "unknown" then computer = true end
            elseif path:match("usb_type$") or path:match("/type$") or path:match("real_type$")
                    or path:match("charger_type$") or path:match("chg_type$") then
                if sel:match("SDP") or sel:match("CDP") or sel == "USB" and path:match("usb_type$") then computer = true
                elseif sel:match("DCP") or sel:match("MAINS") or sel:match("^AC") or sel:match("WALL") or sel:match("ADAPTER") then charger = true end
            end
        end
    end
    if computer then return "computer" end
    if charger then return "charger" end
    return nil
end

--- What was seen, kept beside KOReader (to be read over USB), the latest last.
local function note(what, text)
    pcall(function()
        local path = require("datastorage"):getDataDir() .. "/stui_usbprobe.log"
        local lfs = require("libs/libkoreader-lfs")
        local size = lfs.attributes(path, "size") or 0
        local f = io.open(path, size > 30000 and "w" or "a")
        if not f then return end
        f:write(os.date("%Y-%m-%d %H:%M:%S"), "  ", what, "\n", text, "\n")
        f:close()
    end)
    logger.info("ShelfTechUI: USB plugged in:", what)
end

--- Plugged in: the question (unless turned off), once per plugging in, if
--- it's (or may be) a computer.
function M.onPlugged()
    if not M.available() or Store.get("usb_ask") == false then return end
    -- (the event can come twice: asked once)
    if M._asking then return end
    M._asking = true
    -- (a computer takes a moment to talk to the port: looked at soon, and
    -- again a few times; a computer is asked about as soon as it shows, a
    -- charger is only taken as one once it says so or 4 s have passed)
    local looks = { 0.4, 0.8, 1.3, 1.5 }   -- the waits between looks (4 s in all)
    local n, last_text, last_kind = 0, "", nil
    local function look()
        n = n + 1
        if not plugged() then M._asking = false return end
        local text = M.probe()
        local kind = M.classify(text)
        last_text, last_kind = text, kind or last_kind
        local t = 0
        for i = 1, n do t = t + looks[i] end
        if kind == "computer" then
            M._asking = false
            note(T("computer (%1 s)", t), text)
            if Store.get("usb_ask") == "drive" then return M.go() end
            return M.ask()
        end
        if n < #looks and (kind ~= "charger" or n < 3) then
            return UIManager:scheduleIn(looks[n + 1], look)
        end
        M._asking = false
        note((last_kind or "can't tell") .. T(" (%1 s)", t), last_text)
        if last_kind == "charger" then return end
        M.ask()
    end
    UIManager:scheduleIn(looks[1], look)
end

--- The question: USB drive, or just charge.
function M.ask()
    do
        if not plugged() then return end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dlg
        dlg = ButtonDialog:new{
            title = _("Plugged in"),
            title_align = "center",
            buttons = {
                { { text = _("USB drive"), callback = function() UIManager:close(dlg) M.go() end } },
                { { text = _("Just charge"), callback = function() UIManager:close(dlg) end } },
                { { text = _("Always USB drive, without asking"), callback = function()
                    UIManager:close(dlg)
                    Store.set("usb_ask", "drive")
                    M.go()
                end } },
            },
        }
        M._dialog = dlg
        UIManager:show(dlg)
    end
end

--- Unplugged: the question goes.
function M.onUnplugged()
    if M._dialog then pcall(function() UIManager:close(M._dialog) end) M._dialog = nil end
end

return M
