local CenterContainer = {}

CenterContainer.__index = CenterContainer

function CenterContainer:new(input)
    local instance = input or {}
    setmetatable(instance, self)
    return instance
end

return CenterContainer
