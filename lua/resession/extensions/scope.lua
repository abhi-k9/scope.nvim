local session = require("scope.session")
local M = {}

---Use the same filter as the host so excluded paths stay out of its extension payload.
---@return {state: string}
function M.on_save()
    local filter = require("resession.config").buf_filter
    return { state = session.serialize_state(nil, { filter = filter }) }
end

---@param data {state: string}
function M.on_post_load(data)
    return session.deserialize_state(data.state)
end

-- Older Resession releases invoke on_load after rebuilding the layout.
M.on_load = M.on_post_load

return M
