local InputDialog = {}

InputDialog.last = nil

InputDialog.__index = InputDialog

function InputDialog:new(input)
    local instance = input or {}
    setmetatable(instance, self)
    InputDialog.last = instance
    return instance
end

function InputDialog:getInputText()
    return self.input or ""
end

function InputDialog:onShowKeyboard()
end

return InputDialog
