--[[
ShelfTechUI's themes: the whole interface in one of three looks. A theme is
a table of design decisions that bos_look (and the few screens that draw for
themselves) read instead of fixed values, so a theme costs nothing extra to
draw. The book's own page is never themed: it keeps your reading font.

  retro      a terminal: monospaced type everywhere, bold capitals for
             controls, rounded 2px boxes, scanline pinstripes, a block cursor
             after page titles
  modern     plain and clear: black 2px outlines on rounded cards with a grey
             lift, pill tracks with a round handle, sans-serif in plain case
  book       a bound book: pages with the page block at their edge, dog-eared
             keys, engraved double rules, a hatched groove, a ribbon handle,
             Caslon and small capitals

(Sci-fi's terminal type went into Retro; Fantasy's double rules and Rustic's
hatching into Book. A stored "scifi" reads as Retro, "fantasy" and "rustic"
as Book.)

The theme is read once, when KOReader starts (Settings → Themes asks to
restart after a change).

Fields:
  chrome     the face for controls: "infont" (KOReader's), or a .ttf in fonts/
  synth      embolden the chrome face (KOReader's infont is regular)
  upper      controls in capitals
  serif      book-title faces { regular, bold, italic, bolditalic } (nil: Noto Serif)
  text       the reading-UI face (lists, rows, Bookshelf's home, dialogs), same
             shape (nil: Bookshelf's chosen font); a name with a "/" is
             KOReader's own font
  cursor     a block cursor after page titles
  line       outline width (unscaled px)
  frame      round | page
  radius     corner radius (round)
  shadow     soft | none | pages
  shade      the shadow's colour
  ink        outlines;  paper: box fill;  press: a pressed or "on" key
  band       title-strip decoration: stripes | none | double
  fill       a bar's empty part: stripes | solid | hatch
  track      stripes | pill | ribbon
  knob       square | round | ribbon
  glyph      icon stroke weight (1 = retro)
--]]

local Blitbuffer = require("ffi/blitbuffer")
local _ = require("gettext")

local B, W = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE

local M = {}

M.ORDER = { "retro", "modern", "book" }

-- (themes folded into these)
local FOLDED = { scifi = "retro", fantasy = "book", rustic = "book", parchment = "retro" }

local MONO = "droid/DroidSansMono.ttf"

M.THEMES = {
    retro = {
        name = _("Retro"),
        desc = _("A terminal: monospaced type everywhere, bold capitals for controls, rounded 2px boxes, scanline stripes, a block cursor after titles."),
        chrome = "infont", synth = true, upper = true,
        text = { regular = MONO, bold = MONO, italic = MONO, bolditalic = MONO },
        cursor = true,
        line = 2, frame = "round", radius = 12, shadow = "none", shade = B,
        ink = B, paper = W, press = B,
        band = "stripes", fill = "stripes", track = "stripes", knob = "square", glyph = 1,
    },
    modern = {
        name = _("Modern"),
        desc = _("Plain and clear: black outlines on rounded cards with a grey lift, pill tracks with a round handle, sans-serif in plain case."),
        chrome = "NotoSans-Bold.ttf", synth = false, upper = false,
        text = { regular = "NotoSans-Regular.ttf", bold = "NotoSans-Bold.ttf", italic = "NotoSans-Italic.ttf",
            bolditalic = "NotoSans-BoldItalic.ttf" },
        serif = { regular = "NotoSans-Regular.ttf", bold = "Inter-ExtraBold.ttf", italic = "NotoSans-Italic.ttf",
            bolditalic = "Inter-ExtraBold.ttf" },
        line = 2, frame = "round", radius = 12, shadow = "soft", shade = Blitbuffer.COLOR_GRAY_9,
        ink = B, paper = W, press = B,
        band = "none", fill = "solid", track = "pill", knob = "round", glyph = 1,
    },
    book = {
        name = _("Book"),
        desc = _("Everything part of a bound book: pages with the page block at their edge, dog-eared keys, engraved double rules, a hatched groove, a ribbon-bookmark handle, Caslon and small capitals."),
        chrome = "stui-CormorantSC-Bold.ttf", synth = false, upper = false,
        text = { regular = "stui-LibreCaslonText-Regular.ttf", bold = "stui-LibreCaslonText-Bold.ttf",
            italic = "stui-LibreCaslonText-Italic.ttf", bolditalic = "stui-LibreCaslonText-Bold.ttf" },
        serif = { regular = "stui-LibreCaslonText-Italic.ttf", bold = "stui-LibreCaslonText-Bold.ttf",
            italic = "stui-LibreCaslonText-Italic.ttf", bolditalic = "stui-LibreCaslonText-Bold.ttf" },
        line = 1, frame = "page", radius = 0, shadow = "pages", shade = Blitbuffer.COLOR_GRAY_9,
        ink = Blitbuffer.COLOR_GRAY_2, paper = W, press = Blitbuffer.COLOR_GRAY_2,
        band = "double", fill = "hatch", track = "ribbon", knob = "ribbon", glyph = 0.7,
    },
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
