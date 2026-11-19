-- Minimal ReadCollection stub: records removed paths for assertions.
local ReadCollection = { removed = {} }

function ReadCollection:removeItem(path)
    self.removed[#self.removed + 1] = path
end

return ReadCollection
