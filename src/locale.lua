local _, ns = ...

-- Strings fall back to their English key. A translation only fills in
-- ns.L["English text"] = "translated text".
ns.L = setmetatable({}, { __index = function(_, key) return key end })
