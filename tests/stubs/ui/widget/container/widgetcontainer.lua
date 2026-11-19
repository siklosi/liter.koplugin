local WidgetContainer = {}

WidgetContainer.__index = WidgetContainer

function WidgetContainer:extend(fields)
    fields = fields or {}
    fields.__index = fields
    return setmetatable(fields, { __index = WidgetContainer })
end

function WidgetContainer:new(input)
    local instance = input or {}
    setmetatable(instance, { __index = self })
    if instance.init then
        instance:init()
    end
    return instance
end

function WidgetContainer:init()
end

return WidgetContainer
