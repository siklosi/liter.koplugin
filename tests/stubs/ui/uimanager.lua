local UIManager = {}

UIManager.shown = {}

function UIManager:show(widget)
    table.insert(self.shown, widget)
end

function UIManager:close(widget)
    for index = #self.shown, 1, -1 do
        if self.shown[index] == widget then
            table.remove(self.shown, index)
            return
        end
    end
end

function UIManager:nextTick(callback)
    callback()
end

function UIManager:scheduleIn(_, callback)
    callback()
end

function UIManager:unschedule()
end

function UIManager:forceRePaint()
end

function UIManager:setDirty()
end

function UIManager:yieldToEPDC()
end

function UIManager:reset()
    self.shown = {}
end

return UIManager
