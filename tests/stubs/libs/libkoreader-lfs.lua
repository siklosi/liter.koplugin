-- Test-only lfs replacement backed by the real filesystem.
local lfs = {}

local function probeDirectory(path)
    local handle = io.open(path .. "/.__lfs_probe", "wb")
    if handle then
        handle:close()
        os.remove(path .. "/.__lfs_probe")
        return true
    end
    return false
end

local function fileSize(path)
    local handle = io.open(path, "rb")
    if not handle then
        return nil
    end
    local size = handle:seek("end")
    handle:close()
    return size
end

function lfs.attributes(path, attribute)
    if type(path) ~= "string" then
        return nil
    end
    local file = io.open(path, "rb")
    if file then
        -- On Linux io.open succeeds on a directory too; reading it fails.
        local _, read_error = file:read(1)
        file:close()
        if not read_error then
            local info = { mode = "file", size = fileSize(path) or 0 }
            if attribute then
                return info[attribute]
            end
            return info
        end
    end
    if probeDirectory(path) then
        local info = { mode = "directory" }
        if attribute then
            return info[attribute]
        end
        return info
    end
    return nil
end

local is_windows = package.config:sub(1, 1) == "\\"

local function succeeded(status)
    -- Lua 5.1 returns the exit code, 5.2+ returns true/nil.
    return status == 0 or status == true
end

function lfs.mkdir(path)
    if is_windows then
        local native = path:gsub("/", "\\")
        return succeeded(os.execute('mkdir "' .. native .. '" 2>nul'))
    end
    return succeeded(os.execute('mkdir "' .. path .. '" 2>/dev/null'))
end

function lfs.rmdir(path)
    -- Like the real lfs.rmdir: only succeeds on an empty directory.
    if is_windows then
        local native = path:gsub("/", "\\")
        return succeeded(os.execute('rmdir "' .. native .. '" 2>nul'))
    end
    return succeeded(os.execute('rmdir "' .. path .. '" 2>/dev/null'))
end

function lfs.currentdir()
    return "."
end

return lfs
