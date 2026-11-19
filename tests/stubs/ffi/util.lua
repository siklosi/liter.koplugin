local util = {}

function util.template(text, ...)
    local values = { ... }
    if #values == 1 and type(values[1]) == "table" then
        values = values[1]
    end
    return (tostring(text):gsub("%%(%d)", function(index)
        return tostring(values[tonumber(index)] or "")
    end))
end

return util
