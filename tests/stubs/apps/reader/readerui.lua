local ReaderUI = {}

ReaderUI.opened = {}

ReaderUI.__index = ReaderUI

function ReaderUI:showReader(path)
    table.insert(self.opened, path)
end

function ReaderUI:switchDocument(path)
    table.insert(self.opened, path)
end

function ReaderUI:reset()
    self.opened = {}
end

return ReaderUI
