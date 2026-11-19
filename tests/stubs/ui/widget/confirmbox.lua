local ConfirmBox = {}

ConfirmBox.__index = ConfirmBox

function ConfirmBox:new(input)
    local instance = input or {}
    setmetatable(instance, self)
    return instance
end

return ConfirmBox
