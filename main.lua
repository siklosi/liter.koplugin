-- Literotica browser for KOReader.
--
-- Feeds come from the public JSON API, each story is cached as a single HTML
-- file, and ReaderUI opens that file directly (KOReader keeps the reading
-- position, so reopening is instant and appears in History).

local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Document = require("liter_document")
local FileManager = require("apps/filemanager/filemanager")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Library = require("liter_library")
local Liter = require("liter")
local LuaSettings = require("luasettings")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local Scraper = require("scraper")
local Series = require("liter_series")
local SpinWidget = require("ui/widget/spinwidget")
local TextViewer = require("ui/widget/textviewer")
local TouchMenu = require("ui/widget/touchmenu")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local Screen = Device.screen

local LiterPlugin = WidgetContainer:extend{
    name = "liter",
}

local FEED_NAMES = {
    new = _("New stories"),
    toprated = _("Top rated"),
    mostread = _("Most read"),
    topcommented = _("Most comments"),
    search = _("Search"),
    tag = _("Tag"),
    author = _("Author"),
}

local DEFAULT_MIN_WORDS = 300
local DEFAULT_PAGE_SIZE = 50
local DEFAULT_MIN_RATING = 0
local MIN_PAGE_SIZE, MAX_PAGE_SIZE = 10, 100
local MAX_EMPTY_PAGES = 20 -- feed pages skipped in a row while every story is filtered out
local DISCOVER_PAGES = 6 -- feed pages searched when collecting a whole series
local SEARCH_PAGES = 2 -- feed pages searched when guessing a chapter's slug fails
local STORY_ITEM_LINES = 2 -- a story row wraps its title over at most two lines
local FEED_CACHE_SIZE = 12 -- feed pages kept in memory for the back button

local SERIES_MODES = { ask = true, always = true, never = true }

