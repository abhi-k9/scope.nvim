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
    -- A callback can relist an excluded file or :bdelete a retained one.
    -- Both actions can leave the ID and name intact.
    if changed then
        for _, buf in ipairs(listed) do
            if (retained[buf] == true) ~= (vim.fn.buflisted(buf) == 1) then
                return false
            end
        end
    end
    return true, changed
end

---Relist surviving buffers from a snapshot.
---A wiped buffer loses its ID, but :bdelete can leave a valid ID that must stay unlisted.
---@return boolean applied
---@return boolean? changed
function M.relist_buffers(buffers, guard, start, deleted_buf)
    local tab = vim.api.nvim_get_current_tabpage()
    local cache = M.cache
    local changed = false
    -- Iterate the original list. A nested :bdelete can replace the group
    -- with a shorter copy while leaving the deleted ID valid. Only consult
    -- that copy on the uncommon path. Deferred close recovery reads a
    -- different, already closed tab's list and excludes its deleted ID.
    for i = start or 1, #buffers do
        local buf = buffers[i]
        local retained = deleted_buf or cache[tab] == buffers or vim.tbl_contains(cache[tab] or {}, buf)
        if retained and buf ~= deleted_buf and vim.api.nvim_buf_is_valid(buf) and vim.fn.buflisted(buf) == 0 then
            set_listed(buf, true)
            changed = true
            if M.cache ~= cache or vim.api.nvim_get_current_tabpage() ~= tab or (guard and not guard()) then
                return false
            end
        end
    end
    return true, changed
end

-- A broken hook must not interrupt the switch between saving one tab
-- and restoring the next. Include the hook name in the diagnostic.
local function run_hook(name)
    local hook = config.hooks[name]
    if hook then
        local ok, err = pcall(hook)
        if not ok then
            vim.notify(("Scope: %s failed: %s"):format(name, err), vim.log.levels.WARN)
        end
    end
end

-- Session restores also use the enter hooks. Report possible callbacks so
-- the resolver can recheck names only when they might have changed.
function M.enter(guard, already_listed)
    local cache, tab = M.cache, vim.api.nvim_get_current_tabpage()
    local hooks = config.hooks
    run_hook("pre_tab_enter")
    if cache ~= M.cache or tab ~= vim.api.nvim_get_current_tabpage() or (guard and not guard()) then
        return false
    end
    local changed = false
    if cache[tab] and (not already_listed or hooks.pre_tab_enter) then
        local applied, relisted = M.relist_buffers(cache[tab], guard)
        if not applied then
            return false
        end
        changed = relisted
    end
    run_hook("post_tab_enter")
    return true, changed or hooks.pre_tab_enter ~= nil or hooks.post_tab_enter ~= nil
end

function M.on_tab_enter()
    local tab = vim.api.nvim_get_current_tabpage()
    if restored_tab and restored_tab ~= tab then
        -- A restore inside TabLeave listed the *outgoing* tab's new group.
        -- Drop those flags once the destination is known. Its trailing
        -- BufEnter still belongs to the same switch, even if the window
        -- displays a file the restore assigned to a different tab.
        restored_tab = tab
        if not M.unlist_except(M.cache[tab] or {}, M.guard()) then
            return
        end
    end
    M.enter()
end

---Capture the outgoing tab after its pre-hook, while its buffers are still listed.
function M.on_tab_leave()
    M.invalidate()
    local cache, tab = M.cache, vim.api.nvim_get_current_tabpage()
    run_hook("pre_tab_leave")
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
    run_hook("post_tab_leave")
end

local function empty_replacement(buf)
    return vim.api.nvim_buf_is_valid(buf)
        and vim.api.nvim_buf_get_name(buf) == ""
        and vim.bo[buf].buftype == ""
        and not vim.bo[buf].modified
end

