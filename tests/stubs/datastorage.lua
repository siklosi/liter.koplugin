local DataStorage = {}

function DataStorage:getSettingsDir()
    return "tests/tmp/settings"
end

function DataStorage:getDataDir()
    return "tests/tmp/data"
end

return DataStorage