local function filterStories(items, min_words, hidden_categories)
    if (not min_words or min_words <= 0) and not hidden_categories then
        return items
    end
    local kept = {}
    for story_index, story in ipairs(items) do
        local words = tonumber(story.words)
        local category = tonumber(story.category)
        local long_enough = not min_words or min_words <= 0 or not words or words >= min_words
        local hidden = hidden_categories and category and hidden_categories[category]
        if long_enough and not hidden then
            kept[#kept + 1] = story
        end
    end
    return kept
end

-- ids of the categories flagged as unsuited to e-ink, as a set
local function eInkHiddenCategories()
    local hidden = {}
    for category_index, category in ipairs(Liter.categories) do
        if category.eink_unfriendly then
            hidden[category.id] = true
        end
    end
    return hidden
end

local function copyOptions(opts)
    local copy = {}
    for key, value in pairs(opts or {}) do
        copy[key] = value
    end
    return copy
end

local function copyList(list)
    local copy = {}
    for index, value in ipairs(list or {}) do
        copy[index] = value
    end
    return copy
end

-- Windows this plugin has shown that are not one of its menus: messages,
-- dialogs and pop-ups.  They are closed when the document closes, so none of
-- them can outlive the reader and sit on top of KOReader's own dialogs (the
-- "Exit KOReader?" prompt in particular).
function LiterPlugin:trackWindow(widget)
    self.windows = self.windows or {}
    self.windows[#self.windows + 1] = widget
    return widget
end

function LiterPlugin:closeTrackedWindows()
    if not self.windows then
        return
    end
    for _, widget in ipairs(self.windows) do
        UIManager:close(widget)
    end
    self.windows = {}
end

function LiterPlugin:showMessage(text)
    UIManager:show(self:trackWindow(InfoMessage:new{ text = text }))
end

-- ReaderUI events (this plugin is loaded by the reader as well): drop our
-- windows with the document.
function LiterPlugin:onCloseDocument()
    self:closeTrackedWindows()
end


-- Clean the metadata that KOReader keeps outside the story file.  Used when
-- FileManager is not available (for example when the plugin is opened from
-- inside the reader).
local function purgeStorySidecars(path)
    local ok_doc, DocSettings = pcall(require, "docsettings")
    if ok_doc and DocSettings then
        pcall(function()
            DocSettings:open(path):purge()
        end)
    end
    local ok_history, ReadHistory = pcall(require, "readhistory")
    if ok_history and ReadHistory then
        pcall(function()
            ReadHistory:fileDeleted(path)
        end)
    end
    local ok_collection, ReadCollection = pcall(require, "readcollection")
    if ok_collection and ReadCollection then
        pcall(function()
            ReadCollection:removeItem(path)
        end)
    end
end

local function categoryName(id)
    for category_index, category in ipairs(Liter.categories) do
        if category.id == id then
            return category.name
        end
    end
end

local function periodName(id)
    for period_index, period in ipairs(Liter.periods) do
        if period.id == id then
            return period.text
        end
    end
end

local function shortNumber(value)
    value = tonumber(value)
    if not value then
        return nil
    end
    local function trim(text)
        return (text:gsub("%.0$", ""))
    end
    if value >= 1000000 then
        return trim(string.format("%.1f", value / 1000000)) .. "M"
    elseif value >= 1000 then
        return trim(string.format("%.1f", value / 1000)) .. "k"
    end
    return tostring(math.floor(value))
end

-- 11683 -> "11 683": easier to read in the details pop-up than a bare number.
local function groupDigits(value)
    local text = tostring(math.floor(tonumber(value) or 0))
    local grouped = text:reverse():gsub("(%d%d%d)", "%1 "):reverse()
    return (grouped:gsub("^%s+", ""))
end

local function humanSize(bytes)
    bytes = tonumber(bytes) or 0
    if bytes >= 1024 * 1024 then
        return string.format("%.1f MB", bytes / (1024 * 1024))
    elseif bytes >= 1024 then
        return string.format("%d kB", math.floor(bytes / 1024))
    end
    return string.format("%d B", math.floor(bytes))
end

-- "slow burn, romance" -> { "slow burn", "romance" }.  Commas, semicolons and
-- newlines all separate tag names; duplicates are dropped, order is kept.
local function parseTagNames(value)
    local names, seen = {}, {}
    for name in tostring(value or ""):gmatch("[^,;\n]+") do
        name = name:match("^%s*(.-)%s*$")
        if name ~= "" and not seen[name:lower()] then
            seen[name:lower()] = true
            names[#names + 1] = name
        end
    end
    return names
end

function LiterPlugin:init()
    self.settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/liter.lua")
    self:migrateLegacySettings()
    self.ui.menu:registerToMainMenu(self)
    self.menu_container = nil
    self.story_menu = nil
    self.feed_cache = {}
    self.offered_next = {}
    self:onDispatcherRegisterActions()
end

-- The plugin used to be called "literotica": its cache index and settings live
-- in settings/literotica.lua.  They are copied over once, so stories saved by
-- that version stay in "Cached stories" instead of looking unsaved.
function LiterPlugin:migrateLegacySettings()
    if self.settings:readSetting("cache") ~= nil then
        return
    end
    local legacy = DataStorage:getSettingsDir() .. "/literotica.lua"
    if lfs.attributes(legacy, "mode") ~= "file" then
        return
    end
    local old = LuaSettings:open(legacy)
    local copied = false
    local cache = old:readSetting("cache")
    if type(cache) == "table" and next(cache) ~= nil then
        self.settings:saveSetting("cache", cache)
        copied = true
    end
    for _, key in ipairs({ "min_words", "hide_eink_categories", "series_mode",
            "series_folders", "offer_next_chapter" }) do
        local value = old:readSetting(key)
        if value ~= nil then
            self.settings:saveSetting(key, value)
            copied = true
        end
    end
    if copied then
        self.settings:flush()
    end
end

-- Gesture / profile actions (Settings > Taps and gestures).
function LiterPlugin:onDispatcherRegisterActions()
    Dispatcher:registerAction("liter_next_chapter", {
        category = "none",
        event = "LiterNextChapter",
        title = _("Liter: next chapter"),
        general = true,
    })
    Dispatcher:registerAction("liter_previous_chapter", {
        category = "none",
        event = "LiterPreviousChapter",
        title = _("Liter: previous chapter"),
        general = true,
    })
end

function LiterPlugin:onLiterNextChapter()
    self:openAdjacentChapter(1)
    return true
end

function LiterPlugin:onLiterPreviousChapter()
    self:openAdjacentChapter(-1)
    return true
end

function LiterPlugin:getDownloadDirectory()
    local root = G_reader_settings:readSetting("home_dir") or Device.home_dir or lfs.currentdir()
    return root .. "/books/stories"
end

function LiterPlugin:getCache()
    return Library.normalize(self.settings:readSetting("cache"))
end

function LiterPlugin:setCache(index)
    self.settings:saveSetting("cache", index)
    self.settings:flush()
end

function LiterPlugin:getMinWords()
    local value = tonumber(self.settings:readSetting("min_words"))
    if value == nil then
        return DEFAULT_MIN_WORDS
    end
    if value < 0 then
        return 0
    end
    return math.floor(value)
end

-- Hide Audio, Illustrated and Non-English (menu entries and story lists).
function LiterPlugin:getHideEInkCategories()
    return self.settings:readSetting("hide_eink_categories") ~= false
end

function LiterPlugin:setHideEInkCategories(enabled)
    self.settings:saveSetting("hide_eink_categories", enabled and true or false)
    self.settings:flush()
end

function LiterPlugin:getCategoryItemsMenu()
    local hide = self:getHideEInkCategories()
    local items = {}
    for category_index, category in ipairs(self.category_items_all) do
        if not (hide and Liter.categories[category_index].eink_unfriendly) then
            items[#items + 1] = category
        end
    end
    return items
end

function LiterPlugin:setMinWords(value)
    self.settings:saveSetting("min_words", value)
    self.settings:flush()
end

-- Generic access for the options below, so each one is a line instead of a
-- getter/setter pair.  Missing keys fall back to the given default.
function LiterPlugin:getBoolSetting(key, default)
    local value = self.settings:readSetting(key)
    if value == nil then
        return default and true or false
    end
    return value and true or false
end

function LiterPlugin:toggleBoolSetting(key, default)
    local value = not self:getBoolSetting(key, default)
    self.settings:saveSetting(key, value)
    self.settings:flush()
    return value
end

function LiterPlugin:getNumberSetting(key, default)
    local value = tonumber(self.settings:readSetting(key))
    if value == nil then
        return default
    end
    return value
end

function LiterPlugin:setNumberSetting(key, value)
    self.settings:saveSetting(key, tonumber(value) or 0)
    self.settings:flush()
end

function LiterPlugin:getHideSaved()
    return self:getBoolSetting("hide_saved", false)
end

function LiterPlugin:getMinRating()
    local rating = self:getNumberSetting("min_rating", DEFAULT_MIN_RATING)
    if rating < 0 then
        return 0
    end
    if rating > 5 then
        return 5
    end
    return rating
end

function LiterPlugin:getShowRating()
    return self:getBoolSetting("show_rating", true)
end

function LiterPlugin:getShowWords()
    return self:getBoolSetting("show_words", true)
end

function LiterPlugin:getShowAuthor()
    return self:getBoolSetting("show_author", true)
end

function LiterPlugin:getPageSize()
    local size = math.floor(self:getNumberSetting("page_size", DEFAULT_PAGE_SIZE))
    if size < MIN_PAGE_SIZE then
        return MIN_PAGE_SIZE
    end
    if size > MAX_PAGE_SIZE then
        return MAX_PAGE_SIZE
    end
    return size
end

function LiterPlugin:isAutoSeriesDownload()
    return self:getBoolSetting("auto_series_download", false)
end

function LiterPlugin:isStartFromFirst()
    return self:getBoolSetting("start_from_first", false)
end

-- How many cached stories there are and how much space their files take.
function LiterPlugin:cacheStats()
    local index = self:getCache()
    local count, bytes = 0, 0
    for _, entry in pairs(index) do
        if type(entry) == "table" and entry.path then
            local size = lfs.attributes(entry.path, "size")
            if size then
                count = count + 1
                bytes = bytes + size
            end
        end
    end
    return count, bytes
end

function LiterPlugin:getSeriesMode()
    local mode = self.settings:readSetting("series_mode")
    if SERIES_MODES[mode] then
        return mode
    end
    return "ask"
end

function LiterPlugin:setSeriesMode(mode)
    if SERIES_MODES[mode] then
        self.settings:saveSetting("series_mode", mode)
        self.settings:flush()
    end
end

-- series key -> folder name (accepted) or false (declined).
function LiterPlugin:getSeriesFolders()
    local folders = self.settings:readSetting("series_folders")
    if type(folders) ~= "table" then
        return {}
    end
    return folders
end

function LiterPlugin:setSeriesFolders(folders)
    self.settings:saveSetting("series_folders", folders)
    self.settings:flush()
end

function LiterPlugin:isOfferNextEnabled()
    return self.settings:readSetting("offer_next_chapter") ~= false
end

function LiterPlugin:setOfferNextEnabled(enabled)
    self.settings:saveSetting("offer_next_chapter", enabled and true or false)
    self.settings:flush()
end

function LiterPlugin:addToMainMenu(menu_items)
    local function periodItems(kind, category)
        local items = {}
        for period_index, period in ipairs(Liter.periods) do
            items[#items + 1] = {
                text = _(period.text),
                callback = function()
                    self:openFeed(kind, { period = period.id, category = category, page = 1 })
                end,
            }
        end
        return items
    end

    local categoryItems = {}
    for category_index, category in ipairs(Liter.categories) do
        categoryItems[#categoryItems + 1] = {
            text = _(category.name),
            sub_item_table = {
                {
                    text = _("New stories"),
                    callback = function()
                        self:openFeed("new", { category = category.id, page = 1 })
                    end,
                },
                {
                    text = _("Top rated"),
                    sub_item_table = periodItems("toprated", category.id),
                },
                {
                    text = _("Most read"),
                    sub_item_table = periodItems("mostread", category.id),
                },
                {
                    text = _("Most comments"),
                    sub_item_table = periodItems("topcommented", category.id),
                },
            },
        }
    end

    self.category_items_all = categoryItems
    menu_items.liter = {
        text = _("Liter"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("New stories"),
                callback = function()
                    self:openFeed("new", { page = 1 })
                end,
            },
            {
                text = _("Top rated"),
                sub_item_table = periodItems("toprated"),
            },
            {
                text = _("Most read"),
                sub_item_table = periodItems("mostread"),
            },
            {
                text = _("Most comments"),
                sub_item_table = periodItems("topcommented"),
            },
            {
                text = _("Categories"),
                sub_item_table_func = function()
                    return self:getCategoryItemsMenu()
                end,
            },
            {
                text = _("Popular tags"),
                callback = function()
                    self:showPopularTags()
                end,
            },
            {
                text = _("Search by tag"),
                callback = function()
                    self:startTagSearch()
                end,
            },
            {
                text = _("Search stories"),
                callback = function()
                    self:showSearchDialog(_("Search Liter"), _("Words"), function(query)
                        self:showSearchSortMenu(query)
                    end)
                end,
            },
            {
                text = _("Surprise me"),
                callback = function()
                    self:openRandomStory()
                end,
            },
            {
                text = _("Continue reading"),
                callback = function()
                    self:continueReading()
                end,
            },
            {
                text = _("Next chapter"),
                callback = function()
                    self:openAdjacentChapter(1)
                end,
            },
            {
                text = _("Previous chapter"),
                callback = function()
                    self:openAdjacentChapter(-1)
                end,
            },
            {
                text = _("Cached stories"),
                sub_item_table_func = function()
                    return self:getCachedMenuItems()
                end,
            },
            {
                text = _("Find in cache"),
                callback = function()
                    self:showCacheSearch()
                end,
            },
            {
                text = _("Open story by URL"),
                callback = function()
                    self:showURLDialog()
                end,
            },
            {
                text = _("Open cache folder"),
                callback = function()
                    self:openCacheFolder()
                end,
            },
            {
                text = _("Settings"),
                sub_item_table_func = function()
                    return self:settingsItems()
                end,
            },
        },
    }
end

-- Every option in one place, grouped so the list stays readable.  These are
-- ordinary menu items: toggles keep the menu open, numbers open a SpinWidget.
function LiterPlugin:settingsItems()
    local function separator(item)
        item.separator = true
        return item
    end

    local function toggle(text, key, default)
        return {
            text = text,
            checked_func = function()
                return self:getBoolSetting(key, default)
            end,
            callback = function()
                self:toggleBoolSetting(key, default)
            end,
            keep_menu_open = true,
        }
    end

    local function number(options)
        return {
            text = options.title,
            text_func = function()
                return options.label(self:getNumberSetting(options.key, options.default))
            end,
            callback = function(touchmenu_instance)
                local spin = SpinWidget:new{
                    title_text = options.title,
                    info_text = options.info,
                    value = self:getNumberSetting(options.key, options.default),
                    default_value = options.default,
                    value_min = options.min,
                    value_max = options.max,
                    value_step = options.step,
                    value_hold_step = options.hold_step or options.step * 10,
                    precision = options.precision or "%d",
                    ok_always_enabled = true,
                    callback = function(spin_widget)
                        if not spin_widget then
                            return
                        end
                        self:setNumberSetting(options.key, spin_widget.value)
                        if touchmenu_instance then
                            touchmenu_instance:updateItems()
                        end
                    end,
                }
                UIManager:show(spin)
            end,
            keep_menu_open = true,
        }
    end

    local function modeItem(mode, text)
        return {
            text = text,
            radio = true,
            checked_func = function()
                return self:getSeriesMode() == mode
            end,
            callback = function()
                self:setSeriesMode(mode)
            end,
            keep_menu_open = true,
        }
    end

    return {
        { text = _("Browsing"), enabled = false },
        number{
            key = "min_words", default = DEFAULT_MIN_WORDS,
            title = _("Minimum words"),
            info = _("0 shows every story."),
            min = 0, max = 5000, step = 50, hold_step = 500,
            label = function(words)
                if words <= 0 then
                    return _("Minimum words: off")
                end
                return T(_("Minimum words: %1"), math.floor(words))
            end,
        },
        {
            text = _("Hide Audio, Illustrated and Non-English"),
            checked_func = function()
                return self:getHideEInkCategories()
            end,
            callback = function()
                self:setHideEInkCategories(not self:getHideEInkCategories())
            end,
            keep_menu_open = true,
        },
        toggle(_("Hide stories already saved"), "hide_saved", false),
        separator(number{
            key = "min_rating", default = DEFAULT_MIN_RATING,
            title = _("Minimum rating"),
            info = _("0 shows every story."),
            min = 0, max = 5, step = 0.5, hold_step = 1, precision = "%.1f",
            label = function(rating)
                if rating <= 0 then
                    return _("Minimum rating: off")
                end
                return T(_("Minimum rating: %1★"), string.format("%.1f", rating))
            end,
        }),

        { text = _("List"), enabled = false },
        toggle(_("Show the author"), "show_author", true),
        toggle(_("Show the rating"), "show_rating", true),
        toggle(_("Show the word count"), "show_words", true),
        separator(number{
            key = "page_size", default = DEFAULT_PAGE_SIZE,
            title = _("Stories per fetch"),
            info = _("Per request; the list pages through them."),
            min = MIN_PAGE_SIZE, max = MAX_PAGE_SIZE, step = 10, hold_step = 50,
            label = function(size)
                return T(_("Stories per fetch: %1"), math.floor(size))
            end,
        }),

        { text = _("Series"), enabled = false },
        modeItem("ask", _("Ask before creating a series folder")),
        modeItem("always", _("Always save series in a folder")),
        separator(modeItem("never", _("Never use series folders"))),
        toggle(_("Offer next chapter at the end of a story"), "offer_next_chapter", true),
        toggle(_("Download the whole series without asking"), "auto_series_download", false),
        separator(toggle(_("Start from the first chapter without asking"), "start_from_first", false)),

        { text = _("Cache"), enabled = false },
        {
            text = _("Cached stories"),
            text_func = function()
                local count, bytes = self:cacheStats()
                return T(_("Cached stories: %1 (%2)"), count, humanSize(bytes))
            end,
            enabled = false,
        },
        {
            text = _("Clear cache"),
            callback = function()
                self:confirmClearCache()
            end,
        },
        {
            text = _("Forget series folder choices"),
            callback = function()
                UIManager:show(ConfirmBox:new{
                    text = _("Forget which series get their own folder? Saved stories stay where they are."),
                    ok_text = _("Forget"),
                    ok_callback = function()
                        self:setSeriesFolders({})
                        self:showMessage(_("Series folder choices forgotten."))
                    end,
                })
            end,
        },
    }
end

function LiterPlugin:showInputDialog(options)
    local dialog
    dialog = InputDialog:new{
        title = options.title,
        input = options.input or "",
        input_type = options.input_type or "text",
        description = options.description,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                        if options.cancel_callback then
                            options.cancel_callback()
                        end
                    end,
                },
                {
                    text = options.accept_text or _("Search"),
                    is_enter_default = true,
                    callback = function()
                        local value = dialog:getInputText()
                        UIManager:close(dialog)
                        if options.callback then
                            options.callback(value)
                        end
                    end,
                },
            },
        },
    }
    -- Back closes the dialog like Cancel does, instead of reaching the file
    -- manager and offering to exit behind it.
    dialog.onBack = function()
        UIManager:close(dialog)
        if options.cancel_callback then
            options.cancel_callback()
        end
        return true
    end
    UIManager:show(self:trackWindow(dialog))
    dialog:onShowKeyboard()
    return dialog
