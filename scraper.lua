-- Content helpers for Literotica.
--
-- Story text now comes from the JSON API (pageText) instead of scraped HTML,
-- so only the whitelist sanitizer and the small URL parser are needed here.

local _ = require("gettext")

local Scraper = {}

local function trim(value)
    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function validSlug(slug)
    return type(slug) == "string" and slug:match("^[%w_-]+$") ~= nil
end

-- Accepts a full story URL or a bare story slug.
function Scraper.parseStoryURL(value)
    if type(value) ~= "string" then
        return nil, _("Enter a Literotica story URL.")
    end
    value = trim(value)
    if value == "" then
        return nil, _("Enter a Literotica story URL.")
    end

    local bare = value:match("^([%w_-]+)$")
    if bare then
        return bare, "https://www.literotica.com/s/" .. bare
    end

    local scheme, host, slug = value:match("^(https?)://([^/]+)/s/([^/?#]+)")
    if not scheme or not host or not slug then
        return nil, _("Enter a valid Literotica story URL, such as https://www.literotica.com/s/story-name.")
    end
    host = host:lower()
    if host ~= "literotica.com" and host ~= "www.literotica.com" then
        return nil, _("Only URLs from literotica.com are supported.")
    end
    if not validSlug(slug) then
        return nil, _("The story URL contains an unsupported story name.")
    end
    return slug, "https://www.literotica.com/s/" .. slug
end

local allowed_tags = {
    a = true, b = true, blockquote = true, br = true, em = true,
    h1 = true, h2 = true, h3 = true, h4 = true, h5 = true,
    h6 = true, hr = true, i = true, li = true, ol = true,
    p = true, strong = true, sub = true,
    sup = true, u = true, ul = true,
}

local block_tags = {
    ["<p"] = true, ["<h1"] = true, ["<h2"] = true,
    ["<h3"] = true, ["<h4"] = true, ["<h5"] = true, ["<h6"] = true,
    ["<blockquote"] = true, ["<ul"] = true, ["<ol"] = true,
}

-- Attributes that may appear without a value (legacy HTML boolean attributes).
-- Limiting bare attributes to this list keeps prose such as "a <b and c > d"
-- from being mistaken for a tag.
local boolean_attributes = {
    allowfullscreen = true, async = true, autofocus = true, autoplay = true,
    checked = true, compact = true, controls = true, declare = true,
    default = true, defer = true, disabled = true, download = true,
    formnovalidate = true, hidden = true, inert = true, ismap = true,
    itemscope = true, loop = true, multiple = true, muted = true,
    nohref = true, nomodule = true, noresize = true, noshade = true,
    novalidate = true, nowrap = true, open = true, playsinline = true,
    readonly = true, required = true, reversed = true, scoped = true,
    seamless = true, selected = true, typemustmatch = true,
}

local function caseInsensitivePattern(word)
    return (word:gsub("%a", function(char)
        return "[" .. char:lower() .. char:upper() .. "]"
    end))
end

local function stripElement(fragment, name)
    local pattern = caseInsensitivePattern(name)
    return (fragment:gsub("<%s*" .. pattern .. "[^>]*>.-<%s*/%s*" .. pattern .. "%s*>", ""))
end

local function tagNameAt(text, position)
    return text:match("^[%a][%w]*:%a[%w]*", position)
        or text:match("^[%a][%w]*", position)
end

local function escapeAttribute(value)
    return value:gsub("&", "&amp;"):gsub('"', "&quot;"):gsub("<", "&lt;")
end

local function entityAt(text, position)
    return text:match("^&#%d+;", position)
        or text:match("^&#x%x+;", position)
        or text:match("^&[%a][%w]+;", position)
end

