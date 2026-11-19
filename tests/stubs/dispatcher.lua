-- Records the actions plugins register (gesture / profile actions).
local Dispatcher = {}

Dispatcher.actions = {}

function Dispatcher:registerAction(name, value)
    if self.actions[name] == nil then
        self.actions[name] = value
    end
    return true
end

return Dispatcher