end

function LiterPlugin:showSearchDialog(title, hint, callback)
    self:showInputDialog{
        title = title,
        description = hint,
        callback = function(value)
            if type(value) ~= "string" or value:match("^%s*$") then
                self:showMessage(_("Enter something to search for."))
                return
            end
            callback(value)
        end,
    }
end

function LiterPlugin:showSearchSortMenu(query, label)
    local header
    if label then
        header = T(_("Sort results for %1"), label)
    else
        header = T(_("Sort results for “%1”"), query)
    end
    local items = {
        {
            text = header,
            enabled = false,
        },
    }
    for sort_index, sort in ipairs(Liter.searchSorts) do
        items[#items + 1] = {
            text = _(sort.text),
            callback = function()
                self:openFeed("search", {
                    query = query,
                    label = label,
                    sort = sort.id,
                    sort_label = sort.text,
                    page = 1,
                })
            end,
        }
    end
    self:showMenu(items)
end

-- Tag search runs against the site's tag portal (tagsportal/*), not against the
-- story search: names are resolved to tag ids first, then stories are listed
-- for those ids.  Several tags narrow the result down to stories tagged with
-- all of them.
function LiterPlugin:startTagSearch()
    self:showInputDialog{
        title = _("Search by tag"),
        description = _("Tag names, separated by commas (for example: slow burn, romance)."),
        accept_text = _("Search"),
        callback = function(value)
            local names = parseTagNames(value)
            if #names == 0 then
                self:showMessage(_("Enter a tag to search for."))
                return
            end
            self:showTagPeriodMenu(names)
        end,
    }
end

function LiterPlugin:showTagPeriodMenu(names)
    local items = {
        {
            text = T(_("Tag: %1"), table.concat(names, ", ")),
            enabled = false,
        },
    }
    for period_index, period in ipairs(Liter.periods) do
        items[#items + 1] = {
            text = _(period.text),
            callback = function()
                self:openTagFeed(names, period.id)
            end,
        }
    end
    self:showMenu(items)
end

function LiterPlugin:openTagFeed(names, period)
    self:openFeed("tag", { tag_names = names, period = period, page = 1 })
end

