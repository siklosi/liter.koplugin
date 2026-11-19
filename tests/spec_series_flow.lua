-- Plugin-level series behaviour: series folders (with confirmation), chapter
-- navigation, end-of-story prompt, cached list grouping.
local Runner = require("runner")
local JSON = require("json")
local http = require("socket.http")
local UIManager = require("ui/uimanager")
local Trapper = require("ui/trapper")
local ReaderUI = require("apps/reader/readerui")
local FileManager = require("apps/filemanager/filemanager")
local Dispatcher = require("dispatcher")
local Document = require("liter_document")
local Series = require("liter_series")
local lfs = require("libs/libkoreader-lfs")

if G_reader_settings == nil then
    G_reader_settings = {
        readSetting = function(_, key)
            if key == "home_dir" then
                return "tests/tmp/home"
            end
            return nil
        end,
    }
end

local Plugin = require("main")

local eq = Runner.eq
local ok = Runner.ok
local contains = Runner.contains
local not_contains = Runner.not_contains

local ROOT = "tests/tmp/home/books/stories"
local FOO_KEY = Series.key("Author Zeta", "Foo")

local function cleanTmp()
    if package.config:sub(1, 1) == "\\" then
        os.execute('rmdir /s /q "tests\\tmp" 2>nul')
    else
        os.execute('rm -rf "tests/tmp"')
    end
end

-- slug -> { id, title, author }; served as single-page stories.
local chapters = {}
-- candidates returned by the search endpoint
local search_results = {}

local function addChapter(slug, id, title, author)
    chapters[slug] = { id = id, slug = slug, title = title, author = author or "Author Zeta" }
end

local function submission(chapter)
    return {
        id = chapter.id,
        url = chapter.slug,
        title = chapter.title,
        authorname = chapter.author,
        description = "",
        words_count = 800,
        rate_all = 4.5,
        view_count = 1,
        category = 15,
    }
end

