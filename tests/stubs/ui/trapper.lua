local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")

local Trapper = {}

Trapper.current_widget = nil

function Trapper:wrap(func)
    local ok, err = pcall(func)
    if not ok then
        error(err)
    end
    return ok, err
end

function Trapper:info(text)
    local widget = InfoMessage:new{ text = text }
    self.current_widget = widget
    UIManager:show(widget)
end

-- Trapper:confirm(text, cancel_text, ok_text) blocks for the user's answer.  The
-- stub answers from confirm_answers (first in, first out; default: yes) and logs
-- every question in confirmations.
Trapper.confirm_answers = {}
Trapper.confirmations = {}

-- Questions whose text contains one of these strings are answered "no"
-- without being logged (lets older specs ignore newer prompts).
Trapper.auto_decline = {}

function Trapper:confirm(text, cancel_text, ok_text)
    for _, pattern in ipairs(self.auto_decline) do
        if text:find(pattern, 1, true) then
            return false
        end
    end
    table.insert(self.confirmations, { text = text, cancel_text = cancel_text, ok_text = ok_text })
    local answer = table.remove(self.confirm_answers, 1)
    if answer == nil then
        return true
    end
    return answer
end

function Trapper:clear()
    if self.current_widget then
        UIManager:close(self.current_widget)
        self.current_widget = nil
    end
end

function Trapper:dismissableRunInSubprocess(task)
    return true, task()
end

return Trapper
