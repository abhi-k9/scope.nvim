local utils = require("scope.utils")
local config = require("scope.config")

local M = {}

---Snapshots keyed by live tabpage handle. More than one tab can contain the same buffer.
---For the active tab, 'buflisted' is authoritative until the next snapshot.
---@type table<integer, integer[]>
M.cache = {}
---Handle of the tab captured on TabLeave, initially 0. A window move uses it to find the source tab.
M.last_tab = 0

-- Some :tab commands create a window showing the source file and only then
-- enter their destination. Keep the inherited view provisional for this turn.
local inherited_view
-- A scheduled deletion repair is only valid until the next tab switch or load.
local pending_recovery
local generation = 0
-- A restore can finish between TabLeave and BufEnter. The remaining
-- events still belong to the original switch, not a new buffer visit.
local restored_tab

-- Even a switch away and back, or an incoming session with no metadata,
-- ends the lifetime of deferred work for the previous layout.
function M.invalidate()
    generation = generation + 1
    inherited_view, pending_recovery, restored_tab = nil, nil, nil
end

function M.publish(groups)
    M.invalidate()
    M.cache = groups
    restored_tab = vim.api.nvim_get_current_tabpage()
end

function M.on_buf_leave()
    -- An explicit :buffer immediately after restore must still work, even
    -- before the next event-loop turn. Expire the marker on the real leave.
    restored_tab = nil
end

local function set_listed(buf, value)
    vim.api.nvim_set_option_value("buflisted", value, { buf = buf })
end

-- Scope unlists a buffer *before* BufDelete fires. A native :bdelete
-- fires while the buffer is still listed and may keep its ID. Wiping an
-- unlisted buffer skips BufDelete entirely. Handle that case at BufWipeout.
function M.on_buf_delete(event)
    local listed = vim.fn.buflisted(event.buf) == 1
    if (event.event == "BufDelete") ~= listed then
        return
    end
    for tab, group in pairs(M.cache) do
        if vim.tbl_contains(group, event.buf) then
            -- A close operation may still need its original list and count.
            M.cache[tab] = vim.tbl_filter(function(buf)
                return buf ~= event.buf
            end, group)
        end
    end
end

-- Recheck after operations that may run user callbacks. A restore can
-- replace the entire cache even if the same tab is still active.
function M.guard(extra)
    local cache, active = M.cache, vim.api.nvim_get_current_tabpage()
    local started = generation
    local tabs = vim.api.nvim_list_tabpages()
    return function()
        if
            generation ~= started
            or M.cache ~= cache
            or vim.api.nvim_get_current_tabpage() ~= active
            or (extra and not extra())
        then
            return false
        end
        -- A tab can move without changing the current handle or count.
        -- Compare flat handle arrays after each event, including :tabmove.
        local live = vim.api.nvim_list_tabpages()
        if #live ~= #tabs then
            return false
        end
        for i, tab in ipairs(tabs) do
            if live[i] ~= tab then
                return false
            end
        end
        return true
    end
end

-- A tab can own a hidden buffer even when none of its windows display it.
local function is_cached(buf, exclude_tab)
    for tab, buffers in pairs(M.cache) do
        if tab ~= exclude_tab and vim.tbl_contains(buffers, buf) then
            return true
        end
    end
    return false
end

function M.on_buf_enter()
    -- bufload() reads a hidden file in Neovim's temporary autocmd window.
    -- Treating that BufEnter as a user visit leaks it into the caller's tab.
    if vim.fn.win_gettype() == "autocmd" then
        return
    end
    local buf = vim.api.nvim_get_current_buf()
    local view = inherited_view
    inherited_view = nil
    if view and view.win == vim.api.nvim_get_current_win() and view.buf ~= buf and view.cache == M.cache then
        if vim.api.nvim_buf_is_valid(view.buf) then
            vim.bo[view.buf].buflisted = false
        end
    end
    -- A nested restore may have deliberately assigned this window's file
    -- to another tab. The next genuine visit starts with BufLeave.
    if restored_tab or vim.api.nvim_get_current_buf() ~= buf then
        restored_tab = nil
        return
    end
    if not vim.bo[buf].buflisted and is_cached(buf) then
        vim.bo[buf].buflisted = true
    end
end