-- A normal :tabclose leaves the shared buffer listed. Only replace the
-- empty buffer left by :bdelete if the user has not moved on.
local function recover_after_delete(shared_buf, buffers, valid)
    local replacement = vim.api.nvim_get_current_buf()
    if vim.fn.buflisted(shared_buf) == 1 or not empty_replacement(replacement) then
        return
    end
    if not M.relist_buffers(buffers, valid, 1, shared_buf) then
        return
    end
    if vim.api.nvim_get_current_buf() ~= replacement or not empty_replacement(replacement) or vim.wo.winfixbuf then
        return
    end
    -- A later BufAdd can wipe or delete an earlier candidate.
    for _, buf in ipairs(buffers) do
        if buf ~= shared_buf and vim.fn.buflisted(buf) == 1 then
            vim.api.nvim_set_current_buf(buf)
            if valid() and vim.api.nvim_get_current_buf() == buf and empty_replacement(replacement) then
                set_listed(replacement, false)
            end
            if valid() then
                M.revalidate()
            end
            return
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
    run_hook("pre_tab_close")
    local current_buf = vim.api.nvim_get_current_buf()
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
                        recover_after_delete(current_buf, buffers, valid)
                    end
                end)
            end
            M.cache[tab] = nil
        end
    end
    M.recover_edits()
    run_hook("post_tab_close")
end

-- Replace every view in the source tab so refocusing a split cannot adopt
-- the buffer again. nvim_win_call keeps focus on the invoking window.
local function leave_buffer(tab, buf, replace, keep, valid)
    local windows = vim.fn.win_findbuf(buf)
    local views = {}
    for _, win in ipairs(windows) do
        if vim.api.nvim_win_get_tabpage(win) == tab then
            if replace and vim.wo[win].winfixbuf then
                vim.notify("Scope: cannot replace a buffer in a window with winfixbuf", vim.log.levels.WARN)
                return false
            end
            views[#views + 1] = win
        end
    end
    -- A cached owner may have no window. Hiding the final view would destroy
    -- a wipe-on-hide buffer before the destination could use it.
    local policy = vim.bo[buf].bufhidden
    if keep and #views > 0 and #views == #windows and utils.destructive_hide(policy) then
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
    vim.validate("options", opts, "table", true)
    opts = opts or {}
    vim.validate("buf", opts.buf, "number", true)
    vim.validate("ask", opts.ask, "boolean", true)
    vim.validate("force", opts.force, "boolean", true)
    local tab = vim.api.nvim_get_current_tabpage()
    local buf = opts.buf
    if not buf or buf == 0 then
        buf = vim.api.nvim_get_current_buf()
    end
    if not utils.valid_id(buf) or vim.fn.buflisted(buf) == 0 then
        return
    end
    M.revalidate()
    local buffers = M.cache[tab]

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
    if not leave_buffer(tab, buf, replace, shared, valid) then
        return
    end
    -- Switching views can run BufEnter hooks that share the file with a
    -- new owner. Never delete a buffer on the basis of the old membership.
    if not shared and not is_cached(buf, tab) then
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

---@param bufnr integer Listed buffer in the active tab.
---@param target integer Destination tabpage handle.
function M.move_buf(bufnr, target)
    local source = vim.api.nvim_get_current_tabpage()
    if not utils.valid_id(target) or target == source or not vim.api.nvim_tabpage_is_valid(target) then
        return false
    end
    if not utils.valid_id(bufnr) or vim.fn.buflisted(bufnr) == 0 then
        return false
    end
    M.revalidate()
    local listed = M.cache[source]

    -- Keep the last buffer visible in the source tab to preserve its layout.
    if #listed > 1 then
        local valid = M.guard()
        if not leave_buffer(source, bufnr, true, true, valid) or vim.fn.buflisted(bufnr) == 0 then
            return false
        end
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
        if vim.fn.buflisted(bufnr) == 1 then
            return false
        end
        M.revalidate()
    end
    return M.add(bufnr, target)
end

---Include an existing buffer without switching windows or removing any owners.
function M.add(buf, tab)
    local active = vim.api.nvim_get_current_tabpage()
    if tab == nil or tab == 0 then
        tab = active
    end
    if
        not utils.valid_id(buf)
        or not utils.valid_id(tab)
        or not vim.api.nvim_buf_is_valid(buf)
        or not vim.api.nvim_tabpage_is_valid(tab)
    then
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
