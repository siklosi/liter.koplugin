local FileManager = {
    instance = nil,
}

FileManager.__index = FileManager

function FileManager:showFiles() end

function FileManager:reinit() end

return FileManager
