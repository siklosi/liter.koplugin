-- Cache index helpers (pure functions, persisted by main.lua in LuaSettings).

local Document = require("liter_document")
local Series = require("liter_series")

local Library = {}

function Library.normalize(index)
    if type(index) ~= "table" then
        return {}
    end
    return index
end

function Library.pathFor(directory, story)
    return directory .. "/" .. Document.filename(story)
end

function Library.entryFromStory(story, path, now)
    now = now or os.time()
    local entry = {
        id = tostring(story.id or story.slug or ""),
        slug = story.slug,
        title = story.title or "Liter story",
        author = story.author or "Unknown author",
        path = path,
        words = story.words,
        pages = story.page_count,
        saved_at = now,
    }
    local base, chapter, pad = Series.parseTitle(entry.title)
    if not base and story.series_title and tonumber(story.series_position) then
        -- The title does not look like a chapter, but the site says the story
        -- belongs to a series; its order gives the chapter number.
        base = story.series_title
        chapter = tonumber(story.series_position)
        pad = 2
    end
    if base then
        entry.series_key = Series.key(entry.author, base)
        entry.series_base = base
        entry.chapter = chapter
        entry.pad = pad
    end
    return entry
end

-- Series data of an entry: key, chapter number, base title.  Entries saved by
-- older versions have no stored series fields, so they are parsed from the
-- title on the fly.
function Library.seriesOf(entry)
    if type(entry) ~= "table" then
        return nil
    end
    if entry.series_key and tonumber(entry.chapter) then
        return entry.series_key, tonumber(entry.chapter), entry.series_base
    end
    local base, chapter = Series.parseTitle(entry.title)
    if base then
        local key = Series.key(entry.author, base)
        if key then
            return key, chapter, base
        end
    end
end

function Library.get(index, slug)
    if type(index) ~= "table" or type(slug) ~= "string" then
        return nil
    end
    return index[slug]
end

function Library.upsert(index, entry)
    index = Library.normalize(index)
    if type(entry) ~= "table" or type(entry.slug) ~= "string" then
        return index
    end
    local existing = index[entry.slug]
    if existing then
        entry.saved_at = existing.saved_at or entry.saved_at
        entry.opened_at = existing.opened_at or entry.opened_at
    end
    index[entry.slug] = entry
    return index
end

function Library.touch(index, slug, now)
    local entry = Library.get(index, slug)
    if entry then
        entry.opened_at = now or os.time()
    end
    return entry
end

function Library.remove(index, slug)
    if type(index) == "table" and type(slug) == "string" then
        index[slug] = nil
    end
end

-- Drop index entries whose files disappeared (manual deletion, cleanup, ...).
function Library.prune(index, exists)
    index = Library.normalize(index)
    local removed = {}
    for slug, entry in pairs(index) do
        if type(entry) ~= "table" or not exists(entry.path) then
            index[slug] = nil
            removed[#removed + 1] = slug
        end
    end
    table.sort(removed)
    return removed
end

function Library.sorted(index)
    local list = {}
    for _, entry in pairs(Library.normalize(index)) do
        if type(entry) == "table" then
            list[#list + 1] = entry
        end
    end
    table.sort(list, function(a, b)
        local a_opened = tonumber(a.opened_at) or 0
        local b_opened = tonumber(b.opened_at) or 0
        if a_opened ~= b_opened then
            return a_opened > b_opened
        end
        return tostring(a.title or "") < tostring(b.title or "")
    end)
    return list
end

function Library.findByPath(index, path)
    if type(path) ~= "string" then
        return nil
    end
    for slug, entry in pairs(Library.normalize(index)) do
        if type(entry) == "table" and entry.path == path then
            return entry
        end
    end
end

local function byChapter(a, b)
    if a.chapter ~= b.chapter then
        return a.chapter < b.chapter
    end
    return tostring(a.title or "") < tostring(b.title or "")
end

-- Cached entries of the same series (including `entry` itself), by chapter.
function Library.siblings(index, entry)
    local key = Library.seriesOf(entry)
    local list = {}
    if not key then
        return list
    end
    for other_index, other in ipairs(Library.sorted(index)) do
        local other_key, chapter = Library.seriesOf(other)
        if other_key == key then
            list[#list + 1] = { chapter = chapter, title = other.title, entry = other }
        end
    end
    table.sort(list, byChapter)
    for position, item in ipairs(list) do
        list[position] = item.entry
    end
    return list
end

-- The cached entry next to `entry` in the series (delta = 1: the following
-- chapter, -1: the previous one).  Half chapters (1.5) sit between whole ones;
-- a gap of more than one chapter means the real neighbour is not cached.
function Library.neighbour(index, entry, delta)
    local key, chapter = Library.seriesOf(entry)
    if not key then
        return nil
    end
    local best, best_chapter
    for other_index, other in ipairs(Library.siblings(index, entry)) do
        local _, other_chapter = Library.seriesOf(other)
        if other.slug ~= entry.slug then
            local distance = (other_chapter - chapter) * delta
            if distance > 0 and distance <= 1
                and (not best_chapter or distance < (best_chapter - chapter) * delta) then
                best, best_chapter = other, other_chapter
            end
        end
    end
    return best
end

-- "No next chapter" is remembered for a while so the end-of-story prompt does
-- not keep offering a chapter that does not exist (yet).
local NO_NEXT_TTL = 7 * 24 * 3600

function Library.markNoNext(index, slug, now)
    local entry = Library.get(index, slug)
    if entry then
        entry.no_next_at = now or os.time()
    end
    return entry
end

function Library.hasNoNext(entry, now)
    local checked = type(entry) == "table" and tonumber(entry.no_next_at)
    return checked ~= nil and ((now or os.time()) - checked) < NO_NEXT_TTL
end

-- Menu listing, newest first.  A series with two or more cached chapters is one
-- group { series = { key, title, entries } } placed where its most recently
-- opened chapter would be; everything else is { entry = entry }.
function Library.listing(index)
    local groups = {}
    local sorted = Library.sorted(index)
    for entry_index, entry in ipairs(sorted) do
        local key, __, base = Library.seriesOf(entry)
        if key then
            local group = groups[key]
            if not group then
                group = { key = key, title = base, entries = {} }
                groups[key] = group
            end
            group.entries[#group.entries + 1] = entry
        end
    end

    local listing = {}
    local placed = {}
    for entry_index, entry in ipairs(sorted) do
        local key = Library.seriesOf(entry)
        local group = key and groups[key]
        if group and #group.entries >= 2 then
            if not placed[key] then
                placed[key] = true
                group.entries = Library.siblings(index, entry)
                listing[#listing + 1] = { series = group }
            end
        else
            listing[#listing + 1] = { entry = entry }
        end
    end
    return listing
end

function Library.lastOpened(index)
    for _, entry in ipairs(Library.sorted(index)) do
        if tonumber(entry.opened_at) then
            return entry
        end
    end
end

return Library
