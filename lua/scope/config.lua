---@class scope.Hooks
---@field pre_tab_enter? fun()
---@field post_tab_enter? fun()
---@field pre_tab_leave? fun()
---@field post_tab_leave? fun()
---@field pre_tab_close? fun()
---@field post_tab_close? fun()

---@class scope.Config
---@field restore_state? boolean Apply g:ScopeState on SessionLoadPost (default false).
---@field hooks? scope.Hooks Callbacks around Scope's enter, leave and close handlers.

local config = {
    restore_state = false,
    hooks = {
        pre_tab_enter = nil,
        post_tab_enter = nil,
        pre_tab_leave = nil,
        post_tab_leave = nil,
        pre_tab_close = nil,
        post_tab_close = nil,
    },
}

---Apply top-level options to the table shared by the command and event handlers.
---Supplying hooks replaces the previous hook table. Omitted top-level options keep their values.
---@param overrides? scope.Config
function config.setup(overrides)
    for k, v in pairs(overrides or {}) do
        config[k] = v
    end
end

return config