function M.on_tab_new_entered()
    local buf = vim.api.nvim_get_current_buf()
    local tab = vim.api.nvim_get_current_tabpage()
    local source = M.cache[M.last_tab]
    if restored_tab or not source or not vim.tbl_contains(source, buf) then
        return
    end
    -- :tab sb with no argument keeps the current file. :tab sb N, :tab split
    -- file and :tab help replace it in the same window before control returns.
    if not M.cache[tab] and not vim.bo[buf].buflisted then
        local view = { win = vim.api.nvim_get_current_win(), buf = buf, cache = M.cache }
        inherited_view = view
        vim.schedule(function()
            if inherited_view == view then
                inherited_view = nil
            end
        end)
    end
    if vim.fn.buflisted(buf) == 0 then
        set_listed(buf, true)
        if restored_tab or vim.api.nvim_get_current_tabpage() ~= tab or M.cache[M.last_tab] ~= source then
            return
        end
    end
    -- CTRL-W T briefly leaves the new tab before TabNewEntered, giving it a snapshot.
    -- A plain :tab sb normally has no destination snapshot yet and keeps the source membership.
    if not M.cache[tab] then
        return
    end
    -- If another source window still shows the moved buffer, both tabs own it.
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(M.last_tab)) do
        if vim.api.nvim_win_get_buf(win) == buf then
            return
        end
    end
    M.cache[M.last_tab] = vim.tbl_filter(function(buffer)
        return buffer ~= buf
    end, source)
end

---Refresh the active tab's snapshot without running tab hooks or changing visibility.
function M.revalidate()
    local tab = vim.api.nvim_get_current_tabpage()
    M.cache[tab] = utils.get_valid_buffers()
end

-- Only change the difference between the live list and the requested
-- group. A real flag change can synchronously publish a newer session.
function M.unlist_except(group, current, listed)
    local retained = {}
    for _, buf in ipairs(group) do
        retained[buf] = true
    end
    local changed = false
    listed = listed or utils.get_valid_buffers()
    for _, buf in ipairs(listed) do
        if not retained[buf] and vim.fn.buflisted(buf) == 1 then
            set_listed(buf, false)
            changed = true
            if not current() then
                return false
            end
        end
    end
    -- A callback can :bdelete a different, retained file. That leaves its
    -- ID and name intact, so name validation alone would resurrect it.
    if changed then
        for _, buf in ipairs(listed) do
            if retained[buf] and vim.fn.buflisted(buf) == 0 then
                return false
            end
        end
    end
    return true, changed
end

---Relist surviving buffers from a snapshot and return the first one for recovery.
---A wiped buffer loses its ID, but :bdelete can leave a valid ID that must stay unlisted.
---@return integer? first
---@return boolean applied
function M.relist_buffers(buffers, deleted_buf, guard, start)
    local tab = vim.api.nvim_get_current_tabpage()
    local cache = M.cache
    local first
    -- Iterate the original list. A nested :bdelete can replace the group
    -- with a shorter copy while leaving the deleted ID valid. Only consult
    -- that copy on the uncommon path. Deferred close recovery reads a
    -- different, already closed tab's list and excludes its deleted ID.
    for i = start or 1, #buffers do
        local buf = buffers[i]
        local retained = deleted_buf or cache[tab] == buffers or vim.tbl_contains(cache[tab] or {}, buf)
        if retained and buf ~= deleted_buf and vim.api.nvim_buf_is_valid(buf) then
            if vim.fn.buflisted(buf) == 0 then
                set_listed(buf, true)
                -- BufAdd may have started another restore or switched tabs.
                if M.cache ~= cache or vim.api.nvim_get_current_tabpage() ~= tab or (guard and not guard()) then
                    return nil, false
                end
            end
            if not first and vim.fn.buflisted(buf) == 1 then
                first = buf
            end
        end
    end
    return first, true
end

---@param hook? fun()
local function run_hook(hook)
    if hook ~= nil then
        hook()
    end
end

function M.on_tab_enter(event, guard)
    local cache = M.cache
    local tab = vim.api.nvim_get_current_tabpage()
    if event and restored_tab and restored_tab ~= tab then
        -- A restore inside TabLeave listed the *outgoing* tab's new group.
        -- Drop those flags once the destination is known. Its trailing
        -- BufEnter still belongs to the same switch, even if the window
        -- displays a file the restore assigned to a different tab.
        restored_tab = tab
        if not M.unlist_except(cache[tab] or {}, M.guard()) then
            return
        end
    end
    run_hook(config.hooks.pre_tab_enter)
    if cache ~= M.cache or tab ~= vim.api.nvim_get_current_tabpage() or (guard and not guard()) then
        return
    end
    if cache[tab] then
        M.relist_buffers(cache[tab], nil, guard)
    end
    if cache == M.cache and tab == vim.api.nvim_get_current_tabpage() and (not guard or guard()) then
        run_hook(config.hooks.post_tab_enter)
    end
end

