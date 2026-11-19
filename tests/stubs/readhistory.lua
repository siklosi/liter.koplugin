-- Minimal ReadHistory stub: records deleted paths for assertions.
local ReadHistory = { deleted = {} }

function ReadHistory:fileDeleted(path)
    self.deleted[#self.deleted + 1] = path
end

return ReadHistory
