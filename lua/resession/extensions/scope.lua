local session = require("scope.session")

local M = {}

---Resession stores this extension payload alongside its layout. Native sessions use g:ScopeState.
---@return {state: string}
M.on_save = function()
    return { state = session.serialize_state() }
end

---Resession calls this after rebuilding the tabs, so saved positions can resolve to new handles.
---@param data {state: string}
M.on_load = function(data)
    session.deserialize_state(data.state)
end

return M
