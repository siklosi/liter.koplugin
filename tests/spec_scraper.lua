local Runner = require("runner")
local Scraper = require("scraper")

local eq = Runner.eq
local ok = Runner.ok
local contains = Runner.contains
local not_contains = Runner.not_contains

Runner.test("cleanContent wraps blank-line paragraphs", function()
    local cleaned, err = Scraper.cleanContent("First paragraph.\n\nSecond paragraph.\n\nThird.")
    ok(cleaned, err)
    eq(cleaned, "<p>First paragraph.</p>\n<p>Second paragraph.</p>\n<p>Third.</p>")
end)

Runner.test("cleanContent keeps single newlines as line breaks", function()
    local cleaned = Scraper.cleanContent("Line one\nLine two\n\nNext block")
    eq(cleaned, "<p>Line one<br/>Line two</p>\n<p>Next block</p>")
end)

Runner.test("cleanContent wraps text around an existing block tag", function()
    local cleaned = Scraper.cleanContent(
        "Before.\n\n<p align=\"center\">* * *</p>\n\nAfter.")
    contains(cleaned, "<p>Before.</p>")
    contains(cleaned, "<p>* * *</p>") -- attributes stripped, block kept
    contains(cleaned, "<p>After.</p>")
end)

Runner.test("cleanContent keeps whitelisted inline tags", function()
    local cleaned = Scraper.cleanContent(
        "A <em>quiet</em> <strong>word</strong> and a <a href=\"https://example.com/x\">link</a>.")
    contains(cleaned, "<em>quiet</em>")
    contains(cleaned, "<strong>word</strong>")
    contains(cleaned, '<a href="https://example.com/x">link</a>')
end)

Runner.test("cleanContent removes scripts, styles, iframes and unsafe attributes", function()
    local cleaned = Scraper.cleanContent(
        "Hi<script>alert(1)</script><style>p{}</style><iframe src=\"x\"></iframe>" ..
        "<span onclick=\"evil()\">there</span> <a href=\"javascript:evil()\">bad</a>.")
    not_contains(cleaned, "<script")
    not_contains(cleaned, "alert(1)")
    not_contains(cleaned, "<style")
    not_contains(cleaned, "<iframe")
    not_contains(cleaned, "onclick")
    not_contains(cleaned, "javascript:")
    contains(cleaned, "Hi")
    contains(cleaned, "there")
    contains(cleaned, "bad")
end)

Runner.test("cleanContent accepts trailing whitespace in a tag", function()
    local cleaned = Scraper.cleanContent('<p class="x" >Text</p>')
    eq(cleaned, "<p>Text</p>")
end)

Runner.test("cleanContent accepts boolean attributes and drops namespace tags", function()
    local cleaned = Scraper.cleanContent("<td nowrap>Cell</td>\n\n<o:p>Word</o:p> text")
    not_contains(cleaned, "<td")
    not_contains(cleaned, "o:p")
    contains(cleaned, "Cell")
    contains(cleaned, "Word")
end)

Runner.test("cleanContent strips uppercase script elements", function()
    local cleaned = Scraper.cleanContent("Before<SCRIPT>alert(1)</SCRIPT>After")
    eq(cleaned, "<p>BeforeAfter</p>")
end)

Runner.test("cleanContent drops a closing anchor left by a rejected link", function()
    local cleaned = Scraper.cleanContent('A <a href="javascript:evil()">bad</a> link.')
    eq(cleaned, "<p>A bad link.</p>")
end)

Runner.test("cleanContent wraps a div-only chunk instead of dropping it", function()
    local cleaned = Scraper.cleanContent("<div>One</div>\n\nTwo")
    eq(cleaned, "<p>One</p>\n<p>Two</p>")
end)

Runner.test("cleanContent turns page break markers into hr", function()
    local cleaned = Scraper.cleanContent("One\n\n&@&\n\nTwo")
    contains(cleaned, "<hr/>")
    contains(cleaned, "<p>One</p>")
    contains(cleaned, "<p>Two</p>")
end)

Runner.test("cleanContent does not treat stray < as markup", function()
    local cleaned = Scraper.cleanContent([[I <3 you" and smiled.]])
    eq(cleaned, [[<p>I &lt;3 you" and smiled.</p>]])

    local comparison = Scraper.cleanContent("a < b and c > d")
    eq(comparison, "<p>a &lt; b and c &gt; d</p>")

    local tight = Scraper.cleanContent("a <b and c > d")
    eq(tight, "<p>a &lt;b and c &gt; d</p>")
end)

Runner.test("cleanContent keeps entities and escapes stray ampersands", function()
    local cleaned = Scraper.cleanContent("Tom & Jerry &amp; friends")
    eq(cleaned, "<p>Tom &amp; Jerry &amp; friends</p>")
end)

Runner.test("cleanContent rejects empty content", function()
    local cleaned, err = Scraper.cleanContent("   \n\n  ")
    eq(cleaned, nil)
    eq(err, "The story page did not contain any readable text.")
    local cleaned2 = Scraper.cleanContent(nil)
    eq(cleaned2, nil)
end)

Runner.test("parseStoryURL accepts URLs and bare slugs", function()
    local slug, url = Scraper.parseStoryURL("https://www.literotica.com/s/three-page-story?page=2")
    eq(slug, "three-page-story")
    eq(url, "https://www.literotica.com/s/three-page-story")

    local slug2, url2 = Scraper.parseStoryURL("  three_page-story  ")
    eq(slug2, "three_page-story")
    eq(url2, "https://www.literotica.com/s/three_page-story")
end)

Runner.test("parseStoryURL rejects other hosts and bad slugs", function()
    local slug, err = Scraper.parseStoryURL("https://example.com/s/story")
    eq(slug, nil)
    contains(err, "Only URLs from literotica.com")

    local slug2, err2 = Scraper.parseStoryURL("https://www.literotica.com/s/bad slug")
    eq(slug2, nil)
    contains(err2, "unsupported story name")

    local slug3, err3 = Scraper.parseStoryURL("")
    eq(slug3, nil)
    eq(err3, "Enter a Literotica story URL.")
end)

return true
