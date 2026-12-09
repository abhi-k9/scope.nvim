local utils = require("scope.utils")
local config = require("scope.config")

local M = {}

---Snapshots keyed by live tabpage handle. More than one tab can contain the same buffer.
---For the active tab, 'buflisted' is authoritative until the next snapshot.
---@type table<integer, integer[]>
M.cache = {}
---Handle of the tab captured on TabLeave, initially 0. A window move uses it to find the source tab.
M.last_tab = 0

function M.on_buf_enter()
    local buf = vim.api.nvim_get_current_buf()
    if vim.bo[buf].buflisted then
        return
    end
    -- Opening a scoped buffer by number makes it part of this tab as well.
    for _, buffers in pairs(M.cache) do
        if vim.tbl_contains(buffers, buf) then
            vim.bo[buf].buflisted = true
            return
        end
    end
end

function M.on_tab_new_entered()
    local buf = vim.api.nvim_get_current_buf()
    vim.bo[buf].buflisted = true
    -- CTRL-W T briefly leaves the new tab before TabNewEntered, giving it a snapshot.
    -- A plain :tab sb normally has no destination snapshot yet and keeps the source membership.
    if not M.cache[vim.api.nvim_get_current_tabpage()] or not M.cache[M.last_tab] then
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
    end, M.cache[M.last_tab])
end

---Relist the destination's surviving buffers. An inactive tab may still reference a wiped buffer.
function M.on_tab_enter()
    if config.hooks.pre_tab_enter ~= nil then
        config.hooks.pre_tab_enter()
    end
    local tab = vim.api.nvim_get_current_tabpage()
    local buf_nums = M.cache[tab]
    if buf_nums then
        for _, k in pairs(buf_nums) do
            if vim.api.nvim_buf_is_valid(k) then
                vim.bo[k].buflisted = true
            end
        end
    end
    if config.hooks.post_tab_enter ~= nil then
        config.hooks.post_tab_enter()
    end
end

---Capture the outgoing tab after its pre-hook, while its buffers are still listed.
function M.on_tab_leave()
    if config.hooks.pre_tab_leave ~= nil then
        config.hooks.pre_tab_leave()
    end
    local tab = vim.api.nvim_get_current_tabpage()
    local buf_nums = utils.get_valid_buffers()
    M.cache[tab] = buf_nums
    for _, k in pairs(buf_nums) do
        vim.bo[k].buflisted = false
    end
    M.last_tab = tab
    if config.hooks.post_tab_leave ~= nil then
        config.hooks.post_tab_leave()
    end
end

function M.on_tab_closed()
    if config.hooks.pre_tab_close ~= nil then
        config.hooks.pre_tab_close()
    end
    local current_buf = vim.api.nvim_get_current_buf()
    local current_tab = vim.api.nvim_get_current_tabpage()
    -- Older Neovim versions keep the closed handle valid until TabClosed returns.
    local open_tabs = {}
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
        open_tabs[tab] = true
    end
    for tab, buffers in pairs(M.cache) do
        if not open_tabs[tab] then
            -- :bdelete can close the other tab while its shared buffer is still listed.
            -- Keep that tab's snapshot for the scheduled check even after removing its cache entry.
            if vim.bo[current_buf].buflisted and vim.tbl_contains(buffers, current_buf) then
                vim.schedule(function()
                    if vim.api.nvim_buf_is_valid(current_buf) and vim.bo[current_buf].buflisted then
                        return
                    end
                    if vim.api.nvim_get_current_tabpage() ~= current_tab then
                        return
                    end
                    -- Recover into the unnamed, unmodified replacement left by deletion.
                    -- A named, special or edited buffer may already be the user's new destination.
                    local replacement = vim.api.nvim_get_current_buf()
                    if
                        vim.api.nvim_buf_get_name(replacement) ~= ""
                        or vim.bo[replacement].buftype ~= ""
                        or vim.bo[replacement].modified
                    then
                        return
                    end
                    local fallback
                    for _, buf in ipairs(buffers) do
                        if buf ~= current_buf and vim.api.nvim_buf_is_valid(buf) then
                            vim.bo[buf].buflisted = true
                            fallback = fallback or buf
                        end
                    end
                    if fallback then
                        vim.api.nvim_set_current_buf(fallback)
                        vim.bo[replacement].buflisted = false
                        M.revalidate()
                    end
                end)
            end
            M.cache[tab] = nil
        end
    end
    if config.hooks.post_tab_close ~= nil then
        config.hooks.post_tab_close()
    end