---Capture the outgoing tab after its pre-hook, while its buffers are still listed.
function M.on_tab_leave()
    M.invalidate()
    local cache, tab = M.cache, vim.api.nvim_get_current_tabpage()
    run_hook(config.hooks.pre_tab_leave)
    if cache ~= M.cache or tab ~= vim.api.nvim_get_current_tabpage() then
        return
    end
    local buffers = utils.get_valid_buffers()
    M.cache[tab] = buffers
    for _, buf in ipairs(buffers) do
        if vim.api.nvim_buf_is_valid(buf) then
            set_listed(buf, false)
            if cache ~= M.cache or tab ~= vim.api.nvim_get_current_tabpage() then
                return
            end
        end
    end
    M.last_tab = tab
    run_hook(config.hooks.post_tab_leave)
end

-- Run after :bdelete finishes. A normal :tabclose leaves the shared buffer listed.
local function recover_after_delete(tab, shared_buf, buffers)
    if vim.fn.buflisted(shared_buf) == 1 or vim.api.nvim_get_current_tabpage() ~= tab then
        return
    end
    -- Only replace the empty buffer left by deletion. The user may have moved on.
    local replacement = vim.api.nvim_get_current_buf()
    if
        vim.api.nvim_buf_get_name(replacement) ~= ""
        or vim.bo[replacement].buftype ~= ""
        or vim.bo[replacement].modified
    then
        return
    end
    local fallback = M.relist_buffers(buffers, shared_buf)
    if fallback and vim.api.nvim_get_current_buf() == replacement and not vim.bo[replacement].modified then
        local cache = M.cache
        vim.api.nvim_set_current_buf(fallback)
        if cache == M.cache and tab == vim.api.nvim_get_current_tabpage() then
            if vim.api.nvim_buf_is_valid(replacement) and not vim.bo[replacement].modified then
                set_listed(replacement, false)
            end
            M.revalidate()
        end
    end
end

-- A tab close or interrupted restore can leave an edited draft unlisted
-- without a surviving owner. Do not import edits owned by inactive tabs.
function M.recover_edits()
    local tab, cache = vim.api.nvim_get_current_tabpage(), M.cache
    for _, info in ipairs(vim.fn.getbufinfo({ bufmodified = 1 })) do
        local buf = info.bufnr
        if
            vim.fn.buflisted(buf) == 0
            and vim.api.nvim_buf_is_valid(buf)
            and vim.bo[buf].buftype == ""
            and not is_cached(buf, tab)
        then
            set_listed(buf, true)
            if M.cache ~= cache or vim.api.nvim_get_current_tabpage() ~= tab then
                return
            end
        end
    end
end

function M.on_tab_closed()
    if not vim.api.nvim_tabpage_is_valid(M.last_tab) then
        M.last_tab = 0
    end
    run_hook(config.hooks.pre_tab_close)
    local current_buf = vim.api.nvim_get_current_buf()
    local current_tab = vim.api.nvim_get_current_tabpage()
    for tab, buffers in pairs(M.cache) do
        if not vim.api.nvim_tabpage_is_valid(tab) then
            -- :bdelete can close the other tab before it unlists the shared buffer.
            -- Keep the closed tab's snapshot for the deferred check.
            if vim.bo[current_buf].buflisted and vim.tbl_contains(buffers, current_buf) then
                local valid = M.guard()
                pending_recovery = valid
                vim.schedule(function()
                    if pending_recovery == valid and valid() then
                        pending_recovery = nil
                        recover_after_delete(current_tab, current_buf, buffers)
                    end
                end)
            end
            M.cache[tab] = nil
        end
    end
    M.recover_edits()
    run_hook(config.hooks.post_tab_close)
end

function M.print_summary(opts)
    local overview = require("scope.overview")
    if opts and opts.bang then
        overview.open()
    else
        overview.print()
    end
end

