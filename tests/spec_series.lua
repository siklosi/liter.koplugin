-- Pure series helpers: title parsing, keys, slug bumping, library grouping.
local Runner = require("runner")
local Series = require("liter_series")
local Library = require("liter_library")
local Document = require("liter_document")

local eq = Runner.eq
local ok = Runner.ok

Runner.test("parseTitle recognises chapter markers", function()
    local cases = {
        { "Foo Ch. 04", "Foo", 4, 2 },
        { "Foo, Ch.04", "Foo", 4, 2 },
        { "Foo Ch 4", "Foo", 4, 1 },
        { "Foo CH. 07", "Foo", 7, 2 },
        { "Foo Pt. 2", "Foo", 2, 1 },
        { "Foo Part 3", "Foo", 3, 1 },
        { "Foo Chapter 5", "Foo", 5, 1 },
        { "Foo: Part 1", "Foo", 1, 1 },
        { "Foo (Ch. 4)", "Foo", 4, 1 },
        { "Foo – Ch. 4", "Foo", 4, 1 },
        { "Foo Ch. 04 - The Return", "Foo", 4, 2 },
        { "Foo Ch. 04 – Zurück", "Foo", 4, 2 },
        { "Über Café Ch. 12", "Über Café", 12, 2 },
        { "A Long Story Title, Part 10", "A Long Story Title", 10, 2 },
    }
    for case_index, case in ipairs(cases) do
        local base, number, width = Series.parseTitle(case[1])
        eq(base, case[2])
        eq(number, case[3])
        eq(width, case[4])
    end
end)

Runner.test("parseTitle rejects titles that are not chapters", function()
    local cases = {
        "Chapter House Blues", "Church 4", "Apart 2", "Chapter 5", "Ch. 1",
        "Foo Part 2024", "Foo Ch. 4a", "Foo Chapter", "Foo 4", "", "Part 0 Foo",
    }
    for case_index, title in ipairs(cases) do
        eq(Series.parseTitle(title), nil)
    end
    eq(Series.parseTitle(nil), nil)
    eq(Series.parseTitle(42), nil)
end)

Runner.test("series key ignores chapter punctuation and differs per author", function()
    local first = Series.key("Author Zeta", (Series.parseTitle("Foo Ch. 01")))
    local second = Series.key("Author Zeta", (Series.parseTitle("Foo, Ch. 02")))
    eq(first, second)
    ok(first ~= Series.key("Author Beta", "Foo"))
    eq(Series.key("A", "Foo’s Tale!"), Series.key("A", "foo's tale"))
    eq(Series.key("A", ""), nil)
    eq(Series.key("A", "***"), nil)
end)

Runner.test("bumpSlug changes the last number and keeps zero padding", function()
    eq(Series.bumpSlug("story-name-ch-04", 1), "story-name-ch-05")
    eq(Series.bumpSlug("story-name-ch-09", 1), "story-name-ch-10")
    eq(Series.bumpSlug("x-ch-99", 1), "x-ch-100")
    eq(Series.bumpSlug("x-ch-05", -1), "x-ch-04")
    eq(Series.bumpSlug("x-ch-01", -1), nil)
    eq(Series.bumpSlug("no-number", 1), nil)
    eq(Series.bumpSlug("v2-story-ch-3", 1), "v2-story-ch-4")
    eq(Series.bumpSlug(nil, 1), nil)
end)

Runner.test("matches checks author, series and chapter number", function()
    local key = Series.key("Author Zeta", "Foo")
    ok(Series.matches({ title = "Foo Ch. 02", author = "Author Zeta" }, key, 2))
    eq(Series.matches({ title = "Foo Ch. 03", author = "Author Zeta" }, key, 2), false)
    eq(Series.matches({ title = "Foo Ch. 02", author = "Someone Else" }, key, 2), false)
    eq(Series.matches({ title = "Other Ch. 02", author = "Author Zeta" }, key, 2), false)
    eq(Series.matches({ title = "No marker", author = "Author Zeta" }, key, 2), false)
    eq(Series.matches(nil, key, 2), false)
end)

