local utils = require("scope.utils")
local M = {}

-- Validate every group before creating even the first buffer. This includes
-- groups whose tabs the session manager did not recreate.
local function decode_state(state)
    local scope_state = vim.json.decode(state)
    assert(type(scope_state) == "table" and vim.islist(scope_state.cache), "Scope: expected a list of tabs")
    for _, names in ipairs(scope_state.cache) do
        utils.validate_buffer_names(names)
    end
    return scope_state
end

local function resolve_groups(tabs, groups)
    local cache = {}
    for i, tab in ipairs(tabs) do
        if groups[i] then
            cache[tab] = utils.get_buffer_ids(groups[i])
        end
    end
    return cache
end

---Restore named buffers after the session manager has recreated the tab layout.
---@param state string JSON produced by serialize_state().
---@return boolean applied False if a newer restore or tab change superseded this one.
function M.deserialize_state(state)
    local saved = decode_state(state)
    local core = require("scope.core")
    local tabs = vim.api.nvim_list_tabpages()
    local active = vim.api.nvim_get_current_tabpage()
    local previous = core.cache
    local cache = resolve_groups(tabs, saved.cache)

    -- bufadd() can run BufNew handlers. A nested restore publishes its own
    -- cache, and a tab move changes the meaning of the saved positions.
    local function still_current(expected)
        return core.cache == expected and vim.api.nvim_get_current_tabpage() == active
    end
    if not still_current(previous) or not vim.deep_equal(tabs, vim.api.nvim_list_tabpages()) then
        return false
    end

    -- Keep retained buffers listed. Flipping their flags would fire a spurious
    -- BufDelete/BufAdd pair for every open file on an otherwise identical load.
    local retained = {}
    for _, buf in ipairs(cache[active] or {}) do
        retained[buf] = true
    end
    for _, buf in ipairs(utils.get_valid_buffers()) do
        if not retained[buf] and vim.api.nvim_buf_is_valid(buf) then
            vim.bo[buf].buflisted = false
            -- BufDelete can synchronously load a different session.
            if not still_current(previous) then
                return false
            end
        end
    end
    if not vim.deep_equal(tabs, vim.api.nvim_list_tabpages()) then
        return false
    end
    core.cache = cache
    core.last_tab = tabs[saved.last_tab] or active
    core.on_tab_enter()
    return still_current(cache)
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
    local state = vim.g.ScopeState
    if state ~= nil then
        M.deserialize_state(state)
    end
end

---Store the current tab's position for :mksession, which persists ScopeState with 'globals'.
function M.save_state()
    vim.g.ScopeState = M.serialize_state(vim.api.nvim_get_current_tabpage())
end

return M
