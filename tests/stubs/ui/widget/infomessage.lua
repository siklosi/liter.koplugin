local InfoMessage = {}

InfoMessage.__index = InfoMessage

function InfoMessage:new(input)
    local instance = input or {}
    instance.is_infomessage = true
    setmetatable(instance, self)
    return instance
end

return InfoMessage