end

---Refresh the active tab's snapshot without running tab hooks or changing visibility.
function M.revalidate()
    local tab = vim.api.nvim_get_current_tabpage()
    local buf_nums = utils.get_valid_buffers()
    M.cache[tab] = buf_nums
end

function M.print_summary()
    -- Report which tabs had snapshots before this command refreshes the active one.
    local tabs = vim.api.nvim_list_tabpages()
    local tab_is_cached = {}
    local cached_tabs = 0
    for _, tab in ipairs(tabs) do
        tab_is_cached[tab] = M.cache[tab] ~= nil
        if tab_is_cached[tab] then
            cached_tabs = cached_tabs + 1
        end
    end

    M.revalidate()
    local current_tab = vim.api.nvim_get_current_tabpage()
    local lines = {
        cached_tabs == 0 and "Scope cache: empty"
            or string.format("Scope cache: present for %d of %d tabs", cached_tabs, #tabs),
        "",
    }
    for tab_number, tab in ipairs(tabs) do
        local buffers = {}
        for _, buf in ipairs(M.cache[tab] or {}) do
            if vim.api.nvim_buf_is_valid(buf) then
                buffers[#buffers + 1] = buf
            end
        end
        table.sort(buffers)

        if tab_number > 1 then
            lines[#lines + 1] = ""
        end
        local count = #buffers
        local markers = {}
        if tab == current_tab then
            markers[#markers + 1] = "current"
        end
        if not tab_is_cached[tab] then
            markers[#markers + 1] = "not cached"
        end
        local status = #markers > 0 and " (" .. table.concat(markers, ", ") .. ")" or ""
        local label = count == 1 and "buffer" or "buffers"
        lines[#lines + 1] = string.format("Tab %d%s - %d %s", tab_number, status, count, label)
        if count == 0 then
            lines[#lines + 1] = "  No scoped buffers"
        end
        for _, buf in ipairs(buffers) do
            local name = vim.api.nvim_buf_get_name(buf)
            lines[#lines + 1] = string.format("  [%d] %s", buf, name ~= "" and name or "[No Name]")
        end
    end
    vim.api.nvim_echo({ { table.concat(lines, "\n") } }, true, {})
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

    -- A hidden buffer can belong to another tab even when none of its windows display it.
    local shared = false
    for other, cached in pairs(M.cache) do
        if other ~= tab and vim.tbl_contains(cached, buf) then
            shared = true
            break
        end
    end

    if #buffers == 1 and #vim.api.nvim_list_tabpages() == 1 then
        if not opts.ask or vim.fn.confirm("Quit Neovim?", "&Yes\n&No", 2) == 1 then
            vim.cmd(opts.force and "qa!" or "qa")
        end
        return
    end

    -- Let Neovim reject a non-forced deletion before changing the active window.
    if #buffers > 1 and buf == current and (shared or opts.force or not vim.bo[buf].modified) then
        vim.cmd("hide bprevious")
    end
    if shared then
        if #buffers > 1 then
            vim.bo[buf].buflisted = false
        end
    else
        vim.api.nvim_buf_delete(buf, { force = opts.force })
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
        return
    end
    local listed = utils.get_valid_buffers()
    if not vim.tbl_contains(listed, bufnr) then
        return
    end

    -- Keep the last buffer visible in the source tab to preserve its layout.
    if #listed > 1 then
        if bufnr == vim.api.nvim_get_current_buf() then
            vim.cmd("hide bprevious")
        end
        vim.bo[bufnr].buflisted = false
    end
    local buffers = M.cache[target] or {}
    if not vim.tbl_contains(buffers, bufnr) then
        buffers[#buffers + 1] = bufnr
    end
    M.cache[target] = buffers
    M.revalidate()
end

return M