local function handler(url)
    if url:find("/api/3/search/stories", 1, true) then
        local data = {}
        for result_index, chapter in ipairs(search_results) do
            data[#data + 1] = submission(chapter)
        end
        return { body = JSON.encode({ data = data, meta = { pageSize = 50, total = #data } }) }
    end
    local slug = url:match("/api/3/stories/([^/?]+)%?")
    local chapter = slug and chapters[slug]
    if not chapter then
        return { body = "{}", status = 404, status_text = "HTTP/1.1 404 Not Found" }
    end
    return {
        body = JSON.encode({
            meta = { pages_count = 1 },
            submission = submission(chapter),
            pageText = "Text of " .. chapter.title .. ".",
        }),
    }
end

local function resetAll()
    cleanTmp()
    UIManager:reset()
    Trapper.current_widget = nil
    Trapper.confirm_answers = {}
    Trapper.confirmations = {}
    Trapper.auto_decline = { "Download all chapters" }
    ReaderUI:reset()
    http._requests = {}
    http._responses = {}
    http._handler = handler
    chapters = {}
    search_results = {}
    FileManager.instance = {
        onSetupShowReader = function() end,
        reinit = function() end,
    }
    addChapter("foo-ch-01", 1, "Foo Ch. 01")
    addChapter("foo-ch-02", 2, "Foo Ch. 02")
    addChapter("foo-ch-03", 3, "Foo Ch. 03")
    addChapter("plain-story", 9, "Plain Story")
end

local function newPlugin()
    return Plugin:new{
        ui = {
            menu = { registerToMainMenu = function() end },
            switchDocument = function(_, path)
                table.insert(ReaderUI.opened, path)
            end,
        },
    }
end

local function open(plugin, slug)
    plugin:openStory({ slug = slug, title = slug })
end

local function lastPath()
    return ReaderUI.opened[#ReaderUI.opened]
end

local function lastWidget()
    return UIManager.shown[#UIManager.shown]
end

local function isDirectory(path)
    return lfs.attributes(path, "mode") == "directory"
end

-- ---------------------------------------------------------------- folders

Runner.test("series: the first chapter asks once, later chapters follow silently", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")

    eq(#Trapper.confirmations, 1)
    contains(Trapper.confirmations[1].text, "“Foo Ch. 01” looks like part of a series")
    contains(Trapper.confirmations[1].text, "named “Foo”")
    eq(Trapper.confirmations[1].cancel_text, "No")
    eq(Trapper.confirmations[1].ok_text, "Yes")

    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 01 - 1.html")
    ok(Document.exists(lastPath()))
    eq(plugin:getSeriesFolders()[FOO_KEY], "Foo")
    eq(plugin:getCache()["foo-ch-01"].path, lastPath())
    eq(plugin:getCache()["foo-ch-01"].chapter, 1)

    open(plugin, "foo-ch-02")
    eq(#Trapper.confirmations, 1) -- no second question
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 02 - 2.html")
    ok(Document.exists(lastPath()))
end)

Runner.test("series: a plain story never asks and goes to the stories folder", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "plain-story")
    eq(#Trapper.confirmations, 0)
    eq(lastPath(), ROOT .. "/Plain Story - 9.html")
end)

Runner.test("series: declining is remembered and chapters stay flat", function()
    resetAll()
    Trapper.confirm_answers = { false }
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    eq(#Trapper.confirmations, 1)
    eq(lastPath(), ROOT .. "/Foo Ch. 01 - 1.html")
    eq(plugin:getSeriesFolders()[FOO_KEY], false)

    open(plugin, "foo-ch-02")
    eq(#Trapper.confirmations, 1)
    eq(lastPath(), ROOT .. "/Foo Ch. 02 - 2.html")
    ok(not isDirectory(ROOT .. "/Foo"))
end)

Runner.test("series: the answer survives a new plugin instance (settings)", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    local folders = plugin:getSeriesFolders()
    local second = newPlugin()
    second.settings:saveSetting("series_folders", folders)
    open(second, "foo-ch-02")
    eq(#Trapper.confirmations, 1)
    contains(lastPath(), "/Foo/")
end)

Runner.test("series: 'always' mode uses the folder without asking", function()
    resetAll()
    local plugin = newPlugin()
    plugin:setSeriesMode("always")
    open(plugin, "foo-ch-01")
    eq(#Trapper.confirmations, 0)
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 01 - 1.html")
    eq(plugin:getSeriesFolders()[FOO_KEY], "Foo")
end)

Runner.test("series: 'never' mode neither asks nor stores anything", function()
    resetAll()
    local plugin = newPlugin()
    plugin:setSeriesMode("never")
    open(plugin, "foo-ch-01")
    eq(#Trapper.confirmations, 0)
    eq(lastPath(), ROOT .. "/Foo Ch. 01 - 1.html")
    eq(next(plugin:getSeriesFolders()), nil)
end)

Runner.test("series: an invalid mode is ignored and the default is 'ask'", function()
    resetAll()
    local plugin = newPlugin()
    eq(plugin:getSeriesMode(), "ask")
    plugin:setSeriesMode("sometimes")
    eq(plugin:getSeriesMode(), "ask")
    plugin.settings:saveSetting("series_mode", "garbage")
    eq(plugin:getSeriesMode(), "ask")
end)

Runner.test("series: same title by another author gets its own folder", function()
    resetAll()
    addChapter("foo-b-ch-01", 21, "Foo Ch. 01", "Author Beta")
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    open(plugin, "foo-b-ch-01")
    eq(#Trapper.confirmations, 2)
    contains(Trapper.confirmations[2].text, "named “Foo - Author Beta”")
    eq(lastPath(), ROOT .. "/Foo - Author Beta/Foo Ch. 01 - 21.html")
end)

Runner.test("series: settings menu changes the mode and forgets choices", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    ok(next(plugin:getSeriesFolders()) ~= nil)

    local items = plugin:settingsItems()
    local function setting(text)
        for _, item in ipairs(items) do
            if item.text == text then
                return item
            end
        end
    end

    local ask = setting("Ask before creating a series folder")
    ok(ask)
    ok(ask.checked_func())
    setting("Never use series folders").callback()
    eq(plugin:getSeriesMode(), "never")
    ok(setting("Never use series folders").checked_func())
    eq(ask.checked_func(), false)

    setting("Forget series folder choices").callback()
    local confirm = lastWidget()
    contains(confirm.text, "Forget which series")
    confirm.ok_callback()
    eq(next(plugin:getSeriesFolders()), nil)
    ok(Document.exists(ROOT .. "/Foo/Foo Ch. 01 - 1.html")) -- files stay

    local next_item = setting("Offer next chapter at the end of a story")
    eq(plugin:isOfferNextEnabled(), true)
    ok(next_item.checked_func())
    next_item.callback()
    eq(plugin:isOfferNextEnabled(), false)
    next_item.callback()
    eq(plugin:isOfferNextEnabled(), true)
end)

-- --------------------------------------------------------------- deletion

Runner.test("series: deleting the last chapter removes the empty folder only", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    open(plugin, "foo-ch-02")
    open(plugin, "plain-story")
    ok(isDirectory(ROOT .. "/Foo"))

    ok(plugin:deleteCachedEntry(plugin:getCache()["foo-ch-01"]))
    ok(isDirectory(ROOT .. "/Foo")) -- chapter 2 is still in it
    ok(Document.exists(ROOT .. "/Foo/Foo Ch. 02 - 2.html"))

    ok(plugin:deleteCachedEntry(plugin:getCache()["foo-ch-02"]))
    ok(not isDirectory(ROOT .. "/Foo"))

    ok(plugin:deleteCachedEntry(plugin:getCache()["plain-story"]))
    ok(isDirectory(ROOT)) -- the stories root is never removed
end)

Runner.test("series: clear cache removes series folders too", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    open(plugin, "foo-ch-02")
    plugin:clearCache()
    ok(not isDirectory(ROOT .. "/Foo"))
    ok(isDirectory(ROOT))
    eq(next(plugin:getCache()), nil)
end)

Runner.test("series: a folder holding foreign files is not removed", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    local stray = assert(io.open(ROOT .. "/Foo/notes.txt", "wb"))
    stray:write("mine")
    stray:close()
    ok(plugin:deleteCachedEntry(plugin:getCache()["foo-ch-01"]))
    ok(isDirectory(ROOT .. "/Foo"))
end)

Runner.test("series: folders outside the stories folder are never removed", function()
    resetAll()
    local plugin = newPlugin()
    -- e.g. stories saved by an older version in books/Literotica
    os.execute('mkdir -p "tests/tmp/home/books/Literotica"')
    ok(isDirectory("tests/tmp/home/books/Literotica"))
    eq(plugin:removeEmptySeriesFolder("tests/tmp/home/books/Literotica/Old - 5.html"), false)
    ok(isDirectory("tests/tmp/home/books/Literotica"))
    -- a sibling whose name merely starts with the stories folder's name
    os.execute('mkdir -p "tests/tmp/home/books/stories-extra"')
    eq(plugin:removeEmptySeriesFolder("tests/tmp/home/books/stories-extra/x.html"), false)
    ok(isDirectory("tests/tmp/home/books/stories-extra"))
    eq(plugin:removeEmptySeriesFolder(nil), false)
    eq(plugin:removeEmptySeriesFolder("no-slash.html"), false)
end)

Runner.test("series: the open story is not deleted and its folder stays", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    plugin.ui.document = { file = lastPath() }
    eq(plugin:deleteCachedEntry(plugin:getCache()["foo-ch-01"]), false)
    ok(Document.exists(lastPath()))
    ok(isDirectory(ROOT .. "/Foo"))
end)

-- ------------------------------------------------------------- navigation

Runner.test("chapters: a cached neighbour opens without any request", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    open(plugin, "foo-ch-02")
    local first_path = plugin:getCache()["foo-ch-01"].path
    local second_path = plugin:getCache()["foo-ch-02"].path

    plugin.ui.document = { file = first_path }
    http._requests = {}
    plugin:openAdjacentChapter(1)
    eq(lastPath(), second_path)
    eq(#http._requests, 0)

    plugin.ui.document = { file = second_path }
    plugin:openAdjacentChapter(-1)
    eq(lastPath(), first_path)
    eq(#http._requests, 0)
end)

Runner.test("chapters: the next chapter is found by counting up the slug", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    plugin.ui.document = { file = lastPath() }
    http._requests = {}

    plugin:openAdjacentChapter(1)

    eq(#http._requests, 1) -- one lookup; page 1 is reused for the download
    contains(http._requests[1], "/api/3/stories/foo-ch-02?")
    eq(#Trapper.confirmations, 1) -- the series folder was already decided
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 02 - 2.html")
    ok(Document.exists(lastPath()))
    eq(plugin:getCache()["foo-ch-02"].chapter, 2)
end)

Runner.test("chapters: previous chapter counts the slug down", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-02")
    plugin.ui.document = { file = lastPath() }
    http._requests = {}
    plugin:openAdjacentChapter(-1)
    contains(http._requests[1], "/api/3/stories/foo-ch-01?")
    contains(lastPath(), "Foo Ch. 01 - 1.html")
end)

Runner.test("chapters: a wrong slug guess falls back to search", function()
    resetAll()
    -- foo-ch-02 exists but is a different story; the real chapter has another slug
    addChapter("foo-ch-02", 50, "Other Tale Ch. 02")
    addChapter("foo-part-two", 22, "Foo Ch. 02")
    search_results = {
        { id = 70, slug = "foo-ch-02-imposter", title = "Foo Ch. 02", author = "Someone Else" },
        { id = 22, slug = "foo-part-two", title = "Foo Ch. 02", author = "Author Zeta" },
    }
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    plugin.ui.document = { file = lastPath() }
    http._requests = {}

    plugin:openAdjacentChapter(1)

    -- ten slug guesses (02, 2, 02-1, 2-1, 02-2, 2-2, then double-chapter forms),
    -- search, download of the match
    eq(#http._requests, 12)
    contains(http._requests[1], "/api/3/stories/foo-ch-02?")
    contains(http._requests[3], "/api/3/stories/foo-ch-02-1?")
    contains(http._requests[11], "/api/3/search/stories?")
    contains(http._requests[12], "/api/3/stories/foo-part-two?")
    eq(Runner.decodeParams(http._requests[11]).query, "Foo")
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 02 - 22.html")
    eq(plugin:getCache()["foo-part-two"].chapter, 2)
end)

Runner.test("chapters: nothing found shows a message and is remembered", function()
    resetAll()
    chapters["foo-ch-02"] = nil
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    local opened_before = #ReaderUI.opened
    plugin.ui.document = { file = lastPath() }

    plugin:openAdjacentChapter(1)

    eq(#ReaderUI.opened, opened_before)
    local widget = lastWidget()
    ok(widget.is_infomessage)
    eq(widget.text, "No next chapter found.")
    ok(plugin:getCache()["foo-ch-01"].no_next_at)
end)

Runner.test("chapters: a failed lookup (network) is reported, not remembered", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    plugin.ui.document = { file = lastPath() }
    http._handler = function()
        return { body = "", status = 503, status_text = "HTTP/1.1 503 Service Unavailable" }
    end

    plugin:openAdjacentChapter(1)

    local widget = lastWidget()
    ok(widget.is_infomessage)
    contains(widget.text, "503")
    eq(plugin:getCache()["foo-ch-01"].no_next_at, nil)
end)

Runner.test("chapters: guards for first chapter, plain story and nothing cached", function()
    resetAll()
    local plugin = newPlugin()
    plugin:openAdjacentChapter(1)
    eq(lastWidget().text, "Open a Literotica story first.")

    open(plugin, "plain-story")
    plugin.ui.document = { file = lastPath() }
    http._requests = {}
    plugin:openAdjacentChapter(1)
    eq(lastWidget().text, "This story does not look like part of a series.")

    open(plugin, "foo-ch-01")
    plugin.ui.document = { file = lastPath() }
    http._requests = {}
    plugin:openAdjacentChapter(-1)
    eq(lastWidget().text, "This is the first chapter.")
    eq(#http._requests, 0)
end)

Runner.test("chapters: without an open book the last read story is used", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    plugin.ui.document = nil
    http._requests = {}
    plugin:openAdjacentChapter(1)
    contains(lastPath(), "Foo Ch. 02 - 2.html")
end)

Runner.test("chapters: cache entries from older versions still navigate", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    open(plugin, "foo-ch-02")
    local cache = plugin:getCache()
    for slug, entry in pairs(cache) do
        entry.series_key, entry.series_base, entry.chapter, entry.pad = nil, nil, nil, nil
    end
    plugin:setCache(cache)

    plugin.ui.document = { file = cache["foo-ch-01"].path }
    http._requests = {}
    plugin:openAdjacentChapter(1)
    eq(lastPath(), cache["foo-ch-02"].path)
    eq(#http._requests, 0)
end)

Runner.test("chapters: menu entries and gesture actions are wired up", function()
    resetAll()
    local plugin = newPlugin()
    local menu_items = {}
    plugin:addToMainMenu(menu_items)
    local menu = menu_items.liter
    eq(menu.sub_item_table[11].text, "Next chapter")
    eq(menu.sub_item_table[12].text, "Previous chapter")

    ok(Dispatcher.actions.liter_next_chapter)
    eq(Dispatcher.actions.liter_next_chapter.event, "LiterNextChapter")
    eq(Dispatcher.actions.liter_previous_chapter.event, "LiterPreviousChapter")
    eq(Dispatcher.actions.liter_next_chapter.general, true)

    open(plugin, "foo-ch-01")
    open(plugin, "foo-ch-02")
    plugin.ui.document = { file = plugin:getCache()["foo-ch-01"].path }
    menu.sub_item_table[11].callback()
    contains(lastPath(), "Foo Ch. 02 - 2.html")

    plugin.ui.document = { file = plugin:getCache()["foo-ch-02"].path }
    eq(plugin:onLiterPreviousChapter(), true)
    contains(lastPath(), "Foo Ch. 01 - 1.html")
    plugin.ui.document = { file = plugin:getCache()["foo-ch-01"].path }
    eq(plugin:onLiterNextChapter(), true)
    contains(lastPath(), "Foo Ch. 02 - 2.html")
end)

-- ------------------------------------------------------------ end of book

Runner.test("end of story: offers the next chapter once", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    plugin.ui.document = { file = lastPath() }
    local shown_before = #UIManager.shown

    eq(plugin:onEndOfBook(), nil) -- the event is not consumed
    eq(#UIManager.shown, shown_before + 1)
    local prompt = lastWidget()
    eq(prompt.text, "You reached the end of chapter 1. Open chapter 2?")

    plugin:onEndOfBook()
    eq(#UIManager.shown, shown_before + 1) -- not asked twice for the same story

    prompt.ok_callback()
    contains(lastPath(), "Foo Ch. 02 - 2.html")
end)

Runner.test("end of story: stays quiet when it should", function()
    resetAll()
    local plugin = newPlugin()

    -- not a cached plugin story
    plugin.ui.document = { file = "somewhere/else.epub" }
    local shown = #UIManager.shown
    plugin:onEndOfBook()
    eq(#UIManager.shown, shown)

    -- a plain story
    open(plugin, "plain-story")
    plugin.ui.document = { file = lastPath() }
    shown = #UIManager.shown
    plugin:onEndOfBook()
    eq(#UIManager.shown, shown)

    -- switched off in the settings
    open(plugin, "foo-ch-01")
    plugin.ui.document = { file = lastPath() }
    plugin:setOfferNextEnabled(false)
    shown = #UIManager.shown
    plugin:onEndOfBook()
    eq(#UIManager.shown, shown)

    -- no document at all (file browser)
    plugin.ui.document = nil
    plugin:onEndOfBook()
    eq(#UIManager.shown, shown)
end)

Runner.test("end of story: no prompt after the last chapter was looked up", function()
    resetAll()
    chapters["foo-ch-02"] = nil
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    plugin.ui.document = { file = lastPath() }
    plugin:openAdjacentChapter(1) -- finds nothing, remembers it
    plugin.offered_next = {}
    local shown = #UIManager.shown
    plugin:onEndOfBook()
    eq(#UIManager.shown, shown)
end)

-- ------------------------------------------------------------ cached list

Runner.test("cached stories: chapters of a series are grouped", function()
    resetAll()
    local plugin = newPlugin()
    open(plugin, "foo-ch-02")
    open(plugin, "foo-ch-01")
    open(plugin, "plain-story")

    local items = plugin:getCachedMenuItems()
    local group, plain
    for item_index, item in ipairs(items) do
        if item.text == "Foo (2 chapters)" then
            group = item
        elseif item.text == "Plain Story — Author Zeta" then
            plain = item
        end
    end
    ok(group)
    ok(plain)
    eq(#group.sub_item_table, 2)
    eq(group.sub_item_table[1].text, "Foo Ch. 01") -- by chapter, not by recency
    eq(group.sub_item_table[2].text, "Foo Ch. 02")

    ReaderUI:reset()
    group.sub_item_table[2].callback()
    contains(lastPath(), "Foo Ch. 02 - 2.html")
    not_contains(items[#items].text, "Foo")
end)

-- ------------------------------------------------------- download all parts

Runner.test("download all: yes fetches every chapter into the series folder", function()
    resetAll()
    Trapper.auto_decline = {}
    -- folder question: yes, download all: yes, start from: first chapter
    Trapper.confirm_answers = { true, true, true }
    search_results = {
        chapters["foo-ch-01"], chapters["foo-ch-02"], chapters["foo-ch-03"],
        { id = 50, slug = "foo-other", title = "Foo Ch. 02", author = "Someone Else" },
    }
    local plugin = newPlugin()
    open(plugin, "foo-ch-02")

    eq(#Trapper.confirmations, 3)
    contains(Trapper.confirmations[2].text, "Download all chapters of this series now?")
    contains(Trapper.confirmations[3].text, "Start reading from chapter 2")
    eq(Trapper.confirmations[3].ok_text, "Chapter 1")

    local cache = plugin:getCache()
    for _, slug in ipairs({ "foo-ch-01", "foo-ch-02", "foo-ch-03" }) do
        ok(cache[slug])
        ok(Document.exists(cache[slug].path))
        contains(cache[slug].path, ROOT .. "/Foo/")
    end
    ok(cache["foo-other"] == nil) -- another author's chapter is ignored
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 01 - 1.html")
end)

Runner.test("download all: settings can pre-answer both questions", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true } -- the folder question only
    search_results = { chapters["foo-ch-01"], chapters["foo-ch-02"] }
    local plugin = newPlugin()
    plugin.settings:saveSetting("auto_series_download", true)
    plugin.settings:saveSetting("start_from_first", true)
    open(plugin, "foo-ch-02")

    eq(#Trapper.confirmations, 1)
    contains(Trapper.confirmations[1].text, "looks like part of a series")
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 01 - 1.html")
end)

Runner.test("download all: choosing the current chapter opens it", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true, true, false }
    local plugin = newPlugin()
    open(plugin, "foo-ch-02")
    ok(plugin:getCache()["foo-ch-01"])
    ok(plugin:getCache()["foo-ch-03"])
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 02 - 2.html")
end)

Runner.test("download all: starting from chapter 1 asks nothing about where to start", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true, true }
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    eq(#Trapper.confirmations, 2) -- folder + download all only
    ok(plugin:getCache()["foo-ch-03"])
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 01 - 1.html")
end)

Runner.test("download all: declining saves only the opened chapter", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true, false }
    local plugin = newPlugin()
    open(plugin, "foo-ch-02")
    eq(#Trapper.confirmations, 2)
    ok(plugin:getCache()["foo-ch-02"])
    ok(plugin:getCache()["foo-ch-01"] == nil)
    ok(plugin:getCache()["foo-ch-03"] == nil)
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 02 - 2.html")
end)

Runner.test("download all: not offered without a series folder or for plain stories", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { false } -- no folder
    local plugin = newPlugin()
    open(plugin, "foo-ch-02")
    eq(#Trapper.confirmations, 1)
    open(plugin, "plain-story")
    eq(#Trapper.confirmations, 1)
end)

Runner.test("download all: already cached chapters are not fetched again", function()
    resetAll()
    Trapper.auto_decline = { "Download all chapters" }
    local plugin = newPlugin()
    open(plugin, "foo-ch-01")
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true }
    http._requests = {}
    local entry = plugin:getCache()["foo-ch-01"]
    plugin:offerSeriesDownload(entry, ROOT .. "/Foo")
    local fetched_ch1 = 0
    for _, url in ipairs(http._requests) do
        if url:find("/api/3/stories/foo-ch-01?", 1, true) then
            fetched_ch1 = fetched_ch1 + 1
        end
    end
    eq(fetched_ch1, 0)
    ok(plugin:getCache()["foo-ch-03"])
end)

Runner.test("download all: a missing chapter in the middle does not stop the walk", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true, true, true }
    addChapter("foo-ch-04", 4, "Foo Ch. 04")
    chapters["foo-ch-02"] = nil -- e.g. only a "Ch. 01.5" exists there
    local plugin = newPlugin()
    open(plugin, "foo-ch-04")
    ok(plugin:getCache()["foo-ch-03"])
    ok(plugin:getCache()["foo-ch-01"])
    ok(plugin:getCache()["foo-ch-02"] == nil)
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 01 - 1.html")
end)

Runner.test("download all: says so when chapter 1 cannot be found", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true, true, true }
    addChapter("foo-ch-04", 4, "Foo Ch. 04")
    chapters["foo-ch-01"] = nil
    chapters["foo-ch-02"] = nil
    local plugin = newPlugin()
    open(plugin, "foo-ch-04")
    contains(Trapper.confirmations[3].text, "Chapter 1 could not be found")
    eq(Trapper.confirmations[3].ok_text, "Chapter 3")
    eq(lastPath(), ROOT .. "/Foo/Foo Ch. 03 - 3.html")
end)

Runner.test("download all: finds odd slugs (-02-1) and half chapters (01.5)", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true, true, true }
    chapters = {}
    addChapter("lull-ch-01", 1, "Lull Ch. 01")
    addChapter("lull-ch-01-5", 2, "Lull Ch. 01.5")
    addChapter("lull-ch-02-1", 3, "Lull Ch. 02")
    addChapter("lull-ch-03", 4, "Lull Ch. 03")
    addChapter("lull-ch-04", 5, "Lull Ch. 04")
    local plugin = newPlugin()
    open(plugin, "lull-ch-04")
    local cache = plugin:getCache()
    for _, slug in ipairs({ "lull-ch-01", "lull-ch-01-5", "lull-ch-02-1", "lull-ch-03", "lull-ch-04" }) do
        ok(cache[slug])
    end
    eq(cache["lull-ch-01-5"].chapter, 1.5)
    contains(lastPath(), "Lull Ch. 01 - 1.html")
end)

Runner.test("half chapters sit between whole ones when navigating", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true, true, true }
    chapters = {}
    addChapter("lull-ch-01", 1, "Lull Ch. 01")
    addChapter("lull-ch-01-5", 2, "Lull Ch. 01.5")
    addChapter("lull-ch-02-1", 3, "Lull Ch. 02")
    local plugin = newPlugin()
    open(plugin, "lull-ch-02-1")
    local Library = require("liter_library")
    local cache = plugin:getCache()
    eq(Library.neighbour(cache, cache["lull-ch-01"], 1).slug, "lull-ch-01-5")
    eq(Library.neighbour(cache, cache["lull-ch-01-5"], 1).slug, "lull-ch-02-1")
    eq(Library.neighbour(cache, cache["lull-ch-02-1"], -1).slug, "lull-ch-01-5")
    eq(Library.neighbour(cache, cache["lull-ch-01"], -1), nil)
end)

Runner.test("download all: finds a double chapter published as ch-01-02", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true, true, true }
    chapters = {}
    addChapter("dj-ch-01-02", 1, "DJ and Jay Ch. 01-02")
    addChapter("dj-ch-03", 2, "DJ and Jay Ch. 03")
    addChapter("dj-ch-04", 3, "DJ and Jay Ch. 04")
    addChapter("dj-ch-05-06", 4, "DJ and Jay Ch. 05-06")
    local plugin = newPlugin()
    open(plugin, "dj-ch-03")
    local cache = plugin:getCache()
    ok(cache["dj-ch-01-02"])
    ok(cache["dj-ch-04"])
    ok(cache["dj-ch-05-06"])
    contains(lastPath(), "DJ and Jay Ch. 01-02")
end)

Runner.test("download all: every story whose address starts like the series is taken", function()
    resetAll()
    Trapper.auto_decline = {}
    Trapper.confirm_answers = { true, true, false }
    chapters = {}
    addChapter("dj-ch-03", 2, "DJ and Jay Ch. 03")
    addChapter("dj-ch-01-02", 1, "The Beginning of Everything") -- title says nothing about a chapter
    addChapter("dj-ch-04", 3, "DJ and Jay Ch. 04")
    addChapter("dj-ch-09-10", 5, "Finale")
    chapters["dj-ch-01-02"].author = "Author Zeta"
    search_results = {
        chapters["dj-ch-01-02"], chapters["dj-ch-09-10"], chapters["dj-ch-04"],
        { id = 80, slug = "dj-ch-02-other", title = "Other", author = "Someone Else" },
        { id = 81, slug = "unrelated", title = "Unrelated", author = "Author Zeta" },
    }
    local plugin = newPlugin()
    open(plugin, "dj-ch-03")
    local cache = plugin:getCache()
    ok(cache["dj-ch-01-02"])
    ok(cache["dj-ch-04"])
    ok(cache["dj-ch-09-10"])
    ok(cache["dj-ch-02-other"] == nil) -- other author
    ok(cache["unrelated"] == nil)      -- other address
end)

return true
