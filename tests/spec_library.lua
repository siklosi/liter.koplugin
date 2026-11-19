local Runner = require("runner")
local Library = require("liter_library")

local eq = Runner.eq
local ok = Runner.ok


Runner.test("normalize replaces a corrupt index", function()
    eq(type(Library.normalize(nil)), "table")
    eq(type(Library.normalize("junk")), "table")
    local index = { a = {} }
    eq(Library.normalize(index), index)
end)

Runner.test("pathFor builds a directory and html filename", function()
    local path = Library.pathFor("/books/stories", {
        title = "A/B", id = "42", slug = "ab",
    })
    eq(path, "/books/stories/A_B - 42.html")
end)

Runner.test("entryFromStory keeps the useful metadata", function()
    local entry = Library.entryFromStory({
        id = 42, slug = "ab", title = "T", author = "A", words = 100, page_count = 3,
    }, "/cache/T.html", 1000)
    eq(entry.id, "42")
    eq(entry.slug, "ab")
    eq(entry.title, "T")
    eq(entry.author, "A")
    eq(entry.path, "/cache/T.html")
    eq(entry.words, 100)
    eq(entry.pages, 3)
    eq(entry.saved_at, 1000)
    eq(entry.opened_at, nil)
end)

Runner.test("upsert keys by slug and keeps saved_at and opened_at", function()
    local index = {}
    Library.upsert(index, { slug = "a", title = "First", path = "/a.html", saved_at = 10 })
    Library.upsert(index, { slug = "a", title = "Renamed", path = "/a.html", saved_at = 99 })
    eq(index.a.title, "Renamed")
    eq(index.a.saved_at, 10)
    eq(Library.get(index, "a").title, "Renamed")
    eq(Library.get(index, "missing"), nil)

    Library.touch(index, "a", 55)
    Library.upsert(index, { slug = "a", title = "Renamed again", path = "/a.html", saved_at = 100 })
    eq(index.a.opened_at, 55)
end)

Runner.test("sorted lists most recently opened first", function()
    local index = {
        a = { slug = "a", title = "A", opened_at = 10 },
        b = { slug = "b", title = "B", opened_at = 30 },
        c = { slug = "c", title = "C", opened_at = 20 },
        d = { slug = "d", title = "D" },
    }
    local list = Library.sorted(index)
    eq(#list, 4)
    eq(list[1].slug, "b")
    eq(list[2].slug, "c")
    eq(list[3].slug, "a")
    eq(list[4].slug, "d")
    eq(Library.lastOpened(index).slug, "b")
    eq(Library.lastOpened({ d = { slug = "d" } }), nil)
end)

Runner.test("touch updates the opened time", function()
    local index = { a = { slug = "a", opened_at = 10 } }
    Library.touch(index, "a", 500)
    eq(index.a.opened_at, 500)
    eq(Library.touch(index, "nope", 500), nil)
end)

Runner.test("remove and prune drop stale entries", function()
    local index = {
        a = { slug = "a", path = "/a.html" },
        b = { slug = "b", path = "/gone.html" },
        junk = "not a table",
    }
    local removed = Library.prune(index, function(path)
        return path == "/a.html"
    end)
    eq(#removed, 2)
    ok(Library.get(index, "a"))
    eq(Library.get(index, "b"), nil)
    Library.remove(index, "a")
    eq(Library.get(index, "a"), nil)
end)

Runner.test("a story the site calls a chapter is stored as one", function()
    local entry = Library.entryFromStory({
        id = 1200, slug = "foo-2", title = "Foo 2", author = "A",
        series_title = "Foo", series_position = 2,
    }, "/x/foo-2.html")
    eq(entry.series_base, "Foo")
    eq(entry.chapter, 2)
    local key, chapter, base = Library.seriesOf(entry)
    ok(key)
    eq(chapter, 2)
    eq(base, "Foo")

    -- the title wins when it already parses
    local titled = Library.entryFromStory({
        id = 1300, slug = "bar-ch-03", title = "Bar Ch. 03", author = "A",
        series_title = "Something Else", series_position = 7,
    }, "/x/bar.html")
    eq(titled.series_base, "Bar")
    eq(titled.chapter, 3)
end)

return true
