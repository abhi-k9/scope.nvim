local utils = require("scope.utils")
local M = {}

---Restore named buffers after the session manager has recreated the tab layout.
---Decode and validate the saved lists before resolving names or changing 'buflisted'.
---@param state string JSON produced by serialize_state().
function M.deserialize_state(state)
    local scope_state = vim.json.decode(state)
    local is_list = vim.islist or vim.tbl_islist
    assert(
        type(scope_state) == "table" and type(scope_state.cache) == "table" and is_list(scope_state.cache),
        "Scope: expected a list of tabs"
    )
    for _, names in ipairs(scope_state.cache) do
        assert(type(names) == "table" and is_list(names), "Scope: expected a list of buffer names")
        for _, name in ipairs(names) do
            assert(type(name) == "string", "Scope: expected a buffer name")
        end
    end
    local core = require("scope.core")
    local tabs = vim.api.nvim_list_tabpages()
    local cache = {}
    for i, tab in ipairs(tabs) do
        if scope_state.cache[i] then
            cache[tab] = utils.get_buffer_ids(scope_state.cache[i])
        end
    end
    -- Resolve every group before replacing the live list. on_tab_enter() then
    -- relists the restored current tab and runs its normal enter hooks.
    for _, buf in ipairs(utils.get_valid_buffers()) do
        vim.bo[buf].buflisted = false
    end
    core.cache = cache
    -- A missing or out-of-range saved position falls back to the active tab.
    core.last_tab = tabs[scope_state.last_tab] or vim.api.nvim_get_current_tabpage()
    core.on_tab_enter()
end

---Serialize the scopes in display order. Tab handles only identify tabs in this Neovim process.
---@param last_tab? integer Tab handle to record (defaults to the most recently left tab).
---@return string state JSON with cache[i] holding filenames for tab i and last_tab holding a 1-based position.
function M.serialize_state(last_tab)
    local core = require("scope.core")
    local tabs = vim.api.nvim_list_tabpages()
    core.revalidate()
    local scope_cache = {}
    for i, tab in ipairs(tabs) do
        scope_cache[i] = utils.get_buffer_names(core.cache[tab] or {})
    end
    last_tab = last_tab or core.last_tab
    local state = {
        cache = scope_cache,
        last_tab = vim.api.nvim_tabpage_is_valid(last_tab) and vim.api.nvim_tabpage_get_number(last_tab) or 1,
    }
    return vim.json.encode(state)
end

---Read the global restored by :source. A session with no ScopeState value needs no work here.
function M.load_state()
    if vim.g.ScopeState ~= nil then
        M.deserialize_state(vim.g.ScopeState)
    end
end

---Store the current tab's position for :mksession, which persists ScopeState with 'globals'.
function M.save_state()
    vim.g.ScopeState = M.serialize_state(vim.api.nvim_get_current_tabpage())
end

return M
