# Architecture

A KOReader plugin that browses Literotica's public JSON API, saves each story as
one HTML file and opens it in the reader.

## Files

| File | What it is |
| --- | --- |
| `main.lua` | The plugin: menu entries, feeds, the story list, download and cache handling, series prompts, gesture actions. |
| `liter.lua` | API client. No KOReader UI dependencies; everything that talks to the site lives here. |
| `scraper.lua` | Content helpers: `cleanContent` turns the API's `pageText` into a small whitelisted HTML subset, `parseStoryURL` reads a pasted URL. |
| `liter_document.lua` | Renders one story into a single HTML document (title, author, description, body, source link), file naming and the atomic write. |
| `liter_library.lua` | The cache index: entries from stories, lookups, sorting, pruning, series grouping, "no next chapter" memory. Pure functions; `main.lua` persists the table. |
| `liter_series.lua` | Recognises chapter titles (`Foo Ch. 04`, `Pt. 2`, `3/4`, ...), builds series keys and guesses the next slug. Pure functions. |

Settings live in `settings/liter.lua` (KOReader's settings directory). Keys:
`cache` (the index), browsing filters `min_words`, `hide_eink_categories`,
`hide_saved`, `min_rating`, list display `show_author`, `show_rating`,
`show_words`, `page_size`, series `series_mode`, `series_folders`,
`offer_next_chapter`, `auto_series_download`, `start_from_first`. All of them are
edited from one **Settings** submenu (`settingsItems()` in `main.lua`); a
one-time migration copies them from the older `literotica.lua` file.

Stories are saved as `<home>/books/stories/<Title> - <id>.html`, or inside
`<home>/books/stories/<series>/` when the reader asked for a series folder.

## API

All requests go to `https://literotica.com/api/3/` with a normal User-Agent and
`?params=<url-encoded JSON>`.

| Purpose | Endpoint |
| --- | --- |
| New stories | `stories/new` (`page`, `pageSize`) |
| Top rated / most read / most comments | `stories/toprated`, `stories/mostread`, `stories/topcommentednew` (`page`, `period`, `category`) |
| Story search | `search/stories` (`query`, `page`, `sort`) |
| Tag names to ids | `tagsportal/by-name` (`tags`: array of names) |
| Stories by tag | `tagsportal/stories` (`tags`: array of ids, `page`, `pageSize`, `period`, `periodCheck`) |
| Most used tags | `tagsportal/top` (`limit`, `category`, `period`, `language`) |
| Random story | `tagsportal/single_submission/random` (`limit`) |
| One author's works | `users/<name>/series_and_works` (`page`, `pageSize`, `listType=expanded`, `sort`) |
| Story text | `stories/<slug>` (`contentPage`), `meta.pages_count` says how many pages |

Requests retry once on 429/5xx/incomplete responses, honour a numeric
`Retry-After` (capped at 10 s) and are not retried on other 4xx.

Feed submissions and story details carry `tags`, `description`, `rate_all`,
`rate_count`, `words_count`; only the story detail carries `series`
(`meta.title` plus `meta.order`, the chapter ids in order).

## Flow

- `openFeed(kind, opts)` → `NetworkMgr:runWhenOnline` → `Trapper:wrap` →
  `loadFeed` (runs the HTTP work in a cancellable subprocess) → `showStoryList`.
- `loadFeed` filters by the minimum word count and the hidden e-ink categories,
  skipping pages that end up empty (up to `MAX_EMPTY_PAGES`).
- `showStoryList` builds the item table and shows a `Menu` (the file browser's
  widget): title bar with the feed name and story count, back arrow, rows with
  the title/author on the left and the rating/word count on the right, a `●` for
  stories already on the device, long-press for the details popup.
- Feed pages are kept in `self.feed_cache` (bounded), so the back arrow and
  "◄ Previous page" do not refetch a list.
- Opening a story: cached file → `ReaderUI:showReader`; otherwise
  `downloadAndOpen` fetches page 1 in a subprocess, asks about the series folder,
  fetches the remaining pages, writes the file and updates the index.
- Every window the plugin shows (messages, the details pop-up, dialogs, the
  end-of-chapter prompt) is tracked; the reader instance closes them from
  `onCloseDocument`, so none of them can outlive the story and end up on top of
  KOReader's own dialogs. Lists and dialogs also consume Back themselves.

## Tests

`tests/run.lua` runs the suite with plain Lua 5.1 (no KOReader): `tests/stubs/`
replaces the KOReader modules the plugin uses, `tests/fixtures/` holds recorded
API responses. Run it with `lua5.1 tests/run.lua` from the plugin directory.
`luacheck .` lints the same tree; CI runs both on every push.