-- Browse the site's most used tags instead of typing one.
function LiterPlugin:showPopularTags()
    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function()
            local result, err = self:runTrapped(_("Loading tags…"), function()
                local tags, tag_error = Liter.fetchTopTags()
                return { tags = tags, error = tag_error }
            end)
            if not result then
                Trapper:info(err)
                return
            end
            if not result.tags then
                Trapper:info(result.error or _("Could not load the tags."))
                return
            end
            Trapper:clear()
            local items = {}
            for tag_index, tag in ipairs(result.tags) do
                items[#items + 1] = {
                    text = tag.tag,
                    mandatory = tag.count and shortNumber(tag.count) or nil,
                    mandatory_dim = true,
                    callback = function()
                        self:openTagFeed({ tag.tag })
                    end,
                }
            end
            if #items == 0 then
                self:showMessage(_("The site returned no tags."))
                return
            end
            self:createListMenu{
                title = _("Popular tags"),
                subtitle = _("Most used tags on the site"),
                items = items,
            }
        end)
    end)
end

-- A random story, opened straight away (no list in between).
function LiterPlugin:openRandomStory()
    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function()
            local result, err = self:runTrapped(_("Picking a story…"), function()
                local story, pick_error = Liter.fetchRandom()
                return { story = story, error = pick_error }
            end)
            if not result then
                Trapper:info(err)
                return
            end
            if not result.story then
                Trapper:info(result.error or _("Could not pick a story."))
                return
            end
            Trapper:clear()
            self:downloadAndOpen(result.story)
        end)
    end)
end

function LiterPlugin:showURLDialog()
    self:showInputDialog{
        title = _("Open a Literotica story"),
        input = "https://www.literotica.com/s/",
        accept_text = _("Open"),
        callback = function(value)
            local slug, message = Scraper.parseStoryURL(value)
            if not slug then
                self:showMessage(message)
                return
            end
            self:openStory({ slug = slug, title = slug })
        end,
    }
end

