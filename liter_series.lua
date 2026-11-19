-- Series ("chapter") helpers.  Pure functions, no KOReader dependencies.
--
-- Literotica has no series API we rely on, so a story counts as a chapter when
-- its title ends with "Ch. 04", "Pt 2", "Part 3", "Chapter 5" (optionally
-- followed by a subtitle such as "Ch. 04 - The Return").

local Series = {}

local MARKERS = { "chapter", "part", "ch", "pt" }
local MAX_CHAPTER = 999
local MAX_PARTS = 50 -- largest "x/y" total accepted

-- UTF-8 en dash (U+2013) and em dash (U+2014).
local EN_DASH = "\226\128\147"
local EM_DASH = "\226\128\148"

local function trim(value)
    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function isDash(text)
    return text == EN_DASH or text == EM_DASH
end

-- True when the byte before `position` may precede a marker: start of the
-- title, whitespace, an opening parenthesis or a separator, but never a letter
-- (so "Church 4" and "Apart 2" are not chapters).
local function markerBoundary(title, position)
    if position == 1 then
        return true
    end
    local before = title:sub(position - 1, position - 1)
    if before:match("[%s,:%-%(]") then
        return true
    end
    return position > 3 and isDash(title:sub(position - 3, position - 1))
end

-- What may follow the chapter number: the end of the title, a closing
-- parenthesis, or a separator introducing a subtitle.
local function numberBoundary(rest)
    if rest:match("^%s*%)?%s*$") then
        return true
    end
    if rest:match("^%s*[%-:]%s*%S") then
        return true
    end
    local dash = rest:match("^%s*(\226\128[\147\148])%s*%S")
    return dash ~= nil
end

local function stripSeparators(value)
    value = trim(value)
    while true do
        local before = value
        value = value:gsub("[%s,:%-%(%[]+$", "")
        if value:sub(-3) == EN_DASH or value:sub(-3) == EM_DASH then
            value = value:sub(1, -4)
        end
        if value == before then
            break
        end
    end
    return value
end

-- Returns base title, chapter number, zero-pad width and (for "3/4" titles) the
-- total number of parts; or nil when the title is not a chapter.
function Series.parseTitle(title)
    if type(title) ~= "string" then
        return nil
    end
    local lowered = title:lower()
    local best_start, best_base, best_number, best_width

    for marker_index, marker in ipairs(MARKERS) do
        local init = 1
        while true do
            local start, finish, digits = lowered:find(marker .. "%.?%s*(%d+)", init)
            if not start then
                break
            end
            init = start + 1
            local number = tonumber(digits)
            -- half chapters such as "Ch. 01.5"
            local fraction = lowered:sub(finish + 1):match("^%.(%d+)")
            if fraction then
                number = tonumber(digits .. "." .. fraction)
                finish = finish + 1 + #fraction
            end
            if number and number >= 1 and number <= MAX_CHAPTER
                and markerBoundary(title, start)
                and numberBoundary(title:sub(finish + 1)) then
                local base = stripSeparators(title:sub(1, start - 1))
                if base:find("[%w\128-\255]") and (not best_start or start > best_start) then
                    best_start, best_base, best_number, best_width = start, base, number, #digits
                end
            end
        end
    end

    if best_start then
        return best_base, best_number, best_width
    end

    -- "Title 3/4", "Title (3/4)" or "Title [3/4]": part 3 of 4
    local start, __, digits, total = title:find("[%(%[]?%s*(%d+)%s*/%s*(%d+)%s*[%)%]]?%s*$")
    if start then
        local number, count = tonumber(digits), tonumber(total)
        if number >= 1 and number <= count and count <= MAX_PARTS then
            local base = stripSeparators(title:sub(1, start - 1))
            if base:find("[%w\128-\255]") then
                return base, number, #digits, count
            end
        end
    end
end

local function normalise(text)
    text = tostring(text or ""):lower()
    -- U+2000..U+203F (typographic quotes, dashes, ...) count as punctuation.
    text = text:gsub("\226\128[\128-\191]", " ")
    text = text:gsub("[^%w\128-\255]+", " ")
    return trim((text:gsub("%s+", " ")))
end

-- Same key for "Foo Ch. 01" and "Foo, Ch. 02" by one author.
function Series.key(author, base)
    local base_part = normalise(base)
    if base_part == "" then
        return nil
    end
    return normalise(author) .. "|" .. base_part
end

