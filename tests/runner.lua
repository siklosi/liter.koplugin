-- Tiny test framework + shared helpers.
local Runner = {}

local failures = 0
local total = 0
local current = nil

function Runner.fixture(name)
    local file = assert(io.open("tests/fixtures/" .. name, "rb"))
    local body = file:read("*a")
    file:close()
    return body
end

function Runner.decodeParams(url)
    local encoded = url and url:match("[?&]params=([^&]+)$")
    if not encoded then
        return nil
    end
    encoded = encoded:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end)
    return require("json").decode(encoded)
end

function Runner.eq(actual, expected, message)
    total = total + 1
    if actual ~= expected then
        failures = failures + 1
        io.write(string.format("  FAIL %s: expected %s, got %s\n",
            current, tostring(expected), tostring(actual)))
        return false
    end
    return true
end

function Runner.ok(value, message)
    return Runner.eq(value and true or false, true, message)
end

function Runner.contains(haystack, needle)
    total = total + 1
    if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
        failures = failures + 1
        io.write(string.format("  FAIL %s: %q does not contain %q\n",
            current, tostring(haystack), tostring(needle)))
        return false
    end
    return true
end

function Runner.not_contains(haystack, needle)
    total = total + 1
    if type(haystack) == "string" and haystack:find(needle, 1, true) then
        failures = failures + 1
        io.write(string.format("  FAIL %s: %q should not contain %q\n",
            current, tostring(haystack), tostring(needle)))
        return false
    end
    return true
end

function Runner.test(name, fn)
    current = name
    local ok, err = pcall(fn)
    if not ok then
        failures = failures + 1
        io.write(string.format("  ERROR %s: %s\n", name, tostring(err)))
    end
end

function Runner.summary()
    io.write(string.format("\n%d assertion(s), %d failure(s)\n", total, failures))
    return failures == 0
end

function Runner.reset()
    total = 0
    failures = 0
    current = nil
end

function Runner.run()
    Runner.reset()
    local suites = {
        "spec_liter",
        "spec_scraper",
        "spec_document",
        "spec_library",
        "spec_series",
        "spec_main",
        "spec_series_flow",
    }
    for _, name in ipairs(suites) do
        local ok, err = pcall(require, name)
        if not ok then
            failures = failures + 1
            io.write(string.format("cannot load %s: %s\n", name, tostring(err)))
        end
    end
    local success = Runner.summary()
    os.exit(success and 0 or 1)
end

return Runner
