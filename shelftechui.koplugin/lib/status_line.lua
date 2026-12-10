--- status_line.lua
---
--- VENDORED FILE. Byte-identical copies live at:
---   bookends.koplugin/status_line.lua
---   bookshelf.koplugin/lib/status_line.lua
--- Never edit one without the other. tools/check_token_parity.sh fails on drift.
---
--- The definition of bookshelf's STATUS LINE: its default appearance and how a
--- stored override resolves against that default.
---
--- Bookends needs this to mirror the line (#348). The naive approach - read
--- G_reader_settings and render whatever is there - gets the common case
--- wrong, because bookshelf only WRITES that key once the user edits a region.
--- On a default install the key is absent or partial and bookshelf renders
--- from its defaults, so a mirror that ignored them would show nothing at all
--- for most users, or would drift field by field for the rest.
---
--- Pure data plus one pure function; no KOReader, no gettext.

local StatusLine = {}

--- The hero regions' key. Read through StatusLine.source() below: bookshelf's
--- own settings since its 5.3, G_reader_settings before. Either way bookends
--- reads it with no pcall(require) of a sibling plugin and no file paths, so
--- the interop cannot break when bookshelf refactors.
StatusLine.SETTINGS_KEY = "bookshelf_hero_regions"

--- Where the three keys are read from. Bookshelf 5.3 moved them out of
--- G_reader_settings into its own settings file (settings/bookshelf/), so a
--- backup of that folder keeps them; its live store is offered here through
--- package.loaded, which is the same Lua state and still no pcall(require) of
--- a sibling plugin and no file path. Its view() reads the key names below.
--- A bookshelf before 5.3 (no view) or none at all: G_reader_settings, where
--- older bookshelf keeps them.
--- @return table a readSetting-shaped settings object
function StatusLine.source()
    local store = package.loaded["lib/bookshelf_settings_store"]
    if type(store) == "table" and type(store.view) == "function" then
        local ok, view = pcall(store.view)
        if ok and type(view) == "table" and view.readSetting then return view end
    end
    return G_reader_settings
end
StatusLine.REGION_KEY   = "status"

--- Whether bookshelf should also draw this line across the top of the reader.
---
--- Its OWN top-level key, deliberately not a field on the status region. It
--- started life inside the region, on the reasoning that the switch belongs
--- beside the line it controls - which is right for where the menu row sits,
--- but wrong for where the value is stored. The line editor's "Default" button
--- clears the draft and copies every key out of DEFAULTS, so resetting the
--- line's wording silently switched the reader strip off as well. A region
--- edit must not be able to reach this, so it lives outside the region.
---
--- The menu row is still in bookshelf, beside the Status line entry. Bookends
--- only reads it; with bookends absent the flag simply does nothing.
StatusLine.SHOW_IN_READER_KEY = "bookshelf_status_in_reader"

--- @param settings table|nil  a G_reader_settings-shaped object
--- @return boolean
function StatusLine.showInReader(settings)
    if not (settings and settings.readSetting) then return false end
    local ok, v = pcall(function()
        return settings:readSetting(StatusLine.SHOW_IN_READER_KEY)
    end)
    return (ok and v) and true or false
end

--- The status region's defaults. Must stay identical to what bookshelf renders
--- out of the box; that is the whole point of vendoring rather than copying.
StatusLine.DEFAULTS = {
    template  = "\xef\x82\xa0 %disk[if:batt]  %batt_icon%batt[/if]"
             .. "[if:light]  %light_icon%light_pct[/if]  %wifi_icon  %time_12h",
    font_face = nil,
    font_size = 14,
    bold      = false,
    uppercase = false,
    alignment = "right",
}

--- Resolve a stored region table against the defaults, exactly as bookshelf's
--- hero_regions.resolveOne does: scalar fields override, anything else is
--- ignored, and a template that is not a string falls back rather than
--- rendering as garbage.
--- @param raw table|nil  the stored status entry, or nil when never edited
--- @return table         a resolved copy; never the shared defaults table
function StatusLine.resolve(raw)
    local out = {}
    for k, v in pairs(StatusLine.DEFAULTS) do out[k] = v end
    if type(raw) == "table" then
        for k, v in pairs(raw) do
            local vt = type(v)
            if vt == "string" or vt == "number" or vt == "boolean" then
                out[k] = v
            end
        end
        if type(raw.template) ~= "string" then
            out.template = StatusLine.DEFAULTS.template
        end
    end
    return out
end

--- How much vertical space bookshelf's in-reader status line is occupying,
--- measured from the top of the screen and including its inset. Published by
--- bookshelf when it paints, read by bookends so it can move its own top row
--- and any top-anchored progress bar clear of it.
---
--- Bookshelf DRAWS the line, using the same builder as the expanded shelf, so
--- the two are identical by construction rather than by two renderers agreeing.
--- Bookends' only job is to get out of the way, which is why the contract
--- between them is a single number.
StatusLine.RESERVED_KEY = "bookshelf_reader_status_h"

--- Bookshelf insets its content by this much on each side, and the mirrored
--- strip has to match or the two lines sit at visibly different x - measured
--- at 37px against bookends' own 18px margin on a 1248px screen, which is a
--- ~20px jump on each edge as the reader crosses between shelf and book.
---
--- The formula is bookshelf's own: the natural padding scales with DPI but is
--- capped at 3% of the width, so a high-DPI screen does not eat 240px of row
--- width and shrink every cover. `padding_fullscreen` is injected (KOReader's
--- Size.padding.fullscreen) so this file stays free of KOReader.
function StatusLine.sidePad(screen_w, padding_fullscreen)
    local natural = math.floor((tonumber(padding_fullscreen) or 0) * 2 * 0.8)
    local capped  = math.floor((tonumber(screen_w) or 0) * 0.03)
    if natural <= 0 then return capped end
    return math.min(natural, capped)
end

return StatusLine
