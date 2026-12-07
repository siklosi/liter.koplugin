local Runner = require("runner")
local http = require("socket.http")
local UIManager = require("ui/uimanager")
local Trapper = require("ui/trapper")
local ReaderUI = require("apps/reader/readerui")
local FileManager = require("apps/filemanager/filemanager")
local Document = require("liter_document")
local Liter = require("liter")
local DocSettings = require("docsettings")
local ReadHistory = require("readhistory")
local ReadCollection = require("readcollection")

G_reader_settings = {
    readSetting = function(_, key)
        if key == "home_dir" then
            return "tests/tmp/home"
        end
        return nil
    end,
}

FileManager.instance = {
    onSetupShowReader = function() end,
    reinit = function() end,
}

local Plugin = require("main")

local fixture = Runner.fixture
local eq = Runner.eq
local ok = Runner.ok
local contains = Runner.contains
local JSON = require("json")

local tmp_root = "tests/tmp"

local function cleanTmp()
    if package.config:sub(1, 1) == "\\" then
        os.execute('rmdir /s /q "' .. tmp_root:gsub("/", "\\") .. '" 2>nul')
    else
        os.execute('rm -rf "' .. tmp_root .. '"')
    end
end

local function resetAll(handler)
    cleanTmp()
    UIManager:reset()
    Trapper.current_widget = nil
    ReaderUI:reset()
    http._requests = {}
    http._responses = {}
    http._handler = handler
    DocSettings.purged = {}
    ReadHistory.deleted = {}
    ReadCollection.removed = {}
end

local function newPlugin()
    return Plugin:new{
        ui = {
            menu = {
                registerToMainMenu = function() end,
            },
        },
    }
end

