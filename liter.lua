-- Literotica API client.
--
-- The public JSON API lives on the apex domain (https://literotica.com), not on
-- www.literotica.com.  Story content is requested page by page with
-- params={"contentPage":N}; feeds take params={"page":N,...}.

local JSON = require("json")
local http = require("socket.http")
local socket = require("socket")
local socketutil = require("socketutil")
local _ = require("gettext")
local T = require("ffi/util").template

local Liter = {}

local API_ROOT = "https://literotica.com/api/3/"
local USER_AGENT = "KOReader Liter plugin"
local MAX_PAGES = 100
local PAGE_DELAY = 0.25
local MAX_ATTEMPTS = 2
local RETRY_DELAY = 1

-- Sort choices accepted by search/stories.  The API takes the direction inside
-- the value, e.g. params={"sort":"date desc"}.
Liter.searchSorts = {
    { id = "relevancy desc", text = "Relevance" },
    { id = "date desc", text = "Newest first" },
    { id = "vote desc", text = "Top rated" },
    { id = "comments desc", text = "Most comments" },
}

-- Periods accepted by the toprated/mostread feeds.
Liter.periods = {
    { id = "week", text = "Last 7 days" },
    { id = "month", text = "Last 30 days" },
    { id = "year", text = "Last 12 months" },
    { id = "all", text = "All time" },
}

-- Category ids as listed on https://literotica.com/top/stories.  Categories
-- flagged eink_unfriendly (audio, illustrated, other languages) are hidden by
-- default because they are of little use on an e-ink reader.
Liter.categories = {
    { id = 2, name = "Erotic Couplings" },
    { id = 3, name = "Reviews & Essays" },
    { id = 4, name = "Exhibitionist & Voyeur" },
    { id = 5, name = "Fetish" },
    { id = 6, name = "Gay Male" },
    { id = 7, name = "Group Sex" },
    { id = 8, name = "How To" },
    { id = 9, name = "Taboo/Incest" },
    { id = 10, name = "Interracial Love" },
    { id = 11, name = "Lesbian Sex" },
    { id = 12, name = "Loving Wives" },
    { id = 13, name = "Reluctance/NonConsent" },
    { id = 14, name = "NonHuman" },
    { id = 15, name = "Romance" },
    { id = 16, name = "Toys & Masturbation" },
    { id = 26, name = "Mature" },
    { id = 27, name = "Fan Fiction & Celebrities" },
    { id = 28, name = "Chain Stories" },
    { id = 29, name = "Mind Control" },
    { id = 31, name = "BDSM" },
    { id = 32, name = "Non-English", eink_unfriendly = true },
    { id = 33, name = "Novels and Novellas" },
    { id = 34, name = "Humor & Satire" },
    { id = 35, name = "Non-Erotic" },
    { id = 37, name = "Anal" },
    { id = 38, name = "Sci-Fi & Fantasy" },
    { id = 39, name = "Audio", eink_unfriendly = true },
    { id = 40, name = "First Time" },
    { id = 45, name = "Illustrated", eink_unfriendly = true },
    { id = 48, name = "Transgender" },
    { id = 51, name = "Erotic Horror" },
    { id = 53, name = "Letters & Transcripts" },
    { id = 58, name = "Crossdressing" },
}

local function urlEncode(value)
    return (tostring(value):gsub("([^%w%-%._~])", function(char)
        return string.format("%%%02X", string.byte(char))
    end))
end

Liter.urlEncode = urlEncode

local function validSlug(slug)
    return type(slug) == "string" and slug ~= "" and slug:match("^[%w_-]+$") ~= nil
end

local function requestOnce(url, accept)
    local response = {}
    socketutil:set_timeout(10, 30)
    local ok, code, headers, status = pcall(function()
        return socket.skip(1, http.request{
            url = url,
            method = "GET",
            sink = socketutil.table_sink(response),
            headers = {
                ["accept"] = accept,
                ["user-agent"] = USER_AGENT,
            },
        })
    end)
    socketutil:reset_timeout()

    if not ok then
        return nil, tostring(code), true
    end
    if type(code) ~= "number" then
        return nil, tostring(headers or status or _("The server did not return an HTTP status.")), true
    end
    if code < 200 or code >= 300 then
        local retry_after = headers and tonumber(headers["retry-after"])
        return nil, status or ("HTTP " .. tostring(code)), code == 429 or code >= 500, retry_after
    end

    local body = table.concat(response)
    local length = headers and headers["content-length"]
    local encoded = headers and headers["content-encoding"]
    if length and not encoded and #body ~= tonumber(length) then
        return nil, _("The server returned an incomplete response."), true
    end
    return body
end

local function request(url, accept)
    local last_error
    for attempt = 1, MAX_ATTEMPTS do
        local body, err, retryable, retry_after = requestOnce(url, accept)
        if body then
            return body
        end
        last_error = err
        if not retryable or attempt == MAX_ATTEMPTS then
            break
        end
        local delay = retry_after and math.min(retry_after, 10) or RETRY_DELAY * attempt
        socket.sleep(delay)
    end
    return nil, last_error
end

local function decodeJSON(body)
    local ok, decoded = pcall(JSON.decode, body)
    if not ok or type(decoded) ~= "table" then
        return nil, _("Literotica returned malformed data.")
    end
    return decoded
end

local function storyFromSubmission(submission)
    if type(submission) ~= "table" then
        return nil
    end
    local slug = submission.url
    local title = submission.title
    if not validSlug(slug) then
        return nil
    end
    if type(title) ~= "string" or title == "" then
        return nil
    end

    local author = submission.authorname
    if type(author) ~= "string" or author == "" then
        author = type(submission.author) == "table" and submission.author.username or nil
    end
    if type(author) ~= "string" or author == "" then
        author = "Unknown author"
    end

    local tags = {}
    if type(submission.tags) == "table" then
        for tag_index, tag in ipairs(submission.tags) do
            if type(tag) == "table" and type(tag.tag) == "string" and tag.tag ~= "" then
                tags[#tags + 1] = tag.tag
            end
        end
    end

    -- The story endpoint carries the series a chapter belongs to (feeds do
    -- not).  `order` lists the chapters' ids, which gives the chapter number
    -- even when the title does not say it.
    local series_title, series_position
    if type(submission.series) == "table" and type(submission.series.meta) == "table" then
        local meta = submission.series.meta
        if type(meta.title) == "string" and meta.title ~= "" then
            series_title = meta.title
        end
        if series_title and type(meta.order) == "table" and submission.id then
            local wanted = tostring(submission.id)
            for position, story_id in ipairs(meta.order) do
                if tostring(story_id) == wanted then
                    series_position = position
                    break
                end
            end
        end
    end

    return {
        id = submission.id and tostring(submission.id) or nil,
        slug = slug,
        title = title,
        author = author,
        description = type(submission.description) == "string" and submission.description or "",
        words = tonumber(submission.words_count),
        rating = tonumber(submission.rate_all),
        rating_count = tonumber(submission.rate_count),
        views = tonumber(submission.view_count),
        category = tonumber(submission.category),
        tags = tags,
        series_title = series_title,
        series_position = series_position,
    }
end

Liter.storyFromSubmission = storyFromSubmission

local FEED_PATHS = {
    new = "stories/new",
    toprated = "stories/toprated",
    mostread = "stories/mostread",
    topcommented = "stories/topcommentednew",
    search = "search/stories",
    tag = "tagsportal/stories",
}

-- Stories are fetched in pages of this size; the list widget then pages through
-- them locally, so browsing a feed costs one request.
local FEED_PAGE_SIZE = 50

-- An author page holds whole works (each with all its chapters), so fewer works
-- are asked for and the chapters are flattened into the list.
local AUTHOR_PAGE_SIZE = 10

local PERIOD_FEEDS = { toprated = true, mostread = true, topcommented = true }

-- Resolve tag names to the site's tag records (id + canonical spelling).
-- Names are matched case-insensitively by the site; unknown names are simply
-- absent from the answer, so callers compare what they asked for with what came
-- back.  Returns { { id, tag } ... }, or nil, error.
function Liter.fetchTags(names)
    if type(names) ~= "table" or #names == 0 then
        return nil, _("Enter a tag to search for.")
    end
    local body, err = request(API_ROOT .. "tagsportal/by-name?params="
        .. urlEncode(JSON.encode{ tags = names }), "application/json")
    if not body then
        return nil, err
    end
    local decoded, decode_error = decodeJSON(body)
    if not decoded then
        return nil, decode_error
    end
    if type(decoded) ~= "table" or decoded.success == false then
        return nil, _("Literotica did not accept the tag search.")
    end
    local found = {}
    for tag_index, tag in ipairs(decoded) do
        if type(tag) == "table" and tonumber(tag.id) then
            found[#found + 1] = { id = math.floor(tonumber(tag.id)), tag = tostring(tag.tag or "") }
        end
    end
    return found
end

-- The site's most used tags, for browsing instead of typing.  Returns
-- { { id, tag, count } ... }.
function Liter.fetchTopTags(limit)
    local params = {
        limit = math.max(1, math.floor(tonumber(limit) or 40)),
        periodCheck = true,
        category = 0,
        period = "all",
        language = 1, -- English
    }
    local body, err = request(API_ROOT .. "tagsportal/top?params=" .. urlEncode(JSON.encode(params)),
        "application/json")
    if not body then
        return nil, err
    end
    local decoded, decode_error = decodeJSON(body)
    if not decoded then
        return nil, decode_error
    end
    local tags = {}
    for tag_index, tag in ipairs(type(decoded) == "table" and decoded.tags or {}) do
        if type(tag) == "table" and tonumber(tag.id) and type(tag.tag) == "string" then
            tags[#tags + 1] = {
                id = math.floor(tonumber(tag.id)),
                tag = tag.tag,
                count = tonumber(tag.cnt),
            }
        end
    end
    return tags
end

-- One random story: { slug, title, description, tag }.
function Liter.fetchRandom()
    local body, err = request(API_ROOT .. "tagsportal/single_submission/random?params="
        .. urlEncode(JSON.encode{ limit = 1 }), "application/json")
    if not body then
        return nil, err
    end
    local decoded, decode_error = decodeJSON(body)
    if not decoded then
        return nil, decode_error
    end
    local item = type(decoded) == "table" and decoded[1] or nil
    if type(item) ~= "table" or not validSlug(item.url) or type(item.name) ~= "string" then
        return nil, _("Literotica did not return a story.")
    end
    return {
        slug = item.url,
        title = item.name,
        description = type(item.description) == "string" and item.description or "",
        tag = type(item.tag) == "string" and item.tag or nil,
    }
end


-- Fetch one page of a feed.
-- opts = { page, period, category, query, sort, tag_names, tags, author }
function Liter.fetchFeed(kind, opts)
    opts = opts or {}
    local path = FEED_PATHS[kind]
    if not path and kind ~= "author" then
        return nil, _("Unknown Literotica feed.")
    end

    local page = math.max(1, math.floor(tonumber(opts.page) or 1))
    local page_size = FEED_PAGE_SIZE
    if opts.page_size then
        local requested = math.floor(tonumber(opts.page_size) or 0)
        if requested >= 1 then
            page_size = math.min(requested, 200)
        end
    end
    local params = { page = page }
    if PERIOD_FEEDS[kind] then
        params.period = opts.period or "month"
    end
    if opts.category then
        params.category = math.floor(tonumber(opts.category) or 0)
        if params.category < 1 then
            params.category = nil
        end
    end
    if kind == "search" then
        if type(opts.query) ~= "string" or opts.query:match("^%s*$") then
            return nil, _("Enter something to search for.")
        end
        params.query = opts.query
        if type(opts.sort) == "string" and opts.sort ~= "" then
            params.sort = opts.sort
        end
    end

    if kind == "author" then
        local username = opts.author
        if type(username) ~= "string" or username == "" then
            return nil, _("This story does not name an author.")
        end
        path = "users/" .. urlEncode(username) .. "/series_and_works"
        params.pageSize = AUTHOR_PAGE_SIZE
        params.listType = "expanded"
        params.sort = "date"
    end

    local tag_records
    if kind == "tag" then
        -- Tag stories are looked up by tag id, so the names are resolved first.
        tag_records = opts.tags
        if type(tag_records) ~= "table" or #tag_records == 0 then
            local names = opts.tag_names or {}
            local resolved, tag_error = Liter.fetchTags(names)
            if not resolved then
                return nil, tag_error
            end
            local missing = {}
            for _, name in ipairs(names) do
                local wanted = tostring(name):lower()
                local hit = false
                for _, record in ipairs(resolved) do
                    if tostring(record.tag):lower() == wanted then
                        hit = true
                        break
                    end
                end
                if not hit then
                    missing[#missing + 1] = name
                end
            end
            if #resolved == 0 then
                return nil, T(_("No tag named “%1”."), table.concat(missing, "”, “"))
            end
            tag_records = resolved
            opts.tags = resolved
            opts.missing_tags = missing
        end
        local ids = {}
        for record_index, record in ipairs(tag_records) do
            ids[record_index] = record.id
        end
        params.tags = ids
        params.pageSize = page_size
        params.period = opts.period or "all"
        params.periodCheck = true
    elseif kind == "new" then
        params.pageSize = page_size
    end

    local body, err = request(API_ROOT .. path .. "?params=" .. urlEncode(JSON.encode(params)),
        "application/json")
    if not body then
        return nil, err
    end
    local decoded, decode_error = decodeJSON(body)
    if not decoded then
        return nil, decode_error
    end

    local submissions
    if kind == "new" or kind == "tag" then
        submissions = decoded.submissions
    elseif kind == "author" then
        -- An author page lists works; a work is either one story or a series
        -- whose chapters are in `parts`, which is what the reader wants here.
        submissions = {}
        for work_index, work in ipairs(decoded.data or {}) do
            local parts = type(work) == "table" and work.parts
            if type(parts) == "table" and #parts > 0 then
                for part_index, part in ipairs(parts) do
                    submissions[#submissions + 1] = part
                end
            else
                submissions[#submissions + 1] = work
            end
        end
    else
        submissions = decoded.data
    end
    if type(submissions) ~= "table" then
        return nil, _("Literotica returned an unexpected feed.")
    end

    local items = {}
    for submission_index, submission in ipairs(submissions) do
        local story = storyFromSubmission(submission)
        if story then
            items[#items + 1] = story
        end
    end

    local result = {
        kind = kind,
        page = page,
        items = items,
    }
    if kind == "tag" then
        result.tags = tag_records
        result.missing_tags = opts.missing_tags
    end

    if kind == "search" then
        local meta = type(decoded.meta) == "table" and decoded.meta or {}
        local search_page_size = tonumber(meta.pageSize) or FEED_PAGE_SIZE
        local total = tonumber(meta.total) or 0
        result.total = total
        result.has_more = page * search_page_size < total
    elseif kind == "new" then
        -- The "new" feed has no pagination metadata; an empty page is the end.
        result.has_more = #items > 0
    elseif kind == "tag" then
        local meta = type(decoded.meta) == "table" and decoded.meta or {}
        local total = tonumber(meta.submissions_count) or 0
        result.total = total
        result.has_more = page * page_size < total
    else
        local current = tonumber(decoded.current_page)
        local last_page = tonumber(decoded.last_page)
        if current then
            result.page = current
        end
        result.last_page = last_page
        result.total = tonumber(decoded.total)
        result.has_more = last_page ~= nil and result.page < last_page or false
    end

    return result
end

-- Fetch one content page of a story.
function Liter.fetchStoryPage(slug, page_number)
    if not validSlug(slug) then
        return nil, _("The story name is invalid.")
    end
    page_number = math.max(1, math.floor(tonumber(page_number) or 1))

    local params = { contentPage = page_number }
    local body, err = request(API_ROOT .. "stories/" .. slug .. "?params=" .. urlEncode(JSON.encode(params)),
        "application/json")
    if not body then
        return nil, err
    end
    local decoded, decode_error = decodeJSON(body)
    if not decoded then
        return nil, decode_error
    end

    local metadata = decoded.submission
    local page_text = decoded.pageText
    if type(metadata) ~= "table" then
        return nil, _("Literotica's response did not contain story data.")
    end
    if type(page_text) ~= "string" or page_text == "" then
        return nil, _("Literotica's response did not contain story content.")
    end

    local story = storyFromSubmission(metadata)
    if not story then
        return nil, _("Literotica did not provide a story title.")
    end
    story.slug = slug
    story.id = story.id or slug
    story.page_count = tonumber(type(decoded.meta) == "table" and decoded.meta.pages_count) or 1
    if story.page_count < 1 then
        story.page_count = 1
    end
    story.page_number = page_number
    story.page_text = page_text
    return story
end

-- Fetch all content pages of a story and return it with story.pages (array).
-- first_page may be an already fetched page 1, so callers do not request it twice.
function Liter.fetchStory(slug, on_progress, first_page)
    local first, err = first_page
    if not first then
        first, err = Liter.fetchStoryPage(slug, 1)
        if not first then
            return nil, err
        end
    end
    slug = slug or first.slug
    if first.page_count > MAX_PAGES then
        return nil, _("This story has an unusually large number of pages, so it was not downloaded.")
    end

    local pages = { first.page_text }
    for page_number = 2, first.page_count do
        if on_progress then
            on_progress(page_number, first.page_count)
        end
        socket.sleep(PAGE_DELAY)
        local page, page_error = Liter.fetchStoryPage(slug, page_number)
        if not page then
            return nil, page_error
        end
        if page.id ~= first.id then
            return nil, _("The story changed while its pages were being retrieved.")
        end
        pages[page_number] = page.page_text
    end

    first.pages = pages
    return first
end

return Liter
