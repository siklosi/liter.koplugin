-- Mirrors ui/widget/spinwidget.lua closely enough to test a plugin's numeric
-- options: the caller builds it, shows it, and its callback receives the widget
-- with the chosen `value`.
local SpinWidget = {}

SpinWidget.__index = SpinWidget

function SpinWidget:new(input)
    local instance = input or {}
    setmetatable(instance, self)
    instance.is_spinwidget = true
    return instance
end

return SpinWidget
