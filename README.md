# Liter — a Literotica browser for KOReader

Browse Literotica's public feeds from KOReader and read the stories on your
e-reader. Each story is saved as a single HTML file in `books/stories/`, so it
opens instantly the next time and shows up in KOReader's own history.

Unofficial plugin: not made by or affiliated with the site.

![Story list](docs/screenshot-list.png)

## Features

- **Feeds** — New stories, Top rated, Most read and Most comments, per week,
  month, year or all time, and per category.
- **Tags** — browse the most used tags, or search by one or several tags
  (`slow burn, romance`).
- **Search** — free-text story search with a choice of sort order, and
  **Surprise me** for a random story.
- **Story lists** — rating and word count, a ● for stories already on the device,
  and a long-press pop-up with the description and the tags. From there:
  *More by this author* and *More like “tag”*.
- **Series** — chapters are recognised (`Ch. 04`, `Pt. 2`, `3/4`, …), can be saved
  in a folder of their own, and the whole series can be downloaded at once.
  *Next chapter* / *Previous chapter* are also available as gestures.
- **Cache** — cached stories list, offline search, continue reading, clear cache.
- **Settings** — filters, list display, series behaviour and cache in one place.

![Settings](docs/screenshot-settings.png)

## Installation

1. Download the latest **release** (or the repository) and copy the
   `liter.koplugin` folder into KOReader's `plugins` directory:
   - Kindle: `koreader/plugins/`
   - Android: `.../koreader/plugins/`
2. Restart KOReader.
3. Open **Tools → Liter**.

Only `_meta.lua` and the Lua files are needed on the device: `tests/` and `docs/`
are for development, and the release archive leaves them out.

Reading position, highlights and history are handled by KOReader itself; the
plugin only adds the menu and the downloads.

## Settings

Everything lives under **Tools → Liter → Settings**:

- **Browsing** — minimum words, hide Audio/Illustrated/Non-English categories,
  hide stories already saved, minimum rating.
- **List** — show the author, the rating and the word count; how many stories one
  request brings back.
- **Series** — ask/always/never for series folders, offer the next chapter at the
  end, and pre-answer the *download the whole series* and *start from the first
  chapter* questions.
- **Cache** — how many stories are saved and how much space they take, clear
  cache, forget series folder choices.

## Notes

- Stories come from the site's public JSON API. The plugin does not sign in, and
  no account is needed; if the site changes that API, the plugin may need an
  update.
- The plugin is for adult content — the material it shows is not work-safe.
- Everything stays on the device: stories are saved under KOReader's home folder
  and nothing is uploaded.

## Development

The plugin has an offline test suite and is linted with luacheck:

```sh
lua5.1 tests/run.lua
luacheck .
```

`docs/ARCHITECTURE.md` describes the modules and the data flow. CI runs both on
every push.

## License

AGPL-3.0, the same license as KOReader. See [LICENSE](LICENSE).

Source: <https://github.com/siklosi/liter.koplugin>
