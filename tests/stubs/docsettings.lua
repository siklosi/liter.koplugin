-- Minimal DocSettings stub: records purge calls for assertions.
local DocSettings = { purged = {} }

function DocSettings:open(path)
    return {
        purge = function()
            DocSettings.purged[#DocSettings.purged + 1] = path
        end,
    }
end

return DocSettings
