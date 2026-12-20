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
    ---@type scope.Hooks
    hooks = {},
}

---Apply top-level options to the table shared by the command and event handlers.
---Supplying hooks replaces the previous hook table. Omitted top-level options keep their values.
---@param overrides? scope.Config
function config.setup(overrides)
    if overrides == nil then
        return
    end
    vim.validate("options", overrides, "table")
    vim.validate("restore_state", overrides.restore_state, "boolean", true)
    vim.validate("hooks", overrides.hooks, "table", true)
    if overrides.hooks then
        for name, hook in pairs(overrides.hooks) do
            vim.validate("hooks." .. name, hook, "function")
        end
        config.hooks = overrides.hooks
    end
    if overrides.restore_state ~= nil then
        config.restore_state = overrides.restore_state
    end
end

return config