-- Replace every view in the source tab so refocusing a split cannot adopt
-- the buffer again. nvim_win_call keeps focus on the invoking window.
local function leave_buffer(tab, buf, replace, keep)
    local valid = M.guard()
    local windows = vim.fn.win_findbuf(buf)
    local views = {}
    for _, win in ipairs(windows) do
        if vim.api.nvim_win_get_tabpage(win) == tab then
            views[#views + 1] = win
        end
    end
    -- A cached owner may have no window. Hiding the final view would destroy
    -- a wipe-on-hide buffer before the destination could use it.
    local policy = vim.bo[buf].bufhidden
    if
        keep
        and #views > 0
        and #views == #windows
        and (policy == "wipe" or policy == "delete" or policy == "unload")
    then
        vim.notify("Scope: cannot hide the last view of a buffer with bufhidden=" .. policy, vim.log.levels.WARN)
        return false
    end
    if replace then
        for _, win in ipairs(views) do
            if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
                vim.api.nvim_win_call(win, function()
                    vim.cmd("hide bprevious")
                end)
                -- The switch itself can wipe the buffer or invoke plugin callbacks.
                if not valid() then
                    return false
                end
                if not vim.api.nvim_buf_is_valid(buf) then
                    M.revalidate()
                    return false
                end
            end
        end
    end
    return true
end

---Close a listed buffer in this tab. Other tabs keep access to the same shared buffer.
---@param opts? {buf?: integer, force?: boolean, ask?: boolean}
function M.close_buffer(opts)
    opts = opts or {}
    local tab = vim.api.nvim_get_current_tabpage()
    local current = vim.api.nvim_get_current_buf()
    local buf = opts.buf or current
    if buf == 0 then
        buf = current
    end
    M.revalidate()
    local buffers = M.cache[tab]
    if not vim.tbl_contains(buffers, buf) then
        return
    end

    if #buffers == 1 and #vim.api.nvim_list_tabpages() == 1 then
        if not opts.ask or vim.fn.confirm("Quit Neovim?", "&Yes\n&No", 2) == 1 then
            vim.cmd(opts.force and "qa!" or "qa")
        end
        return
    end

    local shared = is_cached(buf, tab)
    local valid = M.guard()
    -- Let Neovim reject a non-forced deletion before changing the active window.
    local replace = #buffers > 1 and (shared or opts.force or not vim.bo[buf].modified)
    if not leave_buffer(tab, buf, replace, shared) then
        return
    end
    if not shared then
        vim.api.nvim_buf_delete(buf, { force = opts.force })
    elseif #buffers > 1 then
        vim.bo[buf].buflisted = false
    end
    if not valid() then
        return
    end
    -- Deleting a buffer can itself close the window and tab that displayed it.
    if #buffers == 1 and vim.api.nvim_get_current_tabpage() == tab then
        vim.cmd("tabclose")
    end
    M.revalidate()
end

---Command adapter for :ScopeMoveBuf. Lua callers with a tab handle can call move_buf() directly.
---@param opts {args: string}
function M.move_current_buf(opts)
    if not vim.bo.buflisted then
        return
    end

    local arg = opts.args
    if not tonumber(arg) then
        arg = vim.fn.input("Move buf to: ")
        if arg == "" then
            return
        end
    end

    -- The command accepts the displayed tab number. The cache uses stable tab handles.
    local target = vim.api.nvim_list_tabpages()[tonumber(arg)]
    if not target then
        vim.notify("Invalid target tab", vim.log.levels.ERROR)
        return
    end
    M.move_buf(vim.api.nvim_get_current_buf(), target)
end

---@param bufnr integer Listed buffer in the active tab.
---@param target integer Destination tabpage handle.
function M.move_buf(bufnr, target)
    local source = vim.api.nvim_get_current_tabpage()
    if target == 0 or target == source or not vim.api.nvim_tabpage_is_valid(target) then
        return false
    end
    M.revalidate()
    local listed = M.cache[source]
    if not vim.tbl_contains(listed, bufnr) then
        return false
    end

    -- Keep the last buffer visible in the source tab to preserve its layout.
    if #listed > 1 then
        if not leave_buffer(source, bufnr, true, true) or not vim.api.nvim_tabpage_is_valid(target) then
            return false
        end
        local valid = M.guard()
        set_listed(bufnr, false)
        if not valid() or not vim.api.nvim_buf_is_valid(bufnr) then
            -- If just the destination disappeared, the source still owns the file.
            if
                M.cache[source] == listed
                and vim.api.nvim_get_current_tabpage() == source
                and vim.api.nvim_buf_is_valid(bufnr)
            then
                set_listed(bufnr, true)
            else
                M.recover_edits()
            end
            return false
        end
    end
    M.revalidate()
    return M.add(bufnr, target)
end

---Include an existing buffer without switching windows or removing any owners.
function M.add(buf, tab)
    local active = vim.api.nvim_get_current_tabpage()
    tab = tab and tab ~= 0 and tab or active
    if buf == 0 or not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_tabpage_is_valid(tab) then
        return false
    end
    if tab == active then
        if vim.fn.buflisted(buf) == 0 then
            local valid = M.guard()
            set_listed(buf, true)
            return valid() and vim.fn.buflisted(buf) == 1
        end
    else
        local group = M.cache[tab] or {}
        if not vim.tbl_contains(group, buf) then
            group[#group + 1] = buf
        end
        M.cache[tab] = group
    end
    return true
end

return M
