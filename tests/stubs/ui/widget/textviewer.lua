-- Mirrors the scrollable text popup (ui/widget/textviewer.lua): tests only need
-- to read back the title and the text that was shown, and to close it.
local UIManager = require("ui/uimanager")

local TextViewer = {}

TextViewer.__index = TextViewer

function TextViewer:new(input)
    local instance = input or {}
    setmetatable(instance, self)
    instance.is_textviewer = true
    return instance
end

function TextViewer:onClose()
    UIManager:close(self)
    if self.close_callback then
        self.close_callback()
    end
    return true
end

return TextViewer
