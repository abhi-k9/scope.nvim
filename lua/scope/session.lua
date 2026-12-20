local utils = require("scope.utils")
local core = require("scope.core")
local membership = require("scope.membership")
local M = {}

-- Validate every group before creating even the first buffer. This includes
-- groups whose tabs the session manager did not recreate.
local function decode_state(state)
    local scope_state = vim.json.decode(state)
    assert(type(scope_state) == "table" and vim.islist(scope_state.cache), "Scope: expected a list of tabs")
    local last = scope_state.last_tab
    assert(last == nil or last == 0 or utils.valid_id(last), "Scope: expected a non-negative tab position")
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
---@return boolean applied False if a callback invalidated the layout, restore or resolved files.
function M.deserialize_state(state, opts)
    opts = opts or {}
    local saved = decode_state(state)
    local tabs = vim.api.nvim_list_tabpages()
    local active = vim.api.nvim_get_current_tabpage()
    local current = core.guard(opts.guard)
    if not current() then
        return false
    end
    -- Reuse the editor's ID list only across pure lookups. A bufadd()
    -- miss may create buffers or trigger a callback that wipes one.
    local buffers = vim.api.nvim_list_bufs()
    local resolve, intact = utils.resolver(function()
        buffers = nil
        return current()
    end, opts.filter, buffers)
    -- BufNew can edit a file before resolution finishes. BufDelete can
    -- interrupt a transfer after unlisting a draft. Protect both stages
    -- so either kind of interruption can rescue otherwise unowned edits.
    local previous, cache = core.cache, {}
    local function apply()
        for i, tab in ipairs(tabs) do
            cache[tab] = resolve(saved.cache[i] or {})
            if not cache[tab] then
                return false
            end
        end
        if not current() or not intact() then
            return false
        end
        preserve_edits(cache)
        local listed = utils.get_valid_buffers(buffers)
        local valid, changed = core.unlist_except(cache[active], current, listed)
        if not valid or not intact(changed) then
            return false
        end
        core.publish(cache)
        core.last_tab = opts.reset_last_tab and 0 or tabs[saved.last_tab] or active
        current = core.guard(opts.guard)
        -- If every listed buffer was retained and the counts match, there
        -- is nothing to add unless a pre-enter hook changes the list.
        local applied, relisted = core.enter(current, not changed and #listed == #cache[active])
        return applied and current() and intact(relisted)
    end
    local ok, applied = pcall(apply)
    -- A newer restore owns its own recovery. Never replay the old groups.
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
    local scope_cache = {}
    membership.each_group(function(group, _, i)
        scope_cache[i] = utils.get_buffer_names(group, opts.filter)
    end)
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
