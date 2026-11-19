-- Minimal LuaSocket stub for offline plugin tests.
local socket = {}

function socket.skip(count, ...)
    return select(count + 1, ...)
end

function socket.sleep(_)
end

return socket
