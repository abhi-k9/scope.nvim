local utils = require("scope.utils")
local core = require("scope.core")
local membership = require("scope.membership")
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

-- Missing groups cannot describe an unnamed draft. Preserve real edits in
-- memory without adding empty names or changing the portable session format.
local function preserve_edits(groups)
    local edits = {}
    for _, info in ipairs(vim.fn.getbufinfo({ bufmodified = 1 })) do
        edits[#edits + 1] = info.bufnr
    end
    if #edits > 0 then
        membership.repair(groups, edits, function(buf)
            return vim.bo[buf].buftype == ""
        end)
    end
end

---Restore after the session manager has recreated the tab layout.
---@param state string JSON produced by serialize_state().
---@param opts? {filter?: fun(name: string): boolean, guard?: fun(): boolean, reset_last_tab?: boolean}
---@return boolean applied False if a newer restore or tab change superseded this one.
function M.deserialize_state(state, opts)
    opts = opts or {}
    local saved = decode_state(state)
    local tabs = vim.api.nvim_list_tabpages()
    local active = vim.api.nvim_get_current_tabpage()
    local current = core.guard(opts.guard)
    if not current() then
        return false
    end
    local resolve = utils.resolver(current, opts.filter)
    local cache = {}
    for i, tab in ipairs(tabs) do
        cache[tab] = resolve(saved.cache[i] or {})
        if not cache[tab] then
            return false
        end
    end
    if not current() then
        return false
    end
    preserve_edits(cache)

    -- A layout change during BufDelete can interrupt a transfer after
    -- unlisting an edit but before publishing its destination. Only rescue
    -- orphans, never replay an obsolete snapshot over a newer restore.
    local previous = core.cache
    local function apply()
        -- Retained buffers need no BufDelete/BufAdd pair. Each real change
        -- can run an autocmd that loads another session or reorders the tabs.
        local retained = {}
        for _, buf in ipairs(cache[active]) do
            retained[buf] = true
        end
        for _, buf in ipairs(utils.get_valid_buffers()) do
            if not retained[buf] and vim.api.nvim_buf_is_valid(buf) then
                vim.bo[buf].buflisted = false
                if not current() then
                    return false
                end
            end
        end
        core.cache = cache
        core.last_tab = opts.reset_last_tab and 0 or tabs[saved.last_tab] or active
        current = core.guard(opts.guard)
        core.on_tab_enter(nil, current)
        return current()
    end
    local ok, applied = pcall(apply)
    if (not ok or not applied) and (core.cache == previous or core.cache == cache) then
        core.recover_edits()
    end
    if not ok then
        error(applied, 0)
    end
    return applied
end

---Serialize the scopes in display order. Tab handles only identify tabs in this Neovim process.
---@param last_tab? integer Tab handle to record (defaults to the most recently left tab).
---@param opts? {filter?: fun(buf: integer): boolean, reset_last_tab?: boolean}
---@return string state JSON with cache[i] holding filenames for tab i and last_tab holding a 1-based position.
function M.serialize_state(last_tab, opts)
    opts = opts or {}
    local tabs = vim.api.nvim_list_tabpages()
    core.revalidate()
    local scope_cache = {}
    for i, tab in ipairs(tabs) do
        scope_cache[i] = utils.get_buffer_names(core.cache[tab] or {}, opts.filter)
    end
    last_tab = last_tab or core.last_tab
    local state = {
        cache = scope_cache,
        last_tab = opts.reset_last_tab and 0
            or vim.api.nvim_tabpage_is_valid(last_tab) and vim.api.nvim_tabpage_get_number(last_tab)
            or 1,
    }
    return vim.json.encode(state)
end

---Read the global restored by :source. A session with no ScopeState value needs no work here.
function M.load_state()
    local state = vim.g.ScopeState
    if state ~= nil then
        return M.deserialize_state(state, {
            guard = function()
                return vim.g.ScopeState == state
            end,
        })
    end
end

---Store the current tab's position for :mksession, which persists ScopeState with 'globals'.
function M.save_state()
    vim.g.ScopeState = M.serialize_state(vim.api.nvim_get_current_tabpage())
end

return M
