-- Public views use stable handles, never the display positions stored in a session.
local api = vim.api
local core = require("scope.core")
local utils = require("scope.utils")
local M = {}

---Return a detached list. The active tab's live list can change between events.
---@param tab? integer Current tab if omitted or zero.
---@return integer[]
function M.buffers(tab)
    local active = api.nvim_get_current_tabpage()
    if not tab or tab == 0 or tab == active then
        return utils.get_valid_buffers()
    end
    local group = {}
    if api.nvim_tabpage_is_valid(tab) then
        for _, buf in ipairs(core.cache[tab] or {}) do
            if api.nvim_buf_is_valid(buf) then
                group[#group + 1] = buf
            end
        end
    end
    return group
end

local function snapshot(buffers)
    local groups = {}
    local active = api.nvim_get_current_tabpage()
    for _, tab in ipairs(api.nvim_list_tabpages()) do
        groups[tab] = tab == active and utils.get_valid_buffers(buffers) or M.buffers(tab)
    end
    return groups
end

---Capture all live tabs without changing visibility or calling tab hooks.
---@return table<integer, integer[]> groups Keyed by tabpage handle.
function M.snapshot()
    return snapshot()
end

-- Index displayed buffers once, coalescing splits of the same file. Each
-- missing owner gets one entry even if another tab already owns this file.
function M.repair(groups, candidates, include)
    local active = api.nvim_get_current_tabpage()
    local visible, owned = {}, {}
    for _, tab in ipairs(api.nvim_list_tabpages()) do
        for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
            if vim.fn.win_gettype(win) ~= "autocmd" then
                local buf = api.nvim_win_get_buf(win)
                visible[buf] = visible[buf] or {}
                visible[buf][tab] = true
            end
        end
        for _, buf in ipairs(groups[tab] or {}) do
            owned[buf] = true
            if visible[buf] then
                visible[buf][tab] = nil
            end
        end
    end
    for _, buf in ipairs(candidates) do
        local missing = visible[buf]
        if (not owned[buf] or (missing and next(missing))) and include(buf) then
            -- Keep a hidden, unclaimed buffer reachable in the active tab.
            for tab in pairs(missing or { [active] = true }) do
                groups[tab] = groups[tab] or {}
                table.insert(groups[tab], buf)
            end
        end
    end
end

---Repair missing membership after a manager restores windows or preserves drafts.
---@param include fun(buf: integer): boolean Pure predicate for recovery candidates.
---@param guard? fun(): boolean Whether the host still owns this operation.
---@return boolean applied
function M.reconcile(include, guard)
    local current = core.guard(guard)
    local buffers = api.nvim_list_bufs()
    local groups = snapshot(buffers)
    local active = api.nvim_get_current_tabpage()
    local first = #groups[active] + 1
    M.repair(groups, buffers, include)
    if not current() then
        return false
    end
    core.publish(groups)
    current = core.guard(guard)
    local _, applied = core.relist_buffers(groups[active], nil, current, first)
    return applied
end

return M