local function latestMenu()
    local widget = UIManager.shown[#UIManager.shown]
    return widget, widget and widget[1]
end

-- Story lists are Menu widgets themselves, not a container wrapping a menu.
local function latestStoryMenu()
    return UIManager.shown[#UIManager.shown]
end

local function findItem(menu, text)
    for _, item in ipairs(menu.item_table) do
        if item.text == text then
            return item
        end
    end
end

local function storyHandler()
    return function(url)
        local params = Runner.decodeParams(url)
        if params.contentPage then
            return { body = fixture("story_page" .. tostring(params.contentPage) .. ".json") }
        end
        return { body = fixture("feed_toprated.json") }
    end
end

Runner.test("menu hierarchy exposes every feed", function()
    resetAll()
    local plugin = newPlugin()
    local menu_items = {}
    plugin:addToMainMenu(menu_items)
    local menu = menu_items.liter
    eq(menu.text, "Liter")
    eq(menu.sorting_hint, "tools")
    eq(#menu.sub_item_table, 17)

    eq(menu.sub_item_table[1].text, "New stories")
    eq(#menu.sub_item_table[2].sub_item_table, 4)
    eq(menu.sub_item_table[2].sub_item_table[2].text, "Last 30 days")
    eq(#menu.sub_item_table[3].sub_item_table, 4)
    eq(menu.sub_item_table[4].text, "Most comments")
    eq(#menu.sub_item_table[4].sub_item_table, 4)
    eq(menu.sub_item_table[5].text, "Categories")
    -- Audio, Illustrated and Non-English are hidden by default
    eq(#menu.sub_item_table[5].sub_item_table_func(), #Liter.categories - 3)
    for _, item in ipairs(menu.sub_item_table[5].sub_item_table_func()) do
        ok(item.text ~= "Audio" and item.text ~= "Illustrated" and item.text ~= "Non-English")
    end
    eq(menu.sub_item_table[6].text, "Popular tags")
    eq(menu.sub_item_table[7].text, "Search by tag")
    eq(menu.sub_item_table[8].text, "Search stories")
    eq(menu.sub_item_table[9].text, "Surprise me")
    eq(menu.sub_item_table[11].text, "Next chapter")
    eq(menu.sub_item_table[12].text, "Previous chapter")
    eq(menu.sub_item_table[13].text, "Cached stories")
    ok(type(menu.sub_item_table[13].sub_item_table_func) == "function")
    eq(menu.sub_item_table[14].text, "Find in cache")
    eq(menu.sub_item_table[15].text, "Open story by URL")
    eq(menu.sub_item_table[16].text, "Open cache folder")
    eq(menu.sub_item_table[17].text, "Settings")
    ok(type(menu.sub_item_table[17].sub_item_table_func) == "function")
end)

Runner.test("settings are grouped in one submenu", function()
    resetAll()
    local plugin = newPlugin()
    local items = plugin:settingsItems()

    local byText, groups = {}, 0
    for _, item in ipairs(items) do
        if item.text and item.enabled == false and not item.text_func then
            groups = groups + 1
        end
        if item.text then
            byText[item.text] = item
        end
    end
    eq(groups, 4) -- Browsing, List, Series, Cache

    ok(byText["Hide stories already saved"])
    ok(byText["Show the rating"])
    ok(byText["Show the word count"])
    ok(byText["Show the author"])
    ok(byText["Download the whole series without asking"])
    ok(byText["Start from the first chapter without asking"])
    ok(byText["Clear cache"])
    ok(byText["Forget series folder choices"])
    ok(byText["Ask before creating a series folder"])
    ok(byText["Never use series folders"])

    -- toggles flip and keep the menu open
    local hide_saved = byText["Hide stories already saved"]
    eq(hide_saved.checked_func(), false)
    eq(hide_saved.keep_menu_open, true)
    hide_saved.callback()
    eq(plugin:getHideSaved(), true)
    eq(hide_saved.checked_func(), true)

    -- numbers open a SpinWidget whose callback stores the value
    local minimum = byText["Minimum words"]
    ok(type(minimum.text_func) == "function")
    eq(minimum.text_func(), "Minimum words: 300")
    minimum.callback()
    local spin = UIManager.shown[#UIManager.shown]
    ok(spin and spin.is_spinwidget)
    eq(spin.value, 300)
    spin.value = 900
    spin.callback(spin)
    eq(plugin:getMinWords(), 900)
    eq(minimum.text_func(), "Minimum words: 900")

    local page = byText["Stories per fetch"]
    eq(page.text_func(), "Stories per fetch: 50")
    page.callback()
    local page_spin = UIManager.shown[#UIManager.shown]
    page_spin.value = 20
    page_spin.callback(page_spin)
    eq(plugin:getPageSize(), 20)
    eq(page.text_func(), "Stories per fetch: 20")

    local rating = byText["Minimum rating"]
    eq(rating.text_func(), "Minimum rating: off")
    rating.callback()
    local rating_spin = UIManager.shown[#UIManager.shown]
    rating_spin.value = 3.5
    rating_spin.callback(rating_spin)
    eq(plugin:getMinRating(), 3.5)
    eq(rating.text_func(), "Minimum rating: 3.5★")

    local hide_eink = byText["Hide Audio, Illustrated and Non-English"]
    ok(hide_eink.checked_func())
    hide_eink.callback()
    ok(not hide_eink.checked_func())
end)

Runner.test("openFeed shows the stories in a Menu with a title bar", function()
    resetAll(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local plugin = newPlugin()
    plugin:openFeed("toprated", { period = "month", page = 1 })

    local menu = latestStoryMenu()
    ok(menu)
    eq(menu.title, "Top rated · Last 30 days")
    eq(menu.subtitle, "250 stories")
    eq(menu.title_bar_left_icon, "chevron.left")
    eq(menu.items_max_lines, 2)

    local items = menu.item_table
    eq(#items, 3)
    eq(items[1].text, "Safe Story One — Author Alpha")
    eq(items[1].mandatory, "4.6★ · 1.2k")
    eq(items[2].text, "Safe Story Two — Author Beta")
    eq(items[2].mandatory, "5.0★ · 3.2k")
    eq(items[3].text, "Next page ▸")
    contains(http._requests[1], "/api/3/stories/toprated?params=")
    eq(Runner.decodeParams(http._requests[1]).period, "month")
end)

Runner.test("Next page refetches with page+1", function()
    resetAll(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local plugin = newPlugin()
    plugin:openFeed("toprated", { period = "week", page = 1 })
    local menu = latestStoryMenu()
    local next_item = menu.item_table[#menu.item_table]
    eq(next_item.text, "Next page ▸")
    next_item.callback()
    eq(#http._requests, 2)
    eq(Runner.decodeParams(http._requests[2]).page, 2)
    eq(Runner.decodeParams(http._requests[2]).period, "week")
    local second_menu = latestStoryMenu()
    ok(second_menu ~= menu)
end)

Runner.test("feed lists remember the page they came from", function()
    resetAll(function(url)
        local page = Runner.decodeParams(url).page or 1
        local body = fixture("feed_toprated.json"):gsub('"current_page": 1', '"current_page": ' .. tostring(page))
        return { body = body }
    end)
    local plugin = newPlugin()
    plugin:openFeed("toprated", { period = "week", page = 1 })

    local first_menu = latestStoryMenu()
    eq(findItem(first_menu, "◂ Previous page"), nil)
    findItem(first_menu, "Next page ▸").callback()

    local second_menu = latestStoryMenu()
    ok(findItem(second_menu, "◂ Previous page"))
    findItem(second_menu, "Next page ▸").callback()

    local third_menu = latestStoryMenu()
    ok(findItem(third_menu, "◂ Previous page"))
    findItem(third_menu, "◂ Previous page").callback()

    local fourth_menu = latestStoryMenu()
    eq(fourth_menu.title, "Top rated · Last 7 days · page 2")
    findItem(fourth_menu, "◂ Previous page").callback()

    local fifth_menu = latestStoryMenu()
    eq(fifth_menu.title, "Top rated · Last 7 days")
    eq(findItem(fifth_menu, "◂ Previous page"), nil)

    local pages = {}
    for index, url in ipairs(http._requests) do
        pages[index] = Runner.decodeParams(url).page
    end
    -- pages 2 and 1 are served from the cache, so only the forward steps fetch
    eq(table.concat(pages, ","), "1,2,3")
end)

Runner.test("Previous page does not get stuck when short pages are skipped", function()
    resetAll(function(url)
        local page = Runner.decodeParams(url).page or 1
        if page >= 3 then
            return { body = fixture("feed_short.json") }
        end
        return { body = fixture("feed_all_short.json") }
    end)
    local plugin = newPlugin()
    plugin:setMinWords(300)
    plugin:openFeed("new", { page = 1 })

    local first_menu = latestStoryMenu()
    eq(first_menu.title, "New stories · page 3")
    eq(findItem(first_menu, "◂ Previous page"), nil)
    findItem(first_menu, "Next page ▸").callback()

    local second_menu = latestStoryMenu()
    eq(second_menu.title, "New stories · page 4")
    local previous = findItem(second_menu, "◂ Previous page")
    ok(previous)
    local requests_before = #http._requests
    previous.callback()

    eq(#http._requests, requests_before) -- page 3 was already in memory
    local third_menu = latestStoryMenu()
    eq(third_menu.title, "New stories · page 3")
end)

Runner.test("openStory downloads pages, caches HTML and opens the reader", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })

    eq(#ReaderUI.opened, 1)
    local path = ReaderUI.opened[1]
    contains(path, "tests/tmp/home/books/stories/Three Page Story - 400001.html")
    ok(Document.exists(path))

    local file = assert(io.open(path, "rb"))
    local html = file:read("*a")
    file:close()
    contains(html, "<h1>Three Page Story</h1>")
    contains(html, "<p>First paragraph of the story.</p>")
    contains(html, "<p>* * *</p>")
    contains(html, "<p>Page two text.</p>")
    contains(html, "Page three closes it out.")

    local cache = plugin:getCache()
    ok(cache["three-page-story"])
    eq(cache["three-page-story"].path, path)
    eq(cache["three-page-story"].title, "Three Page Story")
    ok(cache["three-page-story"].opened_at)
end)

Runner.test("cached story reopens without any HTTP request", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })
    eq(#http._requests, 3)

    http._requests = {}
    ReaderUI:reset()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })
    eq(#http._requests, 0)
    eq(#ReaderUI.opened, 1)
    ok(Document.exists(ReaderUI.opened[1]))
end)

Runner.test("continue reading opens the last touched story", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })
    ReaderUI:reset()
    plugin:continueReading()
    eq(#ReaderUI.opened, 1)
    contains(ReaderUI.opened[1], "Three Page Story - 400001.html")
end)

Runner.test("cached list and clear cache work", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })
    local items = plugin:getCachedMenuItems()
    eq(#items, 3)
    eq(items[1].text, "Three Page Story — Author Zeta")
    eq(items[2].text, "Delete a cached story")
    eq(items[3].text, "Clear cache")

    local path = ReaderUI.opened[1]
    plugin:clearCache()
    eq(Document.exists(path), false)
    eq(next(plugin:getCache()), nil)
end)

Runner.test("clear cache deletes through FileManager so sidecars are cleaned", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })
    local path = ReaderUI.opened[1]
    local deleted = {}
    local original = FileManager.instance.deleteFile
    FileManager.instance.deleteFile = function(_, target, is_file)
        deleted[#deleted + 1] = { path = target, is_file = is_file }
        return os.remove(target)
    end
    plugin:clearCache()
    FileManager.instance.deleteFile = original
    eq(#deleted, 1)
    eq(deleted[1].path, path)
    eq(deleted[1].is_file, true)
    eq(Document.exists(path), false)
end)

Runner.test("deleting without a file browser purges sidecars and history", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })
    local path = ReaderUI.opened[1]

    local original = FileManager.instance.deleteFile
    FileManager.instance.deleteFile = nil
    local deleted = plugin:deleteStoryFile(path)
    FileManager.instance.deleteFile = original

    eq(deleted, true)
    eq(Document.exists(path), false)
    eq(DocSettings.purged[1], path)
    eq(ReadHistory.deleted[1], path)
    eq(ReadCollection.removed[1], path)
end)

Runner.test("deleting a missing file still purges its metadata", function()
    resetAll()
    local plugin = newPlugin()
    local path = "tests/tmp/already-gone.html"

    eq(plugin:deleteStoryFile(path), true)
    eq(DocSettings.purged[1], path)
    eq(ReadHistory.deleted[1], path)
    eq(ReadCollection.removed[1], path)
end)

Runner.test("clear cache keeps the story that is currently open", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })
    local path = ReaderUI.opened[1]
    plugin.ui.document = { file = path }

    plugin:clearCache()

    eq(Document.exists(path), true)
    ok(plugin:getCache()["three-page-story"])
    local widget = UIManager.shown[#UIManager.shown]
    ok(widget and widget.is_infomessage)
    eq(widget.text, "Some cached stories could not be deleted.")
end)

Runner.test("deleting the story that is currently open is refused", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })
    local path = ReaderUI.opened[1]
    plugin.ui.document = { file = path }

    local deleted = plugin:deleteStoryFile(path)
    eq(deleted, false)
    eq(Document.exists(path), true)
    eq(#DocSettings.purged, 0)

    local widget = UIManager.shown[#UIManager.shown]
    ok(widget and widget.is_infomessage)
    eq(widget.text, "Close the story before deleting it.")
end)

Runner.test("delete a cached story removes its file and index entry", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })
    local path = ReaderUI.opened[1]

    plugin:showDeleteCachedMenu()
    local _, menu = latestMenu()
    eq(menu.item_table[1].text, "Delete a cached story")
    eq(menu.item_table[2].text, "Three Page Story — Author Zeta")
    menu.item_table[2].callback()

    local confirm = UIManager.shown[#UIManager.shown]
    eq(confirm.text, "Delete “Three Page Story” from the cache?")
    confirm.ok_callback()

    eq(Document.exists(path), false)
    eq(next(plugin:getCache()), nil)
end)

Runner.test("feed errors surface as an info message", function()
    resetAll(function()
        return { body = "", status = 500, status_text = "HTTP 500 Internal Server Error" }
    end)
    local plugin = newPlugin()
    plugin:openFeed("new", { page = 1 })
    local widget = UIManager.shown[#UIManager.shown]
    ok(widget and widget.is_infomessage)
    contains(widget.text, "HTTP 500")
end)

Runner.test("search dialog runs the search feed", function()
    resetAll(function()
        return { body = fixture("feed_search_page1.json") }
    end)
    local plugin = newPlugin()
    plugin:addToMainMenu({})
    plugin:showSearchDialog("Search Liter", "Words", function(query)
        plugin:openFeed("search", { query = query, page = 1 })
    end)
    local dialog = UIManager.shown[#UIManager.shown]
    ok(dialog and dialog.getInputText)
    dialog.input = "love"
    dialog.buttons[1][2].callback()

    eq(Runner.decodeParams(http._requests[1]).query, "love")
    local menu = latestStoryMenu()
    eq(menu.title, "Search")
    eq(menu.item_table[1].text, "Search Hit One — Author Delta")
    eq(menu.item_table[1].mandatory, "4.1★ · 2.1k")
end)

Runner.test("search offers sort choices and forwards the chosen sort", function()
    resetAll(function()
        return { body = fixture("feed_search_page1.json") }
    end)
    local plugin = newPlugin()
    local menu_items = {}
    plugin:addToMainMenu(menu_items)
    menu_items.liter.sub_item_table[8].callback()
    local dialog = UIManager.shown[#UIManager.shown]
    dialog.input = "love"
    dialog.buttons[1][2].callback()

    local _, sort_menu = latestMenu()
    ok(sort_menu)
    eq(sort_menu.item_table[1].enabled, false)
    eq(sort_menu.item_table[2].text, "Relevance")
    eq(sort_menu.item_table[3].text, "Newest first")
    eq(sort_menu.item_table[5].text, "Most comments")

    local newest
    for _, item in ipairs(sort_menu.item_table) do
        if item.text == "Newest first" then
            newest = item
        end
    end
    ok(newest)
    newest.callback()

    local params = Runner.decodeParams(http._requests[1])
    eq(params.query, "love")
    eq(params.sort, "date desc")
    local results = latestStoryMenu()
    eq(results.title, "Search · Newest first")
end)

Runner.test("minimum words filters short stories", function()
    resetAll(function()
        return { body = fixture("feed_short.json") }
    end)
    local plugin = newPlugin()
    eq(plugin:getMinWords(), 300)
    plugin:openFeed("new", { page = 1 })
    local menu = latestStoryMenu()
    eq(#menu.item_table, 2)
    eq(menu.item_table[1].text, "Long Enough — Author Long")
    eq(menu.item_table[1].mandatory, "4.5★ · 500")

    resetAll(function()
        return { body = fixture("feed_short.json") }
    end)
    local plugin2 = newPlugin()
    plugin2:setMinWords(0)
    plugin2:openFeed("new", { page = 1 })
    local menu2 = latestStoryMenu()
    eq(menu2.item_table[1].text, "Too Short — Author Short")
    eq(menu2.item_table[1].mandatory, "4.0★ · 200")
    eq(menu2.item_table[2].text, "Long Enough — Author Long")
end)

Runner.test("an all-short page is skipped automatically", function()
    resetAll(function(url)
        if Runner.decodeParams(url).page == 1 then
            return { body = fixture("feed_all_short.json") }
        end
        return { body = fixture("feed_new.json") }
    end)
    local plugin = newPlugin()
    plugin:openFeed("new", { page = 1 })
    eq(#http._requests, 2)
    eq(Runner.decodeParams(http._requests[2]).page, 2)
    local menu = latestStoryMenu()
    eq(menu.title, "New stories · page 2")
    eq(menu.item_table[1].text, "Brand New Story — Author Gamma")
    eq(menu.item_table[1].mandatory, "800")
end)

Runner.test("URL dialog resolves a slug and downloads", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:showURLDialog()
    local dialog = UIManager.shown[#UIManager.shown]
    dialog.input = "https://www.literotica.com/s/three-page-story"
    dialog.buttons[1][2].callback()
    eq(#ReaderUI.opened, 1)
    contains(ReaderUI.opened[1], "Three Page Story - 400001.html")
end)

Runner.test("URL dialog rejects foreign hosts", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:showURLDialog()
    local dialog = UIManager.shown[#UIManager.shown]
    dialog.input = "https://example.com/s/story"
    dialog.buttons[1][2].callback()
    local widget = UIManager.shown[#UIManager.shown]
    ok(widget.is_infomessage)
    contains(widget.text, "Only URLs from literotica.com")
    eq(#ReaderUI.opened, 0)
end)

Runner.test("stories of Audio, Illustrated and Non-English categories are hidden from lists", function()
    local body = JSON.encode({
        submissions = {
            { id = 1, url = "a-story", title = "A Story", authorname = "A", words_count = 900, category = 15 },
            { id = 2, url = "an-audio", title = "An Audio", authorname = "B", words_count = 900, category = 39 },
            { id = 3, url = "a-picture", title = "A Picture", authorname = "C", words_count = 900, category = 45 },
            { id = 4, url = "ein-text", title = "Ein Text", authorname = "D", words_count = 900, category = 32 },
        },
        meta = {},
    })
    resetAll(function()
        return { body = body }
    end)
    local plugin = newPlugin()
    plugin:openFeed("new", { page = 1 })
    local menu = latestStoryMenu()
    eq(#menu.item_table, 2) -- the one regular story, "next page"
    contains(menu.item_table[1].text, "A Story")

    resetAll(function()
        return { body = body }
    end)
    local plugin2 = newPlugin()
    plugin2:setHideEInkCategories(false)
    plugin2:openFeed("new", { page = 1 })
    local menu2 = latestStoryMenu()
    eq(#menu2.item_table, 5) -- four stories, "next page"
end)

Runner.test("many all-short pages in a row are skipped (up to twenty)", function()
    local short = JSON.encode({
        submissions = {
            { id = 1, url = "tiny", title = "Tiny", authorname = "A", words_count = 100, category = 15 },
        },
        meta = {},
    })
    local normal = fixture("feed_new.json")
    resetAll(function(url)
        if Runner.decodeParams(url).page <= 8 then
            return { body = short }
        end
        return { body = normal }
    end)
    local plugin = newPlugin()
    plugin:openFeed("new", { page = 1 })
    local menu = latestStoryMenu()
    ok(#menu.item_table >= 2)
    ok(not menu.item_table[1].text:find("No stories", 1, true))
    eq(#http._requests, 9)
end)

Runner.test("tag search asks for tag names and lists the tagged stories", function()
    resetAll(function(url)
        if url:find("tagsportal/by-name", 1, true) then
            return { body = JSON.encode({ { id = 184, tag = "romance" } }) }
        end
        return { body = JSON.encode({
            meta = { submissions_count = 1 },
            submissions = {
                {
                    id = 7, url = "tagged-story", title = "Tagged Story", authorname = "Author Tag",
                    description = "A story with tags.", words_count = 4000, rate_all = 4.26,
                    rate_count = 12, category = 15,
                    tags = { { id = 184, tag = "romance" } },
                },
            },
        }) }
    end)
    local plugin = newPlugin()
    plugin:startTagSearch()
    local dialog = UIManager.shown[#UIManager.shown]
    ok(dialog and dialog.getInputText)
    dialog.input = "Romance"
    dialog.buttons[1][2].callback()

    -- the tag period is picked before the list is fetched
    local _, period_menu = latestMenu()
    ok(period_menu)
    eq(period_menu.item_table[1].text, "Tag: Romance")
    eq(period_menu.item_table[2].text, "Last 7 days")
    eq(period_menu.item_table[5].text, "All time")
    period_menu.item_table[5].callback()

    local menu = latestStoryMenu()
    ok(menu)
    eq(menu.title, "Tag: romance · All time")
    eq(menu.item_table[1].text, "Tagged Story — Author Tag")
    eq(menu.item_table[1].mandatory, "4.3★ · 4k")
    contains(http._requests[1], "tagsportal/by-name")
    contains(http._requests[2], "tagsportal/stories")
end)

Runner.test("an unknown tag is reported instead of listing the whole site", function()
    resetAll(function()
        return { body = "[]" }
    end)
    local plugin = newPlugin()
    plugin:openTagFeed({ "zzz" })
    local widget = UIManager.shown[#UIManager.shown]
    ok(widget and widget.is_infomessage)
    contains(widget.text, "No tag named “zzz”")
    eq(#http._requests, 1) -- only the name lookup, no story request
end)

Runner.test("stories already on the device are marked with a dot", function()
    resetAll(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local plugin = newPlugin()
    os.execute("mkdir -p tests/tmp/home/books/stories")
    local path = "tests/tmp/home/books/stories/Safe Story One - 100001.html"
    local file = assert(io.open(path, "wb"))
    file:write("<html></html>")
    file:close()
    plugin:setCache{
        ["safe-story-one"] = { slug = "safe-story-one", path = path, title = "Safe Story One" },
    }

    plugin:openFeed("toprated", { period = "month", page = 1 })
    local menu = latestStoryMenu()
    eq(menu.item_table[1].saved, true)
    eq(menu.item_table[1].mandatory, "● 4.6★ · 1.2k")
    eq(menu.item_table[2].saved, false)
    eq(menu.item_table[2].mandatory, "5.0★ · 3.2k")
end)

Runner.test("long-press shows the description and the tags", function()
    resetAll(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local plugin = newPlugin()
    plugin:openFeed("toprated", { period = "month", page = 1 })
    local menu = latestStoryMenu()
    menu:onMenuHold(menu.item_table[1])

    local viewer = UIManager.shown[#UIManager.shown]
    ok(viewer and viewer.is_textviewer)
    eq(viewer.title, "Safe Story One")
    contains(viewer.text, "A perfectly synthetic test story.")
    contains(viewer.text, "Tags: romance")
    contains(viewer.text, "4.6★")
    contains(viewer.text, "1 200 words")
    contains(viewer.text, "Romance") -- category name
    contains(viewer.text, "Not saved yet.")
end)

Runner.test("the back arrow returns to the previous page from the cache", function()
    resetAll(function(url)
        local page = Runner.decodeParams(url).page or 1
        local body = fixture("feed_toprated.json"):gsub('"current_page": 1', '"current_page": ' .. tostring(page))
        return { body = body }
    end)
    local plugin = newPlugin()
    plugin:openFeed("toprated", { period = "week", page = 1 })
    local first = latestStoryMenu()
    findItem(first, "Next page ▸").callback()
    local second = latestStoryMenu()
    eq(second.title, "Top rated · Last 7 days · page 2")
    local requests = #http._requests

    second:onLeftButtonTap()
    local third = latestStoryMenu()
    eq(third.title, "Top rated · Last 7 days")
    eq(#http._requests, requests) -- the page was already in memory
end)

Runner.test("the back arrow closes the list when there is no previous page", function()
    resetAll(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local plugin = newPlugin()
    plugin:openFeed("toprated", { period = "month", page = 1 })
    local menu = latestStoryMenu()
    ok(menu)
    menu:onLeftButtonTap()
    ok(latestStoryMenu() ~= menu)
    eq(plugin.story_menu, nil)
end)

Runner.test("popular tags lists the site's tags and opens one", function()
    resetAll(function(url)
        if url:find("tagsportal/top", 1, true) then
            return { body = JSON.encode({ tags = {
                { id = 47, tag = "anal", cnt = 63893 },
                { id = 184, tag = "romance", cnt = 34391 },
            } }) }
        end
        if url:find("tagsportal/by-name", 1, true) then
            return { body = JSON.encode({ { id = 184, tag = "romance" } }) }
        end
        return { body = JSON.encode({ meta = { submissions_count = 0 }, submissions = {} }) }
    end)
    local plugin = newPlugin()
    plugin:showPopularTags()

    local menu = latestStoryMenu()
    ok(menu)
    eq(menu.title, "Popular tags")
    eq(menu.item_table[1].text, "anal")
    eq(menu.item_table[1].mandatory, "63.9k")
    menu.item_table[2].callback()

    contains(http._requests[2], "tagsportal/by-name")
    contains(http._requests[3], "tagsportal/stories")
    eq(latestStoryMenu().title, "Tag: romance")
end)

Runner.test("surprise me opens a random story straight away", function()
    resetAll(function(url)
        if url:find("single_submission/random", 1, true) then
            return { body = JSON.encode({ {
                id = 5, name = "Random Story", url = "random-story", description = "Picked.",
            } }) }
        end
        local params = Runner.decodeParams(url)
        return { body = fixture("story_page" .. tostring(params and params.contentPage or 1) .. ".json") }
    end)
    local plugin = newPlugin()
    plugin:openRandomStory()

    eq(#ReaderUI.opened, 1) -- opened without a list in between
    contains(http._requests[1], "single_submission/random")
    contains(ReaderUI.opened[1], "Three Page Story") -- the story endpoint names it
end)

Runner.test("the details popup offers the author and the tag", function()
    resetAll(function(url)
        if url:find("series_and_works", 1, true) then
            return { body = JSON.encode({ current_page = 1, last_page = 1, total = 1, data = {
                { title = "Another Story", url = "another-story", authorname = "Author Alpha", description = "" },
            } }) }
        end
        return { body = fixture("feed_toprated.json") }
    end)
    local plugin = newPlugin()
    plugin:openFeed("toprated", { period = "month", page = 1 })
    local menu = latestStoryMenu()
    menu:onMenuHold(menu.item_table[1])

    local viewer = UIManager.shown[#UIManager.shown]
    ok(viewer and viewer.is_textviewer)
    local labels = {}
    for _, row in ipairs(viewer.buttons_table) do
        for _, button in ipairs(row) do
            labels[#labels + 1] = button.text
        end
    end
    local all = table.concat(labels, "|")
    contains(all, "More by this author")
    contains(all, "More like “romance”")

    viewer.buttons_table[1][1].callback()
    local author_menu = latestStoryMenu()
    eq(author_menu.title, "By Author Alpha")
    eq(author_menu.item_table[1].text, "Another Story — Author Alpha")
end)

Runner.test("a story file without an index entry still counts as saved", function()
    resetAll(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local plugin = newPlugin()
    os.execute("mkdir -p tests/tmp/home/books/stories")
    local file = assert(io.open("tests/tmp/home/books/stories/Safe Story One - 100001.html", "wb"))
    file:write("<html></html>")
    file:close()

    plugin:openFeed("toprated", { period = "month", page = 1 })
    local menu = latestStoryMenu()
    eq(menu.item_table[1].saved, true)
    eq(menu.item_table[1].mandatory, "● 4.6★ · 1.2k")
end)

Runner.test("the title bar says how many pages the word filter skipped", function()
    resetAll(function(url)
        local page = Runner.decodeParams(url).page or 1
        if page >= 2 then
            return { body = fixture("feed_short.json") }
        end
        return { body = fixture("feed_all_short.json") }
    end)
    local plugin = newPlugin()
    plugin:openFeed("new", { page = 1 })
    local menu = latestStoryMenu()
    eq(menu.title, "New stories · page 2")
    contains(menu.subtitle, "skipped pages: 1")
end)

Runner.test("settings from the old plugin name are picked up once", function()
    resetAll()
    os.execute("mkdir -p tests/tmp/settings")
    local file = assert(io.open("tests/tmp/settings/literotica.lua", "wb"))
    file:write('return { ["cache"] = { ["old-story"] = { slug = "old-story", path = "/gone.html", title = "Old" } }, ["min_words"] = 50 }')
    file:close()

    local plugin = newPlugin()
    eq(plugin:getMinWords(), 50)
    ok(plugin:getCache()["old-story"])
end)

Runner.test("hide saved and minimum rating filter the list", function()
    resetAll(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local plugin = newPlugin()
    os.execute("mkdir -p tests/tmp/home/books/stories")
    local path = "tests/tmp/home/books/stories/Safe Story One - 100001.html"
    local file = assert(io.open(path, "wb"))
    file:write("<html></html>")
    file:close()
    plugin:setCache{ ["safe-story-one"] = { slug = "safe-story-one", path = path } }
    plugin.settings:saveSetting("hide_saved", true)

    plugin:openFeed("toprated", { period = "month", page = 1 })
    local menu = latestStoryMenu()
    eq(menu.item_table[1].text, "Safe Story Two — Author Beta")

    -- 4.95 stays above 4.9, so it is kept
    plugin.settings:saveSetting("min_rating", 4.9)
    plugin:openFeed("toprated", { period = "month", page = 1 })
    eq(latestStoryMenu().item_table[1].text, "Safe Story Two — Author Beta")

    -- ... and hidden at a floor of 5
    plugin.settings:saveSetting("min_rating", 5)
    plugin:openFeed("toprated", { period = "month", page = 1 })
    contains(latestStoryMenu().item_table[1].text, "hidden by the settings")
end)

Runner.test("list display settings change the rows", function()
    resetAll(function()
        return { body = fixture("feed_toprated.json") }
    end)
    local plugin = newPlugin()
    plugin.settings:saveSetting("show_rating", false)
    plugin.settings:saveSetting("show_words", false)
    plugin.settings:saveSetting("show_author", false)

    plugin:openFeed("toprated", { period = "month", page = 1 })
    local menu = latestStoryMenu()
    eq(menu.item_table[1].text, "Safe Story One")
    eq(menu.item_table[1].mandatory, "")
end)

Runner.test("stories per fetch is sent with the request", function()
    resetAll(function()
        return { body = fixture("feed_new.json") }
    end)
    local plugin = newPlugin()
    plugin.settings:saveSetting("page_size", 20)
    plugin:openFeed("new", { page = 1 })
    eq(Runner.decodeParams(http._requests[1]).pageSize, 20)
end)

Runner.test("cache info and find in cache work on the saved stories", function()
    resetAll(storyHandler())
    local plugin = newPlugin()
    plugin:openStory({ slug = "three-page-story", title = "Three Page Story" })

    local info
    for _, item in ipairs(plugin:settingsItems()) do
        if item.text == "Cached stories" then
            info = item
        end
    end
    ok(info)
    contains(info.text_func(), "Cached stories: 1 (")
    eq(info.enabled, false)

    plugin:showCacheSearch()
    local dialog = UIManager.shown[#UIManager.shown]
    ok(dialog and dialog.getInputText)
    dialog.input = "three"
    dialog.buttons[1][2].callback()

    local menu = latestStoryMenu()
    eq(menu.title, "Found in cache")
    eq(menu.item_table[1].text, "Three Page Story — Author Zeta")
end)

Runner.test("Back closes the plugin's windows instead of exiting KOReader", function()
    resetAll(function(url)
        local page = Runner.decodeParams(url).page or 1
        local body = fixture("feed_toprated.json"):gsub('"current_page": 1', '"current_page": ' .. tostring(page))
        return { body = body }
    end)
    local plugin = newPlugin()

    -- a list with no history closes on Back
    plugin:openFeed("toprated", { period = "week", page = 1 })
    local first = latestStoryMenu()
    ok(type(first.onBack) == "function")
    eq(first:onBack(), true)
    ok(latestStoryMenu() ~= first)
    eq(plugin.story_menu, nil)

    -- with history, Back goes to the previous page instead
    plugin:openFeed("toprated", { period = "week", page = 1 })
    findItem(latestStoryMenu(), "Next page ▸").callback()
    local second = latestStoryMenu()
    eq(second.title, "Top rated · Last 7 days · page 2")
    eq(second:onBack(), true)
    local third = latestStoryMenu()
    ok(third ~= second)
    eq(third.title, "Top rated · Last 7 days")

    -- the details pop-up and the input dialog consume Back too
    local list = latestStoryMenu()
    list:onMenuHold(list.item_table[1])
    local viewer = UIManager.shown[#UIManager.shown]
    ok(viewer and viewer.is_textviewer)
    eq(viewer:onBack(), true)
    ok(UIManager.shown[#UIManager.shown] ~= viewer)

    local dialog = plugin:showInputDialog{ title = "Test" }
    ok(dialog)
    eq(dialog:onBack(), true)
    ok(UIManager.shown[#UIManager.shown] ~= dialog)
end)

Runner.test("messages and the end-of-book prompt close with the document", function()
    resetAll()
    local plugin = newPlugin()

    plugin:showMessage("Something happened")
    local message = UIManager.shown[#UIManager.shown]
    ok(message and message.is_infomessage)
    plugin:onCloseDocument()
    ok(UIManager.shown[#UIManager.shown] ~= message)

    -- a chapter that belongs to a series, with the story open
    os.execute("mkdir -p tests/tmp/home/books/stories")
    local path = "tests/tmp/home/books/stories/Foo Ch. 01 - 1.html"
    local file = assert(io.open(path, "wb"))
    file:write("<html></html>")
    file:close()
    plugin:setCache{
        ["foo-ch-01"] = {
            slug = "foo-ch-01", title = "Foo Ch. 01", author = "A", path = path,
            series_key = "a|foo", series_base = "Foo", chapter = 1,
        },
    }
    plugin.ui.document = { file = path }
    plugin:onEndOfBook()

    local prompt = UIManager.shown[#UIManager.shown]
    ok(prompt)
    contains(prompt.text, "You reached the end of chapter 1")

    plugin:onCloseDocument()
    ok(UIManager.shown[#UIManager.shown] ~= prompt)
end)

return true
