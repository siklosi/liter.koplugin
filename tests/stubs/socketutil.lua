local socketutil = {}

function socketutil:set_timeout(_)
end

function socketutil:reset_timeout()
end

function socketutil.table_sink(t)
    t = t or {}
    return function(chunk)
        if chunk then
            table.insert(t, chunk)
        end
        return 1
    end, t
end

return socketutil
