-- Luacheck configuration for running the tests and the linter outside KOReader
-- (CI).  Inside the KOReader tree its own .luacheckrc is used instead.
std = "luajit"
unused_args = false
self = false

globals = {
    "G_reader_settings",
    "G_defaults",
}

ignore = {
    "211/__*", -- unused local whose name starts with __ (deliberate throwaway)
    "231/__",  -- ... assigned but never read
    "631",     -- line length
}
