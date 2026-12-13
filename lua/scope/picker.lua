-- Build the picker model separately from Telescope's prompt and mappings.
local scope_core = require("scope.core")
local membership = require("scope.membership")
local api = vim.api
local M = {}

local function comparable_path(path)
    if package.config:sub(1, 1) == "\\" then
        return path:gsub("\\", "/"):lower()
    end
    return path
end

function M.owners()
    local current_tab = api.nvim_get_current_tabpage()
    local listed = membership.buffers(current_tab)
    -- Shared buffers get one picker row. Prefer the current tab, then the first owner in display order.
    local owner = {}
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
        for _, buf in ipairs(tab == current_tab and listed or scope_core.cache[tab] or {}) do
            if tab == current_tab or not owner[buf] then
                owner[buf] = tab
            end
        end
    end
    return owner
end

-- Both pickers close their UI first. Recheck ownership after prompt
-- teardown and again after TabEnter (both can run arbitrary callbacks).
function M.owns(tab, buf)
    return api.nvim_buf_is_valid(buf) and vim.tbl_contains(membership.buffers(tab), buf)
end

function M.visit(buf, tab)
    if tab then
        if not M.owns(tab, buf) then
            return false
        end
        api.nvim_set_current_tabpage(tab)
        if tab ~= api.nvim_get_current_tabpage() or not M.owns(tab, buf) then
            return false
        end
        for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
            if api.nvim_win_get_buf(win) == buf then
                api.nvim_set_current_win(win)
                return true
            end
        end
    end
    if not api.nvim_buf_is_valid(buf) then
        return false
    end
    local policy = vim.bo.bufhidden
    if vim.bo.modified and (policy == "wipe" or policy == "delete" or policy == "unload") then
        vim.notify("Scope: save the current buffer before leaving it", vim.log.levels.WARN)
        return false
    end
    api.nvim_set_current_buf(buf)
    return true
end

-- One row per owner for the native overview. Full paths distinguish duplicate
-- basenames. Hidden here means no window in this particular tab shows the file.
function M.rows()
    local groups, counts = membership.snapshot(), {}
    for _, group in pairs(groups) do
        for _, buf in ipairs(group) do
            counts[buf] = (counts[buf] or 0) + 1
        end
    end
    local rows = {}
    for number, tab in ipairs(api.nvim_list_tabpages()) do
        local visible = {}
        for _, win in ipairs(api.nvim_tabpage_list_wins(tab)) do
            visible[api.nvim_win_get_buf(win)] = true
        end
        local buffers = groups[tab]
        table.sort(buffers)
        for _, buf in ipairs(buffers) do
            local name = api.nvim_buf_get_name(buf)
            rows[#rows + 1] = {
                tab = tab,
                number = number,
                buf = buf,
                name = name == "" and "[No Name]" or vim.fn.strtrans(name),
                flags = (vim.bo[buf].modified and "+" or " ")
                    .. (counts[buf] > 1 and "=" or " ")
                    .. (visible[buf] and " " or "h"),
            }
        end
    end
    return rows, groups
end

local function directory_prefix(opts)
    local cwd_only = opts.cwd_only
    if cwd_only == nil then
        cwd_only = opts.only_cwd
    end
    local cwd = cwd_only and vim.fn.getcwd() or opts.cwd
    -- A trailing separator keeps cwd=/work/app from also matching /work/app-old.
    return cwd and comparable_path(vim.fn.fnamemodify(cwd, ":p")):gsub("/+$", "") .. "/"
end

---Filter live metadata against the tab snapshots, keeping one row per buffer.
function M.collect(owner, opts)
    local prefix = directory_prefix(opts)
    local current = vim.api.nvim_get_current_buf()
    local alternate = vim.fn.bufnr("#")
    local buffers = {}
    local max_bufnr = 0
    -- Join ownership with live metadata once. Wiped IDs in inactive snapshots produce no row.
    for _, info in ipairs(vim.fn.getbufinfo()) do
        local buf = info.bufnr
        if
            owner[buf]
            and (opts.show_all_buffers ~= false or info.loaded == 1)
            and (not opts.ignore_current_buffer or buf ~= current)
            and (not prefix or vim.startswith(comparable_path(info.name), prefix))
        then
            local flag = buf == current and "%" or (buf == alternate and "#" or " ")
            buffers[#buffers + 1] = { bufnr = buf, flag = flag, info = info }
            max_bufnr = math.max(max_bufnr, buf)
        end
    end
    return buffers, #tostring(max_bufnr)
end

---Sort in place and return Telescope's initial selection index.
function M.sort(buffers, opts)
    if opts.sort_mru or opts.sort_lastused then
        -- sort_lastused pins the current (%) and alternate (#) buffers ahead of any MRU ordering.
        local priority = { ["%"] = 1, ["#"] = 2, [" "] = 3 }
        table.sort(buffers, function(a, b)
            if opts.sort_lastused and a.flag ~= b.flag then
                return priority[a.flag] < priority[b.flag]
            end
            if opts.sort_mru and a.info.lastused ~= b.info.lastused then
                return a.info.lastused > b.info.lastused
            end
            return a.bufnr < b.bufnr
        end)
    end
    return opts.sort_lastused and buffers[2] and buffers[2].flag == "#" and 2 or 1
end

return M
