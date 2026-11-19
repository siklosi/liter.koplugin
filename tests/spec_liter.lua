local Runner = require("runner")
local http = require("socket.http")
local JSON = require("json")
local Liter = require("liter")

local fixture = Runner.fixture
local eq = Runner.eq
local ok = Runner.ok
local contains = Runner.contains

local function reset(handler)
    http._requests = {}
    http._responses = {}
    http._handler = handler
end

local function lastParams()
    return Runner.decodeParams(http._requests[#http._requests])
end

Runner.test("static period and category tables", function()
    eq(#Liter.periods, 4)
    eq(Liter.periods[1].id, "week")
    eq(Liter.periods[4].id, "all")
    ok(#Liter.categories >= 30)
    eq(Liter.categories[20].id, 31)
    eq(Liter.categories[20].name, "BDSM")
    eq(#Liter.searchSorts, 4)
    eq(Liter.searchSorts[2].id, "date desc")
end)

Runner.test("url encoding keeps unreserved characters", function()
    eq(Liter.urlEncode('{"page":1}'), "%7B%22page%22%3A1%7D")
    eq(Liter.urlEncode("a-b_c.d~e"), "a-b_c.d~e")
end)

Runner.test("fetchFeed toprated sends page, period and category", function()
    reset(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local feed, err = Liter.fetchFeed("toprated", { page = 2, period = "month", category = 31 })
    ok(feed, err)
    eq(feed.items[1].title, "Safe Story One")
    eq(feed.items[1].slug, "safe-story-one")
    eq(feed.items[1].author, "Author Alpha")
    eq(feed.items[1].words, 1200)
    eq(feed.items[2].author, "Author Beta") -- falls back to author.username
    eq(feed.page, 1) -- comes from current_page in the response
    eq(feed.has_more, true) -- last_page 5
    contains(http._requests[1], "/api/3/stories/toprated?params=")
    local params = lastParams()
    eq(params.page, 2)
    eq(params.period, "month")
    eq(params.category, 31)
end)

Runner.test("fetchFeed new uses submissions and keeps paging", function()
    reset(function()
        return { body = fixture("feed_new.json") }
    end)
    local feed, err = Liter.fetchFeed("new", { page = 1 })
    ok(feed, err)
    eq(#feed.items, 1)
    eq(feed.items[1].title, "Brand New Story")
    eq(feed.has_more, true)
    contains(http._requests[1], "/api/3/stories/new?params=")
    eq(lastParams().page, 1)
end)

Runner.test("fetchFeed new with empty page stops paging", function()
    reset(function()
        return { body = '{"meta":{"submissions_count":0},"submissions":[]}' }
    end)
    local feed = Liter.fetchFeed("new", { page = 9 })
    eq(#feed.items, 0)
    eq(feed.has_more, false)
end)

Runner.test("fetchFeed search sets has_more from meta total", function()
    reset(function(url)
        if Runner.decodeParams(url).page == 2 then
            return { body = fixture("feed_search_page2.json") }
        end
        return { body = fixture("feed_search_page1.json") }
    end)
    local first = Liter.fetchFeed("search", { page = 1, query = "love" })
    eq(first.has_more, true)
    eq(first.items[1].title, "Search Hit One")
    contains(http._requests[1], "/api/3/search/stories?params=")
    eq(lastParams().query, "love")

    local second = Liter.fetchFeed("search", { page = 2, query = "love" })
    eq(second.has_more, false)
    eq(second.items[1].title, "Search Hit Two")
end)

Runner.test("fetchFeed search forwards the chosen sort", function()
    reset(function()
        return { body = fixture("feed_search_page1.json") }
    end)
    local feed, err = Liter.fetchFeed("search", {
        page = 1, query = "love", sort = "date desc",
    })
    ok(feed, err)
    eq(lastParams().sort, "date desc")
end)

Runner.test("fetchFeed rejects empty search and unknown kinds", function()
    local feed, err = Liter.fetchFeed("search", { query = "   " })
    eq(feed, nil)
    eq(err, "Enter something to search for.")
    local feed2, err2 = Liter.fetchFeed("nope", {})
    eq(feed2, nil)
    eq(err2, "Unknown Literotica feed.")
end)

Runner.test("fetchStoryPage parses submission and contentPage", function()
    reset(function()
        return { body = fixture("story_page1.json") }
    end)
    local story, err = Liter.fetchStoryPage("three-page-story", 2)
    ok(story, err)
    eq(story.title, "Three Page Story")
    eq(story.author, "Author Zeta")
    eq(story.id, "400001")
    eq(story.page_count, 3)
    eq(story.page_number, 2)
    contains(story.page_text, "First paragraph")
    contains(http._requests[1], "/api/3/stories/three-page-story?params=")
    eq(lastParams().contentPage, 2)
end)

Runner.test("fetchStoryPage rejects an invalid slug", function()
    local story, err = Liter.fetchStoryPage("bad slug!", 1)
    eq(story, nil)
    eq(err, "The story name is invalid.")
end)

Runner.test("fetchStory merges every content page in order", function()
    reset(function(url)
        local page = Runner.decodeParams(url).contentPage
        return { body = fixture("story_page" .. tostring(page) .. ".json") }
    end)
    local story, err = Liter.fetchStory("three-page-story")
    ok(story, err)
    eq(#story.pages, 3)
    eq(story.pages[1], story.page_text)
    contains(story.pages[2], "Page two text.")
    contains(story.pages[3], "Page three closes it out.")
    eq(#http._requests, 3)
end)

Runner.test("fetchStory aborts when the story id changes", function()
    reset(function(url)
        local page = Runner.decodeParams(url).contentPage
        if page == 2 then
            local body = fixture("story_page2.json"):gsub("400001", "999999")
            return { body = body }
        end
        return { body = fixture("story_page1.json") }
    end)
    local story, err = Liter.fetchStory("three-page-story")
    eq(story, nil)
    eq(err, "The story changed while its pages were being retrieved.")
end)

Runner.test("fetchStory accepts an already fetched first page", function()
    reset(function(url)
        local page = Runner.decodeParams(url).contentPage
        return { body = fixture("story_page" .. tostring(page) .. ".json") }
    end)
    local first = Liter.fetchStoryPage("three-page-story", 1)
    ok(first)
    local story, err = Liter.fetchStory(first.slug, nil, first)
    ok(story, err)
    eq(#story.pages, 3)
    eq(#http._requests, 3) -- page 1 once, then 2 and 3
end)

Runner.test("request retries a 429 and then succeeds", function()
    local attempts = 0
    reset(function()
        attempts = attempts + 1
        if attempts == 1 then
            return {
                body = "",
                status = 429,
                status_text = "HTTP 429 Too Many Requests",
                headers = { ["retry-after"] = "0" },
            }
        end
        return { body = fixture("feed_new.json") }
    end)
    local feed, err = Liter.fetchFeed("new", { page = 1 })
    ok(feed, err)
    eq(attempts, 2)
end)

Runner.test("request does not retry a permanent 404", function()
    local attempts = 0
    reset(function()
        attempts = attempts + 1
        return { body = "", status = 404, status_text = "HTTP 404 Not Found" }
    end)
    local feed, err = Liter.fetchFeed("new", { page = 1 })
    eq(feed, nil)
    eq(err, "HTTP 404 Not Found")
    eq(attempts, 1)
end)

Runner.test("request rejects truncated and failed responses", function()
    reset(function()
        return { body = "{}", headers = { ["content-length"] = "500" } }
    end)
    local feed, err = Liter.fetchFeed("new", {})
    eq(feed, nil)
    eq(err, "The server returned an incomplete response.")

    reset(function()
        return { body = "", status = 500, status_text = "HTTP 500 Internal Server Error" }
    end)
    local feed2, err2 = Liter.fetchFeed("new", {})
    eq(feed2, nil)
    eq(err2, "HTTP 500 Internal Server Error")

    reset(function()
        return { body = "not json" }
    end)
    local feed3, err3 = Liter.fetchFeed("new", {})
    eq(feed3, nil)
    eq(err3, "Literotica returned malformed data.")
end)

Runner.test("fetchTags resolves names to tag ids", function()
    reset(function()
        return { body = JSON.encode({ { id = 184, tag = "romance" }, { id = 153222, tag = "slow burn" } }) }
    end)
    local tags, err = Liter.fetchTags({ "Romance", "slow burn" })
    ok(tags, err)
    eq(#tags, 2)
    eq(tags[1].id, 184)
    eq(tags[1].tag, "romance")
    eq(tags[2].id, 153222)
    contains(http._requests[1], "/api/3/tagsportal/by-name?params=")

    reset(function()
        return { body = "[]" }
    end)
    local none = Liter.fetchTags({ "zzz" })
    eq(#none, 0)

    reset(function()
        return { body = '{"success":false,"message":"bad"}' }
    end)
    local broken, broken_error = Liter.fetchTags({ "x" })
    eq(broken, nil)
    eq(broken_error, "Literotica did not accept the tag search.")
end)

Runner.test("fetchFeed tag resolves names, then asks for stories by tag id", function()
    reset(function(url)
        if url:find("tagsportal/by-name", 1, true) then
            return { body = JSON.encode({ { id = 184, tag = "romance" } }) }
        end
        return { body = JSON.encode({
            meta = { submissions_count = 1 },
            submissions = {
                {
                    id = 1, url = "a-story", title = "A Story", authorname = "A",
                    words_count = 900, category = 15,
                    tags = { { id = 184, tag = "romance" } },
                },
            },
        }) }
    end)
    local feed, err = Liter.fetchFeed("tag", { tag_names = { "Romance" }, page = 1 })
    ok(feed, err)
    eq(#http._requests, 2)
    eq(feed.tags[1].tag, "romance")
    eq(feed.total, 1)
    eq(feed.items[1].tags[1], "romance")
    local params = lastParams()
    eq(table.concat(params.tags, ","), "184")
    eq(params.pageSize, 50)
    eq(params.period, "all")
    eq(params.periodCheck, true)
end)

Runner.test("fetchFeed tag reports a name the site does not know", function()
    reset(function()
        return { body = "[]" }
    end)
    local feed, err = Liter.fetchFeed("tag", { tag_names = { "zzz" } })
    eq(feed, nil)
    eq(err, "No tag named “zzz”.")
end)

Runner.test("fetchFeed tag keeps the ids it already resolved", function()
    reset(function()
        return { body = JSON.encode({ meta = { submissions_count = 1 }, submissions = {} }) }
    end)
    local feed, err = Liter.fetchFeed("tag", {
        tags = { { id = 184, tag = "romance" } },
        page = 2,
    })
    ok(feed, err)
    eq(#http._requests, 1) -- no by-name lookup
    eq(lastParams().page, 2)
end)

Runner.test("fetchTopTags returns the site's tags with their counts", function()
    reset(function()
        return { body = JSON.encode({ tags = {
            { id = 47, tag = "anal", cnt = 63893 },
            { id = 184, tag = "romance", cnt = 34391 },
        } }) }
    end)
    local tags, err = Liter.fetchTopTags()
    ok(tags, err)
    eq(#tags, 2)
    eq(tags[1].tag, "anal")
    eq(tags[1].count, 63893)
    contains(http._requests[1], "/api/3/tagsportal/top?params=")
end)

Runner.test("fetchRandom returns one story", function()
    reset(function()
        return { body = JSON.encode({ {
            id = 5, name = "Random Story", url = "random-story",
            description = "Picked for you.", tag = "midnight massage",
        } }) }
    end)
    local story, err = Liter.fetchRandom()
    ok(story, err)
    eq(story.slug, "random-story")
    eq(story.title, "Random Story")
    eq(story.description, "Picked for you.")
    contains(http._requests[1], "tagsportal/single_submission/random")
end)

Runner.test("fetchFeed topcommented is a period feed", function()
    reset(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local feed, err = Liter.fetchFeed("topcommented", { period = "week", page = 1 })
    ok(feed, err)
    eq(feed.items[1].title, "Safe Story One")
    contains(http._requests[1], "/api/3/stories/topcommentednew?params=")
    eq(lastParams().period, "week")
end)

Runner.test("fetchFeed author lists the chapters of each work", function()
    reset(function()
        return { body = JSON.encode({
            current_page = 1, last_page = 2, total = 2,
            data = {
                { title = "Series", url = "series", parts = {
                    { id = 11, url = "series-ch-01", title = "Series Ch. 01", authorname = "A", words_count = 100, rate_all = 4.5 },
                    { id = 12, url = "series-ch-02", title = "Series Ch. 02", authorname = "A", words_count = 200, rate_all = 4.6 },
                } },
                { title = "Standalone", url = "standalone", authorname = "A", description = "x" },
            },
        }) }
    end)
    local feed, err = Liter.fetchFeed("author", { author = "A", page = 1 })
    ok(feed, err)
    eq(#feed.items, 3)
    eq(feed.items[1].title, "Series Ch. 01")
    eq(feed.items[2].title, "Series Ch. 02")
    eq(feed.items[3].title, "Standalone")
    eq(feed.has_more, true) -- last_page 2
    contains(http._requests[1], "/api/3/users/A/series_and_works?params=")
    eq(lastParams().listType, "expanded")
end)

Runner.test("storyFromSubmission reads the series the story belongs to", function()
    reset()
    local story = Liter.storyFromSubmission({
        id = 1200, url = "foo-2", title = "Foo 2", authorname = "A",
        series = { meta = { title = "Foo", order = { 1100, 1200, 1300 } } },
    })
    eq(story.series_title, "Foo")
    eq(story.series_position, 2)

    local plain = Liter.storyFromSubmission({ id = 1, url = "a", title = "A" })
    eq(plain.series_title, nil)
    eq(plain.series_position, nil)
end)

return true
