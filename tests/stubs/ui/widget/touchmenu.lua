-- Mirrors the real widget: a tab entry IS the item table (text/icon are named
-- keys, items are the array part).  See TouchMenu:switchMenuTab().
local TouchMenu = {}

TouchMenu.__index = TouchMenu

function TouchMenu:new(input)
    local instance = input or {}
    setmetatable(instance, self)
    if instance.tab_item_table and instance.tab_item_table[1] then
        instance.item_table = instance.tab_item_table[1]
    end
    return instance
end

function TouchMenu:closeMenu()
    if self.close_callback then
        self.close_callback()
    end
end

return TouchMenu
