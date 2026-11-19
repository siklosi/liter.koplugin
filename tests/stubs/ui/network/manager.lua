local NetworkMgr = {}

function NetworkMgr:isOnline()
    return true
end

function NetworkMgr:runWhenOnline(callback)
    callback()
end

return NetworkMgr
