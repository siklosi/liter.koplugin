-- In-memory settings, but a file that exists is read once (that is how the
-- plugin finds settings written by an older version).  Nothing is written to
-- disk, so tests stay independent of each other.
local LuaSettings = {}

LuaSettings.__index = LuaSettings

function LuaSettings:open(path)
    local instance = { path = path, values = {} }
    setmetatable(instance, self)
    local chunk = loadfile(path)
    if chunk then
        local loaded, data = pcall(chunk)
        if loaded and type(data) == "table" then
            instance.values = data
        end
    end
    return instance
end

function LuaSettings:readSetting(key)
    return self.values[key]
end

function LuaSettings:saveSetting(key, value)
    self.values[key] = value
end

function LuaSettings:delSetting(key)
    self.values[key] = nil
end

function LuaSettings:flush()
end

return LuaSettings
