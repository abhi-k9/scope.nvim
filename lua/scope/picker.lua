-- Build the picker model separately from Telescope's prompt and mappings.
local scope_core = require("scope.core")
local M = {}

local function comparable_path(path)
    if package.config:sub(1, 1) == "\\" then
        return path:gsub("\\", "/"):lower()
    end
    return path
end

function M.owners()
    scope_core.revalidate()
    local current_tab = vim.api.nvim_get_current_tabpage()
    -- Shared buffers get one picker row. Prefer the current tab, then the first owner in display order.
    local owner = {}
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
        for _, buf in ipairs(scope_core.cache[tab] or {}) do
            if tab == current_tab or not owner[buf] then
                owner[buf] = tab
            end
        end
    end
    return owner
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
