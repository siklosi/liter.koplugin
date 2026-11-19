local Runner = require("runner")
local Document = require("liter_document")

local eq = Runner.eq
local ok = Runner.ok
local contains = Runner.contains
local not_contains = Runner.not_contains

local tmp_root = "tests/tmp"

local function cleanTmp()
    if package.config:sub(1, 1) == "\\" then
        os.execute('rmdir /s /q "' .. tmp_root:gsub("/", "\\") .. '" 2>nul')
    else
        os.execute('rm -rf "' .. tmp_root .. '"')
    end
end

Runner.test("escapeHTML escapes markup characters", function()
    eq(Document.escapeHTML('<a & "b">'), "&lt;a &amp; &quot;b&quot;&gt;")
end)

Runner.test("sanitizeFilename replaces filesystem characters", function()
    eq(Document.sanitizeFilename('A/B: C? "D"', 123), "A_B_ C_ _D_ - 123.html")
    eq(Document.sanitizeFilename("", nil), "Liter story - story.html")
    eq(Document.sanitizeFilename("Name...", "id/1"), "Name - id_1.html")
end)

Runner.test("sanitizeFilename truncates long names without breaking UTF-8", function()
    local long = string.rep("ž", 200)
    local name = Document.sanitizeFilename(long, 7)
    ok(#name <= 140 + 9)
    ok(name:find(" - 7.html", 1, true))
    local before_suffix = name:match("^(.-) %- 7%.html$")
    -- the trailing UTF-8 sequence must be complete
    local index = #before_suffix
    while index > 0 and before_suffix:byte(index) >= 128 and before_suffix:byte(index) <= 191 do
        index = index - 1
    end
    local lead = before_suffix:byte(index)
    local needed = lead < 128 and 1 or lead < 224 and 2 or lead < 240 and 3 or 4
    eq(index + needed - 1, #before_suffix)
end)

Runner.test("render builds a standalone document with escaped metadata", function()
    local html = Document.render({
        title = "Title <One>",
        author = "A & B",
        description = "Desc",
        slug = "safe-story-one",
        id = "100001",
    }, "<p>Body text.</p>")
    contains(html, "<title>Title &lt;One&gt;</title>")
    contains(html, '<meta name="author" content="A &amp; B"/>')
    contains(html, "<h1>Title &lt;One&gt;</h1>")
    contains(html, "by A &amp; B")
    contains(html, '<p class="description">Desc</p>')
    contains(html, "<p>Body text.</p>")
    contains(html, 'href="https://www.literotica.com/s/safe-story-one"')
    not_contains(html, "Title <One>")
    not_contains(html, "margin: 5%")
    not_contains(html, "line-height")
end)

Runner.test("render omits an empty description", function()
    local html = Document.render({ title = "T", author = "A", slug = "s", description = "" }, "body")
    not_contains(html, '<p class="description">')
end)

Runner.test("write creates folders and writes the document", function()
    cleanTmp()
    ok(Document.exists(tmp_root .. "/cache") == false)
    local path = tmp_root .. "/cache/Test Story - 1.html"
    local success, err = Document.write(path, "<html>first</html>")
    ok(success, err)
    ok(Document.exists(path))
    local file = assert(io.open(path, "rb"))
    eq(file:read("*a"), "<html>first</html>")
    file:close()

    -- overwrite (refresh) works too
    ok(Document.write(path, "<html>second</html>"))
    local file2 = assert(io.open(path, "rb"))
    eq(file2:read("*a"), "<html>second</html>")
    file2:close()

    ok(Document.remove(path))
    eq(Document.exists(path), false)
    cleanTmp()
end)

return true