function LiterPlugin:feedTitle(feed, opts)
    local title = opts.label or FEED_NAMES[feed.kind] or _("Liter")
    if feed.kind == "author" and opts.author then
        title = T(_("By %1"), opts.author)
    end
    if feed.kind == "tag" and type(feed.tags) == "table" and #feed.tags > 0 then
        local names = {}
        for tag_index, tag in ipairs(feed.tags) do
            names[#names + 1] = tag.tag
        end
        title = T(_("Tag: %1"), table.concat(names, ", "))
    end
    if opts.category then
        local name = categoryName(opts.category)
        if name then
            title = T(_("%1: %2"), title, name)
        end
    end
    if opts.period then
        local period = periodName(opts.period)
        if period then
            title = T(_("%1 · %2"), title, period)
        end
    end
    if opts.sort_label then
        title = T(_("%1 · %2"), title, _(opts.sort_label))
    end
    if feed.page and feed.page > 1 then
        title = T(_("%1 · page %2"), title, feed.page)
    end
    return title
end

-- Second line of the title bar: how many stories there are, which of the tags
-- that were asked for the site did not know, and how many pages the minimum
-- word count made the plugin skip.
function LiterPlugin:feedSubtitle(feed, opts)
    local parts = {}
    if type(feed.missing_tags) == "table" and #feed.missing_tags > 0 then
        parts[#parts + 1] = T(_("no tag “%1”"), table.concat(feed.missing_tags, "”, “"))
    end
    -- An author page counts works, not stories, so the number of rows is what
    -- the reader sees listed.
    if feed.kind == "author" then
        parts[#parts + 1] = T(_("%1 stories"), #feed.items)
    elseif feed.total then
        parts[#parts + 1] = T(_("%1 stories"), shortNumber(feed.total) or tostring(feed.total))
    end
    if tonumber(feed.skipped) and feed.skipped > 0 then
        parts[#parts + 1] = T(_("skipped pages: %1"), feed.skipped)
    end
    return table.concat(parts, " · ")
end

-- Left side of a story row: the title, with the author after it.  The list
-- widget wraps this over at most two lines instead of cutting the title short.
function LiterPlugin:storyLabel(story)
    if self:getShowAuthor() and story.author and story.author ~= "" then
        return T(_("%1 — %2"), story.title, story.author)
    end
    return tostring(story.title or "")
end

-- Right side of a story row: the rating and the word count, plus a dot for
-- stories that are already saved (so they are not downloaded twice).
function LiterPlugin:storyMeta(story, saved)
    local parts = {}
    if self:getShowRating() and story.rating and story.rating > 0 then
        parts[#parts + 1] = string.format("%.1f★", story.rating)
    end
    if self:getShowWords() then
        local words = shortNumber(story.words)
        if words then
            parts[#parts + 1] = words
        end
    end
    local meta = table.concat(parts, " · ")
    if saved then
        return meta ~= "" and ("● " .. meta) or "●"
    end
    return meta
end

-- Long-press on a story: everything the feed knows that the row cannot show,
-- plus the two ways of finding more of the same.
function LiterPlugin:showStoryDetails(story, saved)
    local lines = {}
    local facts = {}
    if story.rating and story.rating > 0 then
        local rating = string.format("%.1f★", story.rating)
        if story.rating_count and story.rating_count > 0 then
            rating = T(_("%1 (%2 votes)"), rating, story.rating_count)
        end
        facts[#facts + 1] = rating
    end
    if story.words then
        facts[#facts + 1] = T(_("%1 words"), groupDigits(story.words))
    end
    local category = story.category and categoryName(story.category)
    if category then
        facts[#facts + 1] = category
    end
    if #facts > 0 then
        lines[#lines + 1] = table.concat(facts, " · ")
    end
    if type(story.tags) == "table" and #story.tags > 0 then
        lines[#lines + 1] = T(_("Tags: %1"), table.concat(story.tags, ", "))
    end
    lines[#lines + 1] = ""
    if story.description and story.description ~= "" then
        lines[#lines + 1] = story.description
        lines[#lines + 1] = ""
    end
    if saved then
        lines[#lines + 1] = _("Saved on this device.")
    else
        lines[#lines + 1] = _("Not saved yet.")
    end

    local viewer
    local actions = {}
    if story.author and story.author ~= "" and story.author ~= "Unknown author" then
        actions[#actions + 1] = {
            text = _("More by this author"),
            callback = function()
                UIManager:close(viewer)
                self:openFeed("author", { author = story.author, page = 1 })
            end,
        }
    end
    if type(story.tags) == "table" and #story.tags > 0 then
        actions[#actions + 1] = {
            text = T(_("More like “%1”"), story.tags[1]),
            callback = function()
                UIManager:close(viewer)
                self:openTagFeed({ story.tags[1] })
            end,
        }
    end
    local buttons = {}
    if #actions > 0 then
        buttons[#buttons + 1] = actions
    end
    buttons[#buttons + 1] = {
        {
            text = _("Close"),
            callback = function()
                UIManager:close(viewer)
            end,
        },
    }

    viewer = TextViewer:new{
        title = story.title,
        text = table.concat(lines, "\n"),
        buttons_table = buttons,
    }
    -- Consume Back, or it reaches the file manager and offers to exit while
    -- this pop-up is still open.
    viewer.onBack = function()
        viewer:onClose()
        return true
    end
    UIManager:show(self:trackWindow(viewer))
end

function LiterPlugin:closeMenu()
    self:closeStoryMenu()
    if self.menu_container then
        UIManager:close(self.menu_container)
        self.menu_container = nil
    end
end

function LiterPlugin:closeStoryMenu()
    if self.story_menu then
        UIManager:close(self.story_menu)
        self.story_menu = nil
    end
end

function LiterPlugin:showMenu(items)
    self:closeMenu()
    local container = CenterContainer:new{
        dimen = Screen:getSize(),
        ignore = "height",
    }
    -- A TouchMenu tab entry is itself the item table: text/icon are named keys
    -- and the items live in the array part (TouchMenu:switchMenuTab does
    -- self.item_table = self.tab_item_table[tab_num]).
    local tab = {
        text = _("Liter"),
        icon = "book.opened",
    }
    for item_index, item in ipairs(items) do
        tab[#tab + 1] = item
    end
    local menu = TouchMenu:new{
        width = Screen:getWidth(),
        tab_item_table = { tab },
        show_parent = container,
        close_callback = function()
            self:closeMenu()
        end,
    }
    container[1] = menu
    self.menu_container = container
    UIManager:show(container)
end

function LiterPlugin:runTrapped(text, task)
    Trapper:info(text, false, true)
    local completed, result = Trapper:dismissableRunInSubprocess(task, Trapper.current_widget)
    if not completed then
        return nil, _("Cancelled.")
    end
    if not result then
        return nil, _("The request failed.")
    end
    return result
end

function LiterPlugin:loadFeed(kind, opts)
    opts = opts or {}
    local min_words = self:getMinWords()
    local hidden_categories = self:getHideEInkCategories() and eInkHiddenCategories() or nil
    local page_size = self:getPageSize()
    local result, err = self:runTrapped(_("Loading stories…"), function()
        local feed, fetch_error
        local page = math.max(1, math.floor(tonumber(opts.page) or 1))
        for attempt = 1, MAX_EMPTY_PAGES do
            local page_opts = copyOptions(opts)
            page_opts.page = page
            page_opts.page_size = page_size
            feed, fetch_error = Liter.fetchFeed(kind, page_opts)
            if not feed then
                return { error = fetch_error }
            end
            feed.items = filterStories(feed.items, min_words, hidden_categories)
            feed.skipped = attempt - 1
            if #feed.items > 0 or not feed.has_more then
                break
            end
            page = page + 1
        end
        return { feed = feed }
    end)
    if not result then
        return nil, err
    end
    if not result.feed then
        return nil, result.error or _("Could not load the stories.")
    end
    local feed = result.feed
    -- Tag ids resolved for this page are kept, so the next page and the back
    -- button do not resolve the same names over the network again.
    if type(feed.tags) == "table" and #feed.tags > 0 then
        opts.tags = feed.tags
    end
    if type(feed.missing_tags) == "table" and #feed.missing_tags > 0 then
        opts.missing_tags = feed.missing_tags
    end
    return feed
end

-- Cache key for a feed page, so the back button and the page arrows do not
-- refetch a list that is already in memory.
function LiterPlugin:feedCacheKey(kind, opts)
    local parts = { kind, tostring(math.max(1, math.floor(tonumber(opts.page) or 1))) }
    if opts.period then parts[#parts + 1] = "p" .. tostring(opts.period) end
    if opts.category then parts[#parts + 1] = "c" .. tostring(opts.category) end
    if opts.query then parts[#parts + 1] = "q" .. tostring(opts.query) end
    if opts.sort then parts[#parts + 1] = "s" .. tostring(opts.sort) end
    if type(opts.tags) == "table" then
        local ids = {}
        for tag_index, tag in ipairs(opts.tags) do
            ids[tag_index] = tostring(tag.id)
        end
        if #ids > 0 then
            parts[#parts + 1] = "t" .. table.concat(ids, ",")
        end
    end
    return table.concat(parts, "|")
end

function LiterPlugin:cacheFeed(feed, opts)
    self.feed_cache = self.feed_cache or {}
    local count = 0
    for _ in pairs(self.feed_cache) do
        count = count + 1
    end
    if count >= FEED_CACHE_SIZE then
        self.feed_cache = {}
    end
    local page_opts = copyOptions(opts)
    page_opts.page = feed.page or page_opts.page
    self.feed_cache[self:feedCacheKey(feed.kind, page_opts)] = feed
end

function LiterPlugin:getCachedFeed(kind, opts)
    self.feed_cache = self.feed_cache or {}
    return self.feed_cache[self:feedCacheKey(kind, opts)]
end

-- Is this story already on the device?  The cache index is authoritative, but
-- it can be lost (settings reset, plugin renamed), so a file named after the
-- story counts as well: the name is derived from the story itself.
function LiterPlugin:findSavedStory(index, story)
    local entry = Library.get(index, story.slug)
    if entry and Document.exists(entry.path) then
        return entry
    end
    local candidate = Library.pathFor(self:getDownloadDirectory(), story)
    if Document.exists(candidate) then
        return { slug = story.slug, title = story.title, path = candidate }
    end
end

-- The items of a story list: one row per story, plus the page steps.
function LiterPlugin:buildStoryItems(feed, opts)
    local index = self:getCache()
    local hide_saved = self:getHideSaved()
    local min_rating = self:getMinRating()
    local items = {}
    local hidden = 0
    for story_index, story in ipairs(feed.items) do
        local saved_entry = self:findSavedStory(index, story)
        local skip = (hide_saved and saved_entry ~= nil)
            or (min_rating > 0 and story.rating and story.rating < min_rating)
        if skip then
            hidden = hidden + 1
        else
            items[#items + 1] = {
                text = self:storyLabel(story),
                mandatory = self:storyMeta(story, saved_entry ~= nil),
                mandatory_dim = true,
                story = story,
                saved = saved_entry ~= nil,
                callback = function()
                    self:openStory(story)
                end,
            }
        end
    end

    if #feed.items == 0 then
        local min_words = self:getMinWords()
        local text
        if min_words > 0 then
            text = feed.has_more
                and T(_("No stories of at least %1 words in the pages checked. Try the next page."), min_words)
                or T(_("No stories of at least %1 words found."), min_words)
        else
            text = _("No stories found.")
        end
        items[#items + 1] = { text = text, select_enabled = false }
    elseif #items == 0 then
        items[#items + 1] = {
            text = T(_("All %1 stories here are hidden by the settings (saved, rating)."), hidden),
            select_enabled = false,
        }
    end

    local start_page = math.max(1, math.floor(tonumber(opts.page) or 1))
    local current_page = tonumber(feed.page) or start_page
    local back = opts.back or {}
    if #back > 0 then
        items[#items + 1] = {
            text = _("◂ Previous page"),
            callback = function()
                local previous_opts = copyOptions(opts)
                previous_opts.page = back[#back]
                previous_opts.back = copyList(back)
                table.remove(previous_opts.back)
                self:showFeedPage(feed.kind, previous_opts)
            end,
        }
    end
    if feed.has_more then
        items[#items + 1] = {
            text = _("Next page ▸"),
            callback = function()
                local next_opts = copyOptions(opts)
                next_opts.page = current_page + 1
                next_opts.back = copyList(back)
                next_opts.back[#next_opts.back + 1] = current_page
                self:openFeed(feed.kind, next_opts)
            end,
        }
    end
    return items
end

-- The full-screen list widget shared by story lists and simple lists (tags).
function LiterPlugin:createListMenu(options)
    local menu
    menu = Menu:new{
        title = options.title,
        subtitle = options.subtitle,
        item_table = options.items,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
        title_bar_left_icon = "chevron.left",
        items_max_lines = STORY_ITEM_LINES,
    }
    menu.onMenuHold = function(menu_self, item)
        if options.on_hold then
            options.on_hold(item)
        end
        return true
    end
    menu.onLeftButtonTap = function()
        if options.on_back then
            options.on_back()
        else
            self:closeMenu()
        end
    end
    -- Without this, the Back button falls through to the file manager, which
    -- offers "Exit KOReader?" while this list is still on screen.
    menu.onBack = function()
        if options.on_back then
            options.on_back()
        else
            self:closeMenu()
        end
        return true
    end
    menu.close_callback = function()
        if self.story_menu == menu then
            self.story_menu = nil
        end
    end

    self:closeMenu()
    self.story_menu = menu
    UIManager:show(menu)
    return menu
end

-- Show a feed page as a Menu: a real title bar (feed name + story count), a
-- back arrow that returns to the previous page (or closes the list), the story
-- rows, and the page arrows of the widget itself.
function LiterPlugin:showStoryList(feed, opts)
    opts = opts or {}
    self:cacheFeed(feed, opts)
    self:createListMenu{
        title = self:feedTitle(feed, opts),
        subtitle = self:feedSubtitle(feed, opts),
        items = self:buildStoryItems(feed, opts),
        on_hold = function(item)
            if item.story then
                self:showStoryDetails(item.story, item.saved)
            end
        end,
        on_back = function()
            self:goBack(feed.kind, opts)
        end,
    }
end

-- Show a feed page that is already in memory, or fetch it.
function LiterPlugin:showFeedPage(kind, opts)
    local cached = self:getCachedFeed(kind, opts)
    if cached then
        self:showStoryList(cached, opts)
        return
    end
    self:openFeed(kind, opts)
end

-- Left arrow / back: the previous feed page when the list was reached from
-- one, otherwise simply close the list.
function LiterPlugin:goBack(kind, opts)
    local back = opts.back or {}
    if #back == 0 then
        self:closeMenu()
        return
    end
    local previous_opts = copyOptions(opts)
    previous_opts.page = back[#back]
    previous_opts.back = copyList(back)
    table.remove(previous_opts.back)
    self:showFeedPage(kind, previous_opts)
end

function LiterPlugin:openFeed(kind, opts)
    opts = opts or {}
    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function()
            local feed, err = self:loadFeed(kind, opts)
            if not feed then
                Trapper:info(err or _("Could not load the stories."))
                return
            end
            Trapper:clear()
            self:showStoryList(feed, opts)
        end)
    end)
end

function LiterPlugin:openStory(story)
    if not story or not story.slug then
        return
    end
    local index = self:getCache()
    local cached = Library.get(index, story.slug)
    if cached and Document.exists(cached.path) then
        self:openCached(cached)
        return
    end

    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function()
            self:downloadAndOpen(story)
        end)
    end)
end

-- Where a story is saved: the stories folder, or a per-series subfolder.  Runs
-- inside Trapper:wrap because it may ask the user (Trapper:confirm yields).
function LiterPlugin:chooseDirectory(story)
    local root = self:getDownloadDirectory()
    local base = Series.parseTitle(story.title)
    if not base then
        return root
    end
    local key = Series.key(story.author, base)
    if not key then
        return root
    end

    local folders = self:getSeriesFolders()
    local choice = folders[key]
    if choice == nil then
        local mode = self:getSeriesMode()
        if mode == "never" then
            return root
        end
        local folder = self:seriesFolderName(folders, key, base, story.author)
        if mode == "ask" then
            local accepted = Trapper:confirm(
                T(_("“%1” looks like part of a series. Save all its chapters in a folder named “%2”?"),
                    story.title, folder),
                _("No"), _("Yes"))
            choice = accepted and folder or false
        else
            choice = folder
        end
        folders[key] = choice
        self:setSeriesFolders(folders)
    end
    if choice then
        return root .. "/" .. choice, true
    end
    return root
end

-- Folder name for a new series; two different series with the same title (other
-- authors) must not share a folder.
function LiterPlugin:seriesFolderName(folders, key, base, author)
    local name = Document.sanitizeFolderName(base)
    for other_key, other_folder in pairs(folders) do
        if other_key ~= key and type(other_folder) == "string"
            and other_folder:lower() == name:lower() then
            return Document.sanitizeFolderName(base .. " - " .. tostring(author or ""))
        end
    end
    return name
end

-- `prefetched` is an already retrieved first page, so it is not requested twice.
function LiterPlugin:downloadAndOpen(story, prefetched)
    local first = prefetched
    if not first then
        local result, err = self:runTrapped(T(_("Retrieving “%1”…"), story.title or story.slug), function()
            local page, fetch_error = Liter.fetchStoryPage(story.slug, 1)
            return { story = page, error = fetch_error }
        end)
        if not result then
            Trapper:info(err)
            return
        end
        if not result.story then
            Trapper:info(result.error or _("The story could not be retrieved."))
            return
        end
        first = result.story
    end

    local index = self:getCache()
    local cached = Library.get(index, first.slug)
    if cached and Document.exists(cached.path) then
        Trapper:clear()
        self:openCached(cached)
        return
    end

    local directory, in_series_folder = self:chooseDirectory(first)

    Trapper:info(T(_("Downloading “%1” (%2 pages)…"), first.title, first.page_count), false, true)
    local entry, save_error, cancelled = self:saveStory(first, directory)
    if cancelled then
        Trapper:info(_("Download cancelled."))
        return
    end
    if not entry then
        Trapper:info(save_error or _("Could not save the story."))
        return
    end
    self:setCache(Library.upsert(self:getCache(), entry))

    local target = entry
    if in_series_folder then
        target = self:offerSeriesDownload(entry, directory) or entry
    end
    Trapper:clear()
    self:openCached(target)
end

-- Fetches every page of `first` (page 1 may already be present), writes the
-- HTML file into `directory` and returns the new cache entry.  Runs in a
-- subprocess.  Returns nil, error, cancelled on failure.
function LiterPlugin:saveStory(first, directory)
    local completed, written = Trapper:dismissableRunInSubprocess(function()
        local fetched, fetch_error = Liter.fetchStory(first.slug, nil, first.page_text and first or nil)
        if not fetched then
            return { error = fetch_error }
        end
        local cleaned_pages = {}
        for page_number = 1, fetched.page_count do
            local cleaned, clean_error = Scraper.cleanContent(fetched.pages[page_number])
            if not cleaned then
                return { error = clean_error }
            end
            cleaned_pages[page_number] = cleaned
        end
        local html = Document.render(fetched, table.concat(cleaned_pages, "\n"))
        -- the path is built from the fetched story: a chapter requested by slug
        -- alone has no title yet
        local path = Library.pathFor(directory, fetched)
        local ok, write_error = Document.write(path, html)
        if not ok then
            return { error = write_error }
        end
        return {
            ok = true,
            path = path,
            story = {
                id = fetched.id, slug = fetched.slug, title = fetched.title,
                author = fetched.author, words = fetched.words, page_count = fetched.page_count,
            },
        }
    end, Trapper.current_widget)

    if not completed then
        return nil, nil, true
    end
    if not written or not written.ok then
        return nil, written and written.error or _("Could not save the story.")
    end
    return Library.entryFromStory(written.story, written.path)
end

-- Finds the other chapters of the series `story` belongs to.  Returns a list of
-- { chapter, slug, title, author } sorted by chapter (always including the
-- story itself), or nil, error.  Runs in a subprocess.
function LiterPlugin:discoverChapters(story)
    local base, chapter, __, total = Series.parseTitle(story.title)
    local key = base and Series.key(story.author, base)
    if not key then
        return nil, _("This story does not look like part of a series.")
    end
    local result, err = self:runTrapped(T(_("Looking for all chapters of “%1”…"), base), function()
        local found = {
            [chapter] = { chapter = chapter, slug = story.slug, title = story.title, author = story.author },
        }
        -- 1. search for the series; keep stories of the same author that either
        -- have a matching series title or whose address starts like this one's
        -- ("dj-and-jay-ch-"), whatever their title looks like
        local prefix = Series.slugPrefix(story.slug)
        local author_key = Series.key(story.author, "x")
        local known = { [story.slug] = true }
        local function add(item, number)
            number = number or 1000
            while found[number] do
                number = number + 0.01
            end
            found[number] = {
                chapter = number, slug = item.slug, title = item.title, author = item.author,
            }
            known[item.slug] = true
        end
        local queries = { base }
        if prefix then
            local words = prefix:gsub("[-_]+", " "):gsub("%s+$", "")
            if words ~= "" and words:lower() ~= base:lower() then
                queries[#queries + 1] = words
            end
        end
        local search_error
        for _q, query in ipairs(queries) do
            for page_number = 1, DISCOVER_PAGES do
                local feed, feed_error = Liter.fetchFeed("search", { query = query, page = page_number })
                if not feed then
                    search_error = feed_error
                    break
                end
                for _i, item in ipairs(feed.items) do
                    if not known[item.slug] then
                        local item_base, item_chapter = Series.parseTitle(item.title)
                        if item_base and Series.key(item.author, item_base) == key then
                            add(item, item_chapter)
                        elseif prefix and Series.key(item.author, "x") == author_key
                            and item.slug:lower():sub(1, #prefix) == prefix then
                            add(item, Series.slugNumber(item.slug, prefix))
                        end
                    end
                end
                if not feed.has_more then
                    break
                end
            end
        end
        -- 2. walk the slug numbering up and down to fill gaps the search missed;
        -- tolerate a couple of missing numbers
        local function probe(from, number, fraction)
            local guesses = Series.slugCandidates(from.slug, number, fraction)
            if #guesses == 0 and not fraction then
                local fallback = Series.bumpSlug(from.slug, math.floor(number - from.chapter))
                guesses = { fallback }
            end
            if number == 1 and not fraction then
                guesses[#guesses + 1] = Series.stripNumber(from.slug)
            end
            local wanted = number + (fraction and tonumber("0." .. fraction) or 0)
            for _g, guess in ipairs(guesses) do
                if guess and guess ~= from.slug then
                    local page = Liter.fetchStoryPage(guess, 1)
                    if page and Series.matches(page, key, wanted) then
                        return { chapter = wanted, slug = guess, title = page.title, author = page.author }
                    end
                end
            end
        end

        for _d, delta in ipairs({ 1, -1 }) do
            local last = found[chapter]
            local number = Series.step(chapter, delta)
            local misses = 0
            while number >= 1 and number <= (total or 999) and misses < 3 do
                if found[number] then
                    last = found[number]
                    misses = 0
                else
                    local hit = probe(last, number)
                    if hit then
                        found[number] = hit
                        last = hit
                        misses = 0
                    else
                        misses = misses + 1
                    end
                end
                number = number + delta
            end
        end

        -- half chapters ("Ch. 01.5") sit between two whole ones
        local wholes = {}
        for number, item in pairs(found) do
            if number == math.floor(number) then
                wholes[#wholes + 1] = number
            end
        end
        table.sort(wholes)
        if #wholes <= 40 then
            for _w, number in ipairs(wholes) do
                if not found[number + 0.5] then
                    local hit = probe(found[number], number, 5)
                    if hit then
                        found[hit.chapter] = hit
                    end
                end
            end
        end

        local list = {}
        for _c, item in pairs(found) do
            list[#list + 1] = item
        end
        table.sort(list, function(a, b) return a.chapter < b.chapter end)
        if #list < 2 and search_error then
            return { error = search_error }
        end
        return { chapters = list }
    end)
    if not result then
        return nil, err
    end
    if result.error then
        return nil, result.error
    end
    return result.chapters
end

-- Series follow-up after the first chapter was saved into its folder: offer to
-- download every chapter, then offer to start from the first one.  Both
-- questions can be answered in advance from Settings.  Returns the entry to
-- open (nil = the one just saved).  Runs inside Trapper:wrap.
function LiterPlugin:offerSeriesDownload(entry, directory)
    local current = select(2, Library.seriesOf(entry))
    if not self:isAutoSeriesDownload() and not Trapper:confirm(
        _("Download all chapters of this series now?"), _("No"), _("Yes")) then
        return nil
    end

    local chapters, err = self:discoverChapters(entry)
    if not chapters then
        Trapper:info(err or _("Could not look up the other chapters."))
        return nil
    end

    local total = #chapters
    local saved, failed = 0, 0
    for position, item in ipairs(chapters) do
        local index = self:getCache()
        local cached = Library.get(index, item.slug)
        if not (cached and Document.exists(cached.path)) and item.slug ~= entry.slug then
            Trapper:info(T(_("Downloading chapter %1 (%2 of %3)…"), item.chapter, position, total), false, true)
            local save_result = { self:saveStory({ slug = item.slug }, directory) }
            local new_entry, cancelled = save_result[1], save_result[3]
            if cancelled then
                Trapper:info(_("Download cancelled."))
                break
            end
            if new_entry then
                self:setCache(Library.upsert(self:getCache(), new_entry))
                saved = saved + 1
            else
                failed = failed + 1
            end
        end
    end
    if failed > 0 then
        self:showMessage(T(_("Downloaded %1 chapters; %2 failed."), saved, failed))
    end

    -- Ask where to start reading, unless this already is the first chapter found
    -- (or the answer is fixed in Settings).
    local first_chapter = chapters[1]
    if first_chapter and first_chapter.chapter < current then
        local first_entry = Library.get(self:getCache(), first_chapter.slug)
        if first_entry and Document.exists(first_entry.path) then
            if self:isStartFromFirst() then
                return first_entry
            end
            local question
            if first_chapter.chapter == 1 then
                question = T(_("Start reading from chapter %1 or from the first chapter?"), current)
            else
                question = T(_("Chapter 1 could not be found; the earliest chapter found is %1. Start reading from chapter %2 or from chapter %1?"),
                    first_chapter.chapter, current)
            end
            local from_first = Trapper:confirm(question,
                T(_("Chapter %1"), current),
                T(_("Chapter %1"), first_chapter.chapter))
            if from_first then
                return first_entry
            end
        end
    end
    return nil
end

function LiterPlugin:openPath(path)
    local ReaderUI = require("apps/reader/readerui")
    if self.ui and self.ui.document then
        if self.ui.document.file == path then
            return -- already reading this story; keep the current page
        end
        self.ui:switchDocument(path)
    else
        if FileManager.instance then
            FileManager.instance:onSetupShowReader()
        end
        ReaderUI:showReader(path)
    end
end

function LiterPlugin:openCached(entry)
    if not entry or not Document.exists(entry.path) then
        self:showMessage(_("The cached story file is missing."))
        return
    end
    local index = self:getCache()
    Library.touch(index, entry.slug)
    self:setCache(index)
    self:closeMenu()
    Trapper:clear()
    self:openPath(entry.path)
end

function LiterPlugin:continueReading()
    local last = Library.lastOpened(self:getCache())
    if not last or not Document.exists(last.path) then
        self:showMessage(_("No cached story has been read yet."))
        return
    end
    self:openCached(last)
end

function LiterPlugin:getCachedMenuItems()
    local index = self:getCache()
    local removed = Library.prune(index, Document.exists)
    if #removed > 0 then
        self:setCache(index)
    end
    local items = {}
    for listing_index, listed in ipairs(Library.listing(index)) do
        if listed.series then
            local chapters = {}
            for chapter_index, entry in ipairs(listed.series.entries) do
                chapters[#chapters + 1] = {
                    text = entry.title,
                    callback = function()
                        self:openCached(entry)
                    end,
                }
            end
            items[#items + 1] = {
                text = T(_("%1 (%2 chapters)"), listed.series.title, #listed.series.entries),
                sub_item_table = chapters,
            }
        else
            local entry = listed.entry
            items[#items + 1] = {
                text = T(_("%1 — %2"), entry.title, entry.author),
                callback = function()
                    self:openCached(entry)
                end,
            }
        end
    end
    if #items == 0 then
        items[#items + 1] = {
            text = _("No cached stories yet."),
            enabled = false,
        }
    else
        items[#items + 1] = {
            text = _("Delete a cached story"),
            callback = function()
                self:showDeleteCachedMenu()
            end,
        }
        items[#items + 1] = {
            text = _("Clear cache"),
            callback = function()
                self:confirmClearCache()
            end,
        }
    end
    return items
end

-- Offline search over what is already on the device (title or author).
function LiterPlugin:showCacheSearch()
    self:showInputDialog{
        title = _("Find a cached story"),
        description = _("Part of the title or of the author's name."),
        accept_text = _("Find"),
        callback = function(value)
            local needle = tostring(value or ""):lower()
            needle = needle:match("^%s*(.-)%s*$")
            if needle == "" then
                return
            end
            local items = {}
            for _index, entry in ipairs(Library.sorted(self:getCache())) do
                local haystack = (tostring(entry.title or "") .. " " .. tostring(entry.author or "")):lower()
                if haystack:find(needle, 1, true) then
                    items[#items + 1] = {
                        text = T(_("%1 — %2"), entry.title, entry.author),
                        mandatory = entry.words and shortNumber(entry.words) or nil,
                        mandatory_dim = true,
                        callback = function()
                            self:openCached(entry)
                        end,
                    }
                end
            end
            if #items == 0 then
                self:showMessage(_("No cached story matches."))
                return
            end
            self:createListMenu{
                title = _("Found in cache"),
                subtitle = T(_("%1 stories"), #items),
                items = items,
            }
        end,
    }
end

function LiterPlugin:showDeleteCachedMenu()
    local index = self:getCache()
    Library.prune(index, Document.exists)
    self:setCache(index)

    local items = {
        {
            text = _("Delete a cached story"),
            enabled = false,
        },
    }
    for entry_index, entry in ipairs(Library.sorted(index)) do
        items[#items + 1] = {
            text = T(_("%1 — %2"), entry.title, entry.author),
            callback = function()
                UIManager:show(ConfirmBox:new{
                    text = T(_("Delete “%1” from the cache?"), entry.title),
                    ok_text = _("Delete"),
                    ok_callback = function()
                        if self:deleteCachedEntry(entry) then
                            local current = self:getCache()
                            Library.remove(current, entry.slug)
                            self:setCache(current)
                            self:showDeleteCachedMenu()
                        end
                    end,
                })
            end,
        }
    end
    if #items == 1 then
        items[#items + 1] = {
            text = _("No cached stories yet."),
            enabled = false,
        }
    end
    self:showMenu(items)
end

function LiterPlugin:confirmClearCache()
    UIManager:show(ConfirmBox:new{
        text = _("Delete every cached Literotica story?"),
        ok_text = _("Delete"),
        ok_callback = function()
            self:clearCache()
        end,
    })
end

function LiterPlugin:deleteStoryFile(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    if self.ui and self.ui.document and self.ui.document.file == path then
        self:showMessage(_("Close the story before deleting it."))
        return false
    end
    if not Document.exists(path) then
        purgeStorySidecars(path)
        return true
    end
    -- FileManager:deleteFile also removes the .sdr sidecar and History entry.
    if FileManager.instance and type(FileManager.instance.deleteFile) == "function" then
        if FileManager.instance:deleteFile(path, true) then
            return true
        end
    else
        if Document.remove(path) then
            purgeStorySidecars(path)
            return true
        end
    end
    -- The file could not be removed by FileManager; still clean its metadata.
    purgeStorySidecars(path)
    return not Document.exists(path)
end

-- Delete a cached story and, when it lived in a series folder that is now
-- empty, the folder too.  The stories root itself is never removed.
function LiterPlugin:deleteCachedEntry(entry)
    if type(entry) ~= "table" then
        return false
    end
    if not self:deleteStoryFile(entry.path) then
        return false
    end
    self:removeEmptySeriesFolder(entry.path)
    return true
end

function LiterPlugin:removeEmptySeriesFolder(path)
    local folder = type(path) == "string" and path:match("^(.*)/[^/]+$")
    local root = self:getDownloadDirectory()
    if not folder or folder == root or folder:sub(1, #root + 1) ~= root .. "/" then
        return false
    end
    -- lfs.rmdir only succeeds on an empty directory.
    return lfs.rmdir(folder) and true or false
end

-- The cached story being read, else the one read last.
function LiterPlugin:currentEntry()
    local index = self:getCache()
    local file = self.ui and self.ui.document and self.ui.document.file
    local entry = file and Library.findByPath(index, file)
    return entry or Library.lastOpened(index)
end

-- Looks for chapter (entry's chapter + delta) of the same series.  Runs the
-- network lookup in a subprocess.  Returns { story = ... } (with page_text when
-- the first page is already fetched), { not_found = true } or { error = ... }.
function LiterPlugin:findChapter(entry, delta)
    local key, chapter, base = Library.seriesOf(entry)
    local target = Series.step(chapter, delta)
    local slug = entry.slug
    local result, err = self:runTrapped(T(_("Looking for chapter %1…"), target), function()
        -- 1. the slug usually just counts up: story-ch-04 -> story-ch-05
        local guesses = Series.slugCandidates(slug, target)
        if #guesses == 0 then
            guesses = { Series.bumpSlug(slug, delta) }
        end
        for _g, guess in ipairs(guesses) do
            if guess and guess ~= slug then
                local page = Liter.fetchStoryPage(guess, 1)
                if page and Series.matches(page, key, target) then
                    return { story = page }
                end
            end
        end
        -- 2. otherwise search for the series title and match author + chapter
        local search_error
        for page_number = 1, SEARCH_PAGES do
            local feed, feed_error = Liter.fetchFeed("search", { query = base, page = page_number })
            if not feed then
                search_error = feed_error
                break
            end
            for item_index, item in ipairs(feed.items) do
                if Series.matches(item, key, target) then
                    return { story = { slug = item.slug, title = item.title, author = item.author } }
                end
            end
            if not feed.has_more then
                break
            end
        end
        if search_error then
            return { error = search_error }
        end
        return { not_found = true }
    end)
    if not result then
        return { error = err }
    end
    return result
end

-- Open the next (delta = 1) or previous (delta = -1) chapter of the story that
-- is being read: a cached chapter opens instantly, otherwise it is looked up
-- online and downloaded.
function LiterPlugin:openAdjacentChapter(delta)
    local entry = self:currentEntry()
    if not entry then
        self:showMessage(_("Open a Literotica story first."))
        return
    end
    local key, chapter = Library.seriesOf(entry)
    if not key then
        self:showMessage(_("This story does not look like part of a series."))
        return
    end
    if Series.step(chapter, delta) < 1 then
        self:showMessage(_("This is the first chapter."))
        return
    end

    local index = self:getCache()
    local neighbour = Library.neighbour(index, entry, delta)
    if neighbour and Document.exists(neighbour.path) then
        self:openCached(neighbour)
        return
    end

    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function()
            local found = self:findChapter(entry, delta)
            if found.story then
                self:downloadAndOpen(found.story, found.story.page_text and found.story or nil)
            elseif found.not_found then
                if delta > 0 then
                    local current = self:getCache()
                    Library.markNoNext(current, entry.slug)
                    self:setCache(current)
                end
                Trapper:info(delta > 0 and _("No next chapter found.") or _("No previous chapter found."))
            else
                Trapper:info(found.error or _("Could not look up the chapter."))
            end
        end)
    end)
end

-- Fired by ReaderStatus when the last page is passed.  ReaderStatus does not
-- consume the event, so its own end-of-document pop-up stays underneath this
-- question; answering "No" simply leaves the user there.
function LiterPlugin:onEndOfBook()
    if not self:isOfferNextEnabled() then
        return
    end
    local file = self.ui and self.ui.document and self.ui.document.file
    if not file then
        return
    end
    local entry = Library.findByPath(self:getCache(), file)
    if not entry then
        return
    end
    local key, chapter = Library.seriesOf(entry)
    if not key or Library.hasNoNext(entry) or self.offered_next[file] then
        return
    end
    self.offered_next[file] = true
    local next_entry = Library.neighbour(self:getCache(), entry, 1)
    local next_label = next_entry and select(2, Library.seriesOf(next_entry)) or Series.step(chapter, 1)
    UIManager:show(self:trackWindow(ConfirmBox:new{
        text = T(_("You reached the end of chapter %1. Open chapter %2?"), chapter, next_label),
        ok_text = _("Open"),
        ok_callback = function()
            self:openAdjacentChapter(1)
        end,
    }))
end

function LiterPlugin:clearCache()
    local index = self:getCache()
    for slug, entry in pairs(index) do
        if type(entry) == "table" then
            self:deleteCachedEntry(entry)
        end
    end
    local remaining = self:getCache()
    Library.prune(remaining, Document.exists)
    self:setCache(remaining)
    if next(remaining) == nil then
        self:showMessage(_("Cached stories deleted."))
    else
        self:showMessage(_("Some cached stories could not be deleted."))
    end
end

function LiterPlugin:openCacheFolder()
    local directory = self:getDownloadDirectory()
    if lfs.attributes(directory, "mode") ~= "directory" then
        self:showMessage(_("No Literotica stories have been cached yet."))
        return
    end
    if FileManager.instance then
        FileManager.instance:reinit(directory)
    else
        FileManager:showFiles(directory)
    end
end

return LiterPlugin