-- Change the LAST number in a slug, keeping its zero padding:
-- ("story-ch-04", 1) -> "story-ch-05".  nil when there is no number or the
-- result would be below 1.
function Series.bumpSlug(slug, delta, unpadded)
    if type(slug) ~= "string" then
        return nil
    end
    local head, digits, tail = slug:match("^(.-)(%d+)([^%d]*)$")
    if not digits then
        return nil
    end
    local number = tonumber(digits) + (tonumber(delta) or 0)
    if number < 1 then
        return nil
    end
    if unpadded then
        return head .. tostring(number) .. tail
    end
    return head .. string.format("%0" .. #digits .. "d", number) .. tail
end

-- Drop the trailing chapter marker of a slug: "story-ch-02" -> "story".
-- Chapter 1 is often published under the bare slug.
function Series.stripNumber(slug)
    if type(slug) ~= "string" then
        return nil
    end
    local lowered = slug:lower()
    for _, marker in ipairs(MARKERS) do
        local head = lowered:match("^(.-)[-_]" .. marker .. "[-_]?%d+$")
        if head and head ~= "" then
            return slug:sub(1, #head)
        end
    end
    local head = lowered:match("^(.-)[-_]%d+$")
    if head and head ~= "" then
        return slug:sub(1, #head)
    end
end

-- The chapter number reached by moving one step: 1.5 -> 2 (forward) or 1
-- (backward); whole numbers move by one.
function Series.step(chapter, delta)
    if delta > 0 then
        return math.floor(chapter) + 1
    end
    return math.ceil(chapter) - 1
end

local SLUG_MARKERS = { "chapter", "part", "ch", "pt" }

-- Likely slugs of chapter `number` (or of the half chapter number + 0.<fraction>)
-- of the series `slug` belongs to.  The site sometimes appends a counter to a
-- slug ("story-ch-02-1"), so a few common endings are tried as well.
function Series.slugCandidates(slug, number, fraction)
    local list = {}
    if type(slug) ~= "string" or type(number) ~= "number" or number < 1 then
        return list
    end
    local lowered = slug:lower()
    local best
    for _, marker in ipairs(SLUG_MARKERS) do
        local head, sep, name, sep2, digits = lowered:match("^(.*)([-_])(" .. marker .. ")([-_]?)(%d+)")
        if head and (not best or #head > #best.head) then
            best = { head = head, sep = sep, name = name, sep2 = sep2, digits = digits }
        end
    end
    if not best then
        -- slugs of "Title 3/4" stories end in "-3-4"
        local head, number_text = lowered:match("^(.*[-_])(%d+)([-_])(%d+)$")
        if not head or fraction then
            return list
        end
        local prefix = slug:sub(1, #head)
        local suffix = slug:sub(#head + #number_text + 1)
        for _, text in ipairs({ string.format("%0" .. #number_text .. "d", number), string.format("%d", number) }) do
            local candidate = prefix .. text .. suffix
            if candidate ~= slug and candidate ~= list[1] then
                list[#list + 1] = candidate
            end
        end
        return list
    end
    local prefix_length = #best.head + #best.sep + #best.name + #best.sep2
    local prefix = slug:sub(1, prefix_length)
    local old_tail = slug:sub(prefix_length + #best.digits + 1)
    local whole = string.format("%d", number)
    local numbers = {
        string.format("%0" .. #best.digits .. "d", number),
        whole,
    }
    local tails
    if fraction then
        tails = { "-" .. tostring(fraction), "_" .. tostring(fraction), "." .. tostring(fraction) }
    else
        -- also "story-ch-01-02": one story covering two chapters
        tails = {
            "", "-1", "-2",
            "-" .. string.format("%0" .. #best.digits .. "d", number + 1),
            "-" .. string.format("%d", number + 1),
            old_tail,
        }
    end
    local seen = { [slug] = true }
    for _, tail in ipairs(tails) do
        for _, text in ipairs(numbers) do
            local candidate = prefix .. text .. tail
            if not seen[candidate] then
                seen[candidate] = true
                list[#list + 1] = candidate
            end
        end
    end
    return list
end

-- The part of a chapter slug before its number: "dj-and-jay-ch-03" ->
-- "dj-and-jay-ch-".  nil when the slug has no chapter marker.
function Series.slugPrefix(slug)
    if type(slug) ~= "string" then
        return nil
    end
    local lowered = slug:lower()
    local best
    for _, marker in ipairs(SLUG_MARKERS) do
        local head, sep, name, sep2 = lowered:match("^(.*)([-_])(" .. marker .. ")([-_]?)%d+")
        if head then
            local length = #head + #sep + #name + #sep2
            if not best or length > best then
                best = length
            end
        end
    end
    return best and lowered:sub(1, best) or nil
end

-- Chapter number written right after `prefix` in a slug ("...-ch-05-06" -> 5).
function Series.slugNumber(slug, prefix)
    if type(slug) ~= "string" or type(prefix) ~= "string" then
        return nil
    end
    return tonumber(slug:lower():sub(#prefix + 1):match("^(%d+)"))
end

-- Does this story (title + author) belong to the series `key` as `chapter`?
function Series.matches(story, key, chapter)
    if type(story) ~= "table" then
        return false
    end
    local base, number = Series.parseTitle(story.title)
    if not base or number ~= chapter then
        return false
    end
    return Series.key(story.author, base) == key
end

return Series