Runner.test("folder names are filesystem safe", function()
    eq(Document.sanitizeFolderName("Foo"), "Foo")
    eq(Document.sanitizeFolderName('A/B:C*D?"E'), "A_B_C_D__E")
    eq(Document.sanitizeFolderName(".."), "Series")
    eq(Document.sanitizeFolderName("  ...Foo...  "), "Foo")
    eq(Document.sanitizeFolderName(""), "Series")
    eq(Document.sanitizeFolderName(nil), "Series")
    local long = Document.sanitizeFolderName(string.rep("é", 200))
    ok(#long <= 100)
    eq(#long % 2, 0) -- cut on a UTF-8 boundary, never inside "é"
end)

local function entry(slug, title, author, opened)
    local story = { id = slug, slug = slug, title = title, author = author }
    local result = Library.entryFromStory(story, "tests/tmp/" .. slug .. ".html", 100)
    result.opened_at = opened
    return result
end

Runner.test("entries carry series data; plain stories do not", function()
    local chapter = entry("foo-ch-04", "Foo Ch. 04", "Zeta")
    eq(chapter.chapter, 4)
    eq(chapter.pad, 2)
    eq(chapter.series_base, "Foo")
    eq(chapter.series_key, Series.key("Zeta", "Foo"))
    local plain = entry("plain", "Plain Story", "Zeta")
    eq(plain.series_key, nil)
    eq(plain.chapter, nil)
end)

Runner.test("seriesOf parses old entries without stored series fields", function()
    local old = { slug = "foo-ch-02", title = "Foo Ch. 02", author = "Zeta", path = "x" }
    local key, chapter, base = Library.seriesOf(old)
    eq(key, Series.key("Zeta", "Foo"))
    eq(chapter, 2)
    eq(base, "Foo")
    eq(Library.seriesOf({ title = "Plain", author = "Zeta" }), nil)
end)

Runner.test("siblings and neighbour use chapter numbers", function()
    local index = {}
    for chapter_index, item in ipairs({
        entry("foo-ch-03", "Foo Ch. 03", "Zeta", 3),
        entry("foo-ch-01", "Foo Ch. 01", "Zeta", 1),
        entry("foo-ch-02", "Foo Ch. 02", "Zeta", 2),
        entry("bar-ch-02", "Bar Ch. 02", "Zeta", 4),
        entry("foo-other", "Foo Ch. 02", "Beta", 5),
    }) do
        index[item.slug] = item
    end
    local siblings = Library.siblings(index, index["foo-ch-02"])
    eq(#siblings, 3)
    eq(siblings[1].slug, "foo-ch-01")
    eq(siblings[2].slug, "foo-ch-02")
    eq(siblings[3].slug, "foo-ch-03")
    eq(Library.neighbour(index, index["foo-ch-02"], 1).slug, "foo-ch-03")
    eq(Library.neighbour(index, index["foo-ch-02"], -1).slug, "foo-ch-01")
    eq(Library.neighbour(index, index["foo-ch-03"], 1), nil)
    eq(Library.neighbour(index, index["bar-ch-02"], 1), nil)
end)

Runner.test("a gap in the chapters is not skipped over", function()
    local index = {
        ["foo-ch-01"] = entry("foo-ch-01", "Foo Ch. 01", "Zeta", 1),
        ["foo-ch-03"] = entry("foo-ch-03", "Foo Ch. 03", "Zeta", 2),
    }
    eq(Library.neighbour(index, index["foo-ch-01"], 1), nil)
end)

Runner.test("listing groups series with two or more cached chapters", function()
    local index = {}
    for item_index, item in ipairs({
        entry("foo-ch-02", "Foo Ch. 02", "Zeta", 10),
        entry("foo-ch-01", "Foo Ch. 01", "Zeta", 30),
        entry("plain", "Plain Story", "Zeta", 20),
        entry("lonely-ch-01", "Lonely Ch. 01", "Zeta", 5),
    }) do
        index[item.slug] = item
    end
    local listing = Library.listing(index)
    eq(#listing, 3)
    -- the group sits where its most recently opened chapter would be
    ok(listing[1].series)
    eq(listing[1].series.title, "Foo")
    eq(#listing[1].series.entries, 2)
    eq(listing[1].series.entries[1].slug, "foo-ch-01")
    eq(listing[1].series.entries[2].slug, "foo-ch-02")
    eq(listing[2].entry.slug, "plain")
    eq(listing[3].entry.slug, "lonely-ch-01") -- a single chapter is a plain item
end)

Runner.test("no-next marker expires", function()
    local index = { ["foo-ch-01"] = entry("foo-ch-01", "Foo Ch. 01", "Zeta", 1) }
    local item = index["foo-ch-01"]
    eq(Library.hasNoNext(item, 1000), false)
    Library.markNoNext(index, "foo-ch-01", 1000)
    eq(Library.hasNoNext(item, 1000 + 3600), true)
    eq(Library.hasNoNext(item, 1000 + 8 * 24 * 3600), false)
end)

Runner.test("findByPath returns the entry for a file", function()
    local item = entry("foo-ch-01", "Foo Ch. 01", "Zeta", 1)
    local index = { [item.slug] = item }
    eq(Library.findByPath(index, item.path), item)
    eq(Library.findByPath(index, "elsewhere.html"), nil)
    eq(Library.findByPath(index, nil), nil)
end)

Runner.test("series: stripNumber drops the trailing chapter marker of a slug", function()
    Runner.eq(Series.stripNumber("my-story-ch-02"), "my-story")
    Runner.eq(Series.stripNumber("my-story-pt-2"), "my-story")
    Runner.eq(Series.stripNumber("my-story-2"), "my-story")
    Runner.eq(Series.stripNumber("my-story"), nil)
end)

Runner.test("series: half chapters and slug candidates", function()
    local base, number = Series.parseTitle("Project Lull Ch. 01.5")
    Runner.eq(base, "Project Lull")
    Runner.eq(number, 1.5)
    Runner.eq(select(2, Series.parseTitle("Project Lull Ch. 02")), 2)
    Runner.eq(select(2, Series.parseTitle("Foo Part 2.5 - Later")), 2.5)
    Runner.eq(Series.parseTitle("Version 1.5"), nil)
    Runner.eq(Series.step(1.5, 1), 2)
    Runner.eq(Series.step(1.5, -1), 1)
    Runner.eq(Series.step(3, 1), 4)
    local list = Series.slugCandidates("project-lull-ch-03", 2)
    Runner.eq(list[1], "project-lull-ch-02")
    local found
    for _, slug in ipairs(list) do
        if slug == "project-lull-ch-02-1" then found = true end
    end
    Runner.ok(found)
    Runner.eq(Series.slugCandidates("project-lull-ch-02-1", 1, 5)[1], "project-lull-ch-01-5")
    Runner.eq(#Series.slugCandidates("no-marker-here", 2), 0)
end)

Runner.test("series: titles ending in 3/4 are parts", function()
    local base, number, _, total = Series.parseTitle("The Long Night 3/4")
    Runner.eq(base, "The Long Night")
    Runner.eq(number, 3)
    Runner.eq(total, 4)
    base, number, _, total = Series.parseTitle("The Long Night (2/4)")
    Runner.eq(base, "The Long Night")
    Runner.eq(number, 2)
    Runner.eq(total, 4)
    Runner.eq(select(2, Series.parseTitle("The Long Night [1/3]")), 1)
    Runner.eq(Series.parseTitle("Odds 5/4"), nil)       -- number above total
    Runner.eq(Series.parseTitle("3/4"), nil)            -- no title
    Runner.eq(Series.parseTitle("A Story of 1/2 a Life"), nil) -- not at the end
    -- same series key for every part
    Runner.eq(Series.key("A", (Series.parseTitle("The Long Night 3/4"))),
        Series.key("A", (Series.parseTitle("The Long Night 4/4"))))
    Runner.eq(Series.slugCandidates("the-long-night-3-4", 2)[1], "the-long-night-2-4")
    Runner.eq(Series.slugCandidates("the-long-night-03-04", 2)[1], "the-long-night-02-04")
end)

return true
