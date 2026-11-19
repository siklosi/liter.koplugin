-- Builds the single cached HTML document that KOReader opens.

local lfs = require("libs/libkoreader-lfs")

local Document = {}

local function escapeHTML(value)
    return tostring(value or "")
        :gsub("&", "&amp;")
        :gsub("<", "&lt;")
        :gsub(">", "&gt;")
        :gsub('"', "&quot;")
        :gsub("'", "&#39;")
end

Document.escapeHTML = escapeHTML

local function ensureDirectory(path)
    if path == nil or path == "" then
        return true
    end
    local current = ""
    for part in path:gmatch("[^/]+") do
        current = current == "" and (path:sub(1, 1) == "/" and "/" .. part or part)
            or current .. "/" .. part
        if not lfs.attributes(current, "mode") then
            local ok, err = lfs.mkdir(current)
            if not ok and not lfs.attributes(current, "mode") then
                return nil, err
            end
        end
    end
    return true
end

-- Cut on a UTF-8 character boundary.
local function truncateUTF8(name, limit)
    if #name <= limit then
        return name
    end
    local position = limit + 1
    while position > 1 and name:byte(position)
        and name:byte(position) >= 128 and name:byte(position) <= 191 do
        position = position - 1
    end
    return name:sub(1, position - 1)
end

function Document.sanitizeFilename(title, identifier, extension)
    local name = tostring(title or ""):gsub("[%z\1-\31/\\:*?\"<>|]", "_")
        :gsub("[%. ]+$", "")
    name = name:gsub("^%s+", "")
    if name == "" then
        name = "Liter story"
    end
    name = truncateUTF8(name, 140)
    identifier = tostring(identifier or ""):gsub("[^%w_-]", "_")
    if identifier == "" then
        identifier = "story"
    end
    return name .. " - " .. identifier .. "." .. (extension or "html")
end

-- Folder name for a series: filesystem-safe, never empty, never "." / "..",
-- no leading or trailing dots and spaces.
function Document.sanitizeFolderName(name)
    local folder = tostring(name or ""):gsub("[%z\1-\31/\\:*?\"<>|]", "_")
    folder = folder:gsub("^[%s%.]+", ""):gsub("[%s%.]+$", "")
    folder = truncateUTF8(folder, 100):gsub("[%s%.]+$", "")
    if folder == "" then
        folder = "Series"
    end
    return folder
end

function Document.filename(story)
    return Document.sanitizeFilename(story.title, story.id or story.slug, "html")
end

function Document.render(story, content)
    local source = story.url or ("https://www.literotica.com/s/" .. tostring(story.slug or ""))
    local parts = {
        "<!DOCTYPE html>",
        '<html lang="en">',
        "<head>",
        '<meta charset="utf-8"/>',
        "<title>" .. escapeHTML(story.title) .. "</title>",
        '<meta name="author" content="' .. escapeHTML(story.author or "Unknown author") .. '"/>',
        "<style>",
        "h1 { text-align: center; }",
        ".author { text-align: center; margin-bottom: 0.5em; }",
        ".description { font-style: italic; margin: 1em 0; }",
        ".source { text-align: center; margin-top: 2em; font-size: 0.85em; }",
        "hr { margin: 1.5em auto; width: 25%; }",
        "</style>",
        "</head>",
        "<body>",
        "<h1>" .. escapeHTML(story.title) .. "</h1>",
        '<p class="author">by ' .. escapeHTML(story.author or "Unknown author") .. "</p>",
    }
    if type(story.description) == "string" and story.description ~= "" then
        parts[#parts + 1] = '<p class="description">' .. escapeHTML(story.description) .. "</p>"
    end
    parts[#parts + 1] = "<hr/>"
    parts[#parts + 1] = content or ""
    parts[#parts + 1] = '<p class="source"><a href="' .. escapeHTML(source) .. '">Read on Literotica</a></p>'
    parts[#parts + 1] = "</body>"
    parts[#parts + 1] = "</html>"
    return table.concat(parts, "\n")
end

-- Write the document atomically (tmp + rename), creating directories as needed.
function Document.write(path, html)
    local directory = path:match("^(.*)/[^/]+$")
    local ok, err = ensureDirectory(directory)
    if not ok then
        return nil, "Could not create the cache folder: " .. tostring(err)
    end

    local temporary_path = path .. ".tmp"
    local file, open_error = io.open(temporary_path, "wb")
    if not file then
        return nil, "Could not write the story file: " .. tostring(open_error)
    end
    local written, write_error = file:write(html)
    file:close()
    if not written then
        pcall(os.remove, temporary_path)
        return nil, "Could not write the story file: " .. tostring(write_error)
    end

    pcall(os.remove, path)
    local renamed, rename_error = os.rename(temporary_path, path)
    if not renamed then
        pcall(os.remove, temporary_path)
        return nil, "Could not save the story file: " .. tostring(rename_error)
    end
    return true
end

function Document.remove(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    return os.remove(path) ~= nil
end

function Document.exists(path)
    return type(path) == "string" and lfs.attributes(path, "mode") == "file"
end

return Document
