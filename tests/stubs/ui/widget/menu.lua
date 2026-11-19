-- Mirrors the parts of ui/widget/menu.lua the plugin relies on: items live in
-- item_table, the title bar carries title/subtitle/left icon, an item's callback
-- runs on tap (unless select_enabled is false) and onMenuHold is overridable per
-- instance.  The real widget also paginates and paints; tests do not need that.
local Menu = {}

Menu.__index = Menu

function Menu:new(input)
    local instance = input or {}
    setmetatable(instance, self)
    return instance
end

function Menu:onMenuSelect(item)
    if item.select_enabled == false then
        return true
    end
    if item.callback then
        item.callback()
    end
    if self.close_callback then
        self.close_callback()
    end
    return true
end

function Menu:onMenuHold(_item)
    return true
end

function Menu:onLeftButtonTap()
    return true
end

function Menu:onClose()
    return self:onCloseAllMenus()
end

function Menu:onCloseAllMenus()
    if self.close_callback then
        self.close_callback()
    end
    return true
end

return Menu
