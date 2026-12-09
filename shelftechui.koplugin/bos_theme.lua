--[[
ShelfTechUI's themes: the whole interface in one of three looks. A theme is
a table of design decisions that bos_look (and the few screens that draw for
themselves) read instead of fixed values, so a theme costs nothing extra to
draw. The book's own page is never themed: it keeps your reading font.

  retro      cassette futurism (a Pip-Boy's terminal): VT323 pixel capitals
             for controls, monospaced text, chamfered frames, scanlines,
             segmented meters, a block cursor after titles
  modern     plain and clear: black 2px outlines on rounded cards with a grey
             lift, pill tracks with a round handle, sans-serif in plain case
  tome       a gothic tome: ornate double-ruled frames with corner pieces,
             blackletter titles, small capitals, engraved double rules,
             a hatched groove, a ribbon handle, the page block at the edge

(A stored "scifi" reads as Retro; "fantasy", "rustic" and "book" as Tome.)

The theme is read once, when KOReader starts (Settings → Themes asks to
restart after a change). Wrapped's cards always draw in the classic look
(bos_look.classic), so the phone's page shows the same cards.

Fields:
  chrome     the face for controls: "infont" (KOReader's), or a .ttf in fonts/
  display    the face for titles (page captions, Settings' titles); nil: chrome
  size       the chrome face's size against KOReader's (VT323 is small)
  upper      controls in capitals
  serif      book-title faces { regular, bold, italic, bolditalic } (nil: Noto Serif)
  text       the reading-UI face (lists, rows, Bookshelf's home, dialogs), same
             shape (nil: Bookshelf's chosen font); a name with a "/" is
             KOReader's own font
  cursor     a prompt before page titles and a block cursor after
  line       outline width (unscaled px)
  frame      round | chamfer | ornate
  radius     corner radius (round), the cut (chamfer)
  shadow     soft | none | pages
  shade      the shadow's colour
  ink        outlines;  paper: box fill;  press: a pressed or "on" key
  band       title-strip decoration: stripes | none | double
  fill       a bar's empty part: stripes | solid | hatch | segments
  track      stripes | pill | ribbon | segments
  knob       square | round | ribbon | bar
  glyph      icon stroke weight (1 = retro)
--]]

local Blitbuffer = require("ffi/blitbuffer")
local _ = require("gettext")

local B, W = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

local M = {}

M.ORDER = { "retro", "modern", "tome" }

-- (themes folded into these)
local FOLDED = { scifi = "retro", fantasy = "tome", rustic = "tome", parchment = "retro", book = "tome" }

local MONO = "droid/DroidSansMono.ttf"

M.THEMES = {
    retro = {
        name = _("Retro"),
        desc = _("Cassette futurism, a wrist computer's terminal: pixel capitals, monospaced text, chamfered frames, scanlines, segmented meters, a block cursor."),
        chrome = "VT323-Regular.ttf", size = 1.3, upper = true,
        text = { regular = MONO, bold = MONO, italic = MONO, bolditalic = MONO },
        cursor = true,
        line = 2, frame = "chamfer", radius = 8, shadow = "none", shade = B,
        ink = B, paper = W, press = B,
        band = "stripes", fill = "segments", track = "segments", knob = "bar", glyph = 1,
    },
    modern = {
        name = _("Modern"),
        desc = _("Plain and clear: black outlines on rounded cards with a grey lift, pill tracks with a round handle, sans-serif in plain case."),
        chrome = "NotoSans-Bold.ttf", upper = false,
        text = { regular = "NotoSans-Regular.ttf", bold = "NotoSans-Bold.ttf", italic = "NotoSans-Italic.ttf",
            bolditalic = "NotoSans-BoldItalic.ttf" },
        serif = { regular = "NotoSans-Regular.ttf", bold = "Inter-ExtraBold.ttf", italic = "NotoSans-Italic.ttf",
            bolditalic = "Inter-ExtraBold.ttf" },
        line = 2, frame = "round", radius = 12, shadow = "soft", shade = Blitbuffer.COLOR_GRAY_9,
        ink = B, paper = W, press = B,
        band = "none", fill = "solid", track = "pill", knob = "round", glyph = 1,
    },
    tome = {
        name = _("Tome"),
        desc = _("A gothic tome: ornate double-ruled frames with corner pieces, blackletter titles, small capitals, engraved rules, a ribbon-bookmark handle."),
        chrome = "stui-CormorantSC-Bold.ttf", upper = false,
        display = "UnifrakturMaguntia-Book.ttf",
        text = { regular = "stui-LibreCaslonText-Regular.ttf", bold = "stui-LibreCaslonText-Bold.ttf",
            italic = "stui-LibreCaslonText-Italic.ttf", bolditalic = "stui-LibreCaslonText-Bold.ttf" },
        serif = { regular = "stui-LibreCaslonText-Italic.ttf", bold = "stui-LibreCaslonText-Bold.ttf",
            italic = "stui-LibreCaslonText-Italic.ttf", bolditalic = "stui-LibreCaslonText-Bold.ttf" },
        line = 2, frame = "ornate", radius = 0, shadow = "pages", shade = Blitbuffer.COLOR_GRAY_9,
        ink = B, paper = W, press = Blitbuffer.COLOR_GRAY_2,
        band = "double", fill = "hatch", track = "ribbon", knob = "ribbon", glyph = 0.8,
    },
}

-- Wrapped's look in every theme (its phone page draws the same cards)
M.CLASSIC = {
    chrome = "infont", upper = true, line = 2, frame = "round", radius = 12, shadow = "none",
    shade = B, ink = B, paper = W, press = B, band = "stripes", fill = "stripes", track = "stripes", knob = "square",
}

local current

--- The theme in use (read once a session: changing it needs a restart).
function M.current()
    if not current then
        local id = "retro"
        pcall(function() id = require("bos_settings_store").get("theme") or "retro" end)
        if FOLDED[id] then
            id = FOLDED[id]
            pcall(function() require("bos_settings_store").set("theme", id) end)
        end
        current = M.THEMES[id] or M.THEMES.retro
        current.id = M.THEMES[id] and id or "retro"
    end
    return current
end

function M.id() return M.current().id end

return M