local function escapeText(text)
    local out = {}
    local position = 1
    local length = #text
    while position <= length do
        local special = text:find("[&<>]", position)
        if not special then
            out[#out + 1] = text:sub(position)
            break
        end
        out[#out + 1] = text:sub(position, special - 1)
        local char = text:sub(special, special)
        if char == "&" then
            local entity = entityAt(text, special)
            if entity then
                out[#out + 1] = entity
                position = special + #entity
            else
                out[#out + 1] = "&amp;"
                position = special + 1
            end
        elseif char == "<" then
            out[#out + 1] = "&lt;"
            position = special + 1
        else
            out[#out + 1] = "&gt;"
            position = special + 1
        end
    end
    return table.concat(out)
end

-- A real tag starts with "<" (or "</") immediately followed by a letter, and
-- its attributes are name=value pairs.  This keeps prose such as "a < b and
-- c > d" or "I <3 you" from being mistaken for markup.
local function isWellFormedTag(raw, name, closing)
    local body = raw:sub(2, -2):lower()
    if closing == "/" then
        return body:match("^/%s*" .. name .. "%s*$") ~= nil
    end
    if body:match("^" .. name .. "%s*$") then
        return true
    end
    if body:match("^" .. name .. "%s*/%s*$") then
        return true
    end

    local position = #name + 1
    local attributes = 0
    while true do
        local rest = body:sub(position)
        if rest:match("^%s*/?%s*$") then
            return attributes > 0
        end
        local space_start, space_end = body:find("^%s+", position)
        if not space_start then
            return false
        end
        position = space_end + 1
        local attribute = body:match("^[%w:_-]+", position)
        if not attribute then
            return false
        end
        position = position + #attribute
        local equals = body:match("^%s*=%s*", position)
        if equals then
            position = position + #equals
            local quote = body:sub(position, position)
            if quote == '"' or quote == "'" then
                local close = body:find(quote, position + 1, true)
                if not close then
                    return false
                end
                position = close + 1
            else
                local value = body:match("^[^%s]+", position)
                if not value then
                    return false
                end
                position = position + #value
            end
        elseif not boolean_attributes[attribute] then
            return false
        end
        attributes = attributes + 1
    end
end

local function sanitizeTag(tag)
    local closing, name = tag:match("^<(/?)%s*([%a][%w]*:%a[%w]*)")
    if not name then
        closing, name = tag:match("^<(/?)%s*([%a][%w]*)")
    end
    if not name then
        return ""
    end
    name = name:lower()
    -- Namespaced tags (Word's <o:p>, SVG leftovers, ...) are markup, not text.
    if name:find(":", 1, true) or not allowed_tags[name] then
        return ""
    end
    if closing == "/" then
        return "</" .. name .. ">"
    end
    if name == "a" then
        local href = tag:match([[href%s*=%s*"([^"]*)"]])
            or tag:match([[href%s*=%s*'([^']*)']])
        if href and (href:match("^https?://") or href:match("^mailto:")) then
            return '<a href="' .. escapeAttribute(href) .. '">'
        end
        return ""
    end
    if name == "br" or name == "hr" then
        return "<" .. name .. "/>"
    end
    return "<" .. name .. ">"
end

local function sanitizeHTML(fragment)
    fragment = stripElement(fragment, "script")
    fragment = stripElement(fragment, "style")
    fragment = stripElement(fragment, "iframe")
    fragment = fragment:gsub("<!%-%-.-%-%->", "")

    local out = {}
    local position = 1
    local length = #fragment
    local link_open = false
    while position <= length do
        local tag_start = fragment:find("<", position, true)
        if not tag_start then
            out[#out + 1] = escapeText(fragment:sub(position))
            break
        end

        out[#out + 1] = escapeText(fragment:sub(position, tag_start - 1))

        local closing = fragment:sub(tag_start + 1, tag_start + 1) == "/" and "/" or ""
        local name_start = tag_start + 1 + (closing == "/" and 1 or 0)
        local name = tagNameAt(fragment, name_start)
        if not name then
            out[#out + 1] = "&lt;"
            position = tag_start + 1
        else
            local tag_end = fragment:find(">", tag_start + 1, true)
            if not tag_end then
                out[#out + 1] = "&lt;"
                position = tag_start + 1
            else
                local raw = fragment:sub(tag_start, tag_end)
                local lower_name = name:lower()
                if isWellFormedTag(raw, lower_name, closing) then
                    local sanitized = sanitizeTag(raw)
                    if lower_name == "a" then
                        if closing == "/" then
                            if link_open then
                                out[#out + 1] = "</a>"
                                link_open = false
                            end
                        elseif sanitized ~= "" then
                            if link_open then
                                out[#out + 1] = "</a>"
                            end
                            out[#out + 1] = sanitized
                            link_open = true
                        end
                    else
                        out[#out + 1] = sanitized
                    end
                    position = tag_end + 1
                else
                    out[#out + 1] = "&lt;"
                    position = tag_start + 1
                end
            end
        end
    end
    if link_open then
        out[#out + 1] = "</a>"
    end
    return table.concat(out)
end

local function startsWithBlockTag(chunk)
    local head = chunk:match("^%s*(<[%a][%w]*)")
    return head ~= nil and block_tags[head:lower()] ~= nil
end

-- The API returns plain text with blank-line paragraphs mixed with a few inline
-- or block tags.  Wrap every text chunk, even when some <p> is already present.
local function wrapParagraphs(fragment)
    fragment = fragment:gsub("\r\n", "\n"):gsub("\r", "\n")
        :gsub("&amp;@&amp;", "&@&")
        :gsub("%s*&@&%s*", "\n\n<hr/>\n\n")

    local paragraphs = {}
    for raw_paragraph in (fragment .. "\n\n"):gmatch("(.-)\n%s*\n") do
        local paragraph = trim(raw_paragraph)
        if paragraph ~= "" then
            if startsWithBlockTag(paragraph) then
                paragraphs[#paragraphs + 1] = paragraph
            else
                paragraph = paragraph:gsub("\n", "<br/>")
                paragraphs[#paragraphs + 1] = "<p>" .. paragraph .. "</p>"
            end
        end
    end
    return table.concat(paragraphs, "\n")
end

function Scraper.cleanContent(fragment)
    if type(fragment) ~= "string" or fragment == "" then
        return nil, _("The story page did not contain any readable text.")
    end
    fragment = wrapParagraphs(fragment)
    fragment = sanitizeHTML(fragment)
    fragment = fragment:gsub("<p>%s*</p>", ""):gsub("<p>%s*<hr%s*/>%s*</p>", "<hr/>")
    if not fragment:find("%S") then
        return nil, _("The story page did not contain any readable text.")
    end
    return fragment
end

return Scraper
