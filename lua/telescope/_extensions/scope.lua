local has_telescope, telescope = pcall(require, "telescope")
if not has_telescope then
    error("This plugin requires nvim-telescope/telescope.nvim")
end

local finders = require("telescope.finders")
local conf = require("telescope.config").values
local make_entry = require("telescope.make_entry")
local pickers = require("telescope.pickers")
local actions = require("telescope.actions")
local action_state = require("telescope.actions.state")
local transform_mod = require("telescope.actions.mt").transform_mod
local scope_core = require("scope.core")

local function comparable_path(path)
    if package.config:sub(1, 1) == "\\" then
        return path:gsub("\\", "/"):lower()
    end
    return path
end

local function scope_buffers(opts)
    opts = opts or {}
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

    local cwd_only = opts.cwd_only
    if cwd_only == nil then
        cwd_only = opts.only_cwd
    end
    local cwd = cwd_only and vim.fn.getcwd() or opts.cwd
    -- A trailing separator keeps cwd=/work/app from also matching /work/app-old.
    local prefix = cwd and comparable_path(vim.fn.fnamemodify(cwd, ":p")):gsub("/+$", "") .. "/"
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
    if #buffers == 0 then
        return
    end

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
    local default_selection_idx = opts.sort_lastused and buffers[2] and buffers[2].flag == "#" and 2 or 1
    opts.bufnr_width = opts.bufnr_width or #tostring(max_bufnr)

    pickers
        .new(opts, {
            prompt_title = "Scope Buffers",
            finder = finders.new_table({
                results = buffers,
                entry_maker = opts.entry_maker or make_entry.gen_from_buffer(opts),
            }),
            previewer = conf.grep_previewer(opts),
            sorter = conf.generic_sorter(opts),
            default_selection_index = default_selection_idx,
            attach_mappings = function(prompt_bufnr, map)
                local function open_selection(prompt_buf, switch_tab)
                    local selection = action_state.get_selected_entry()
                    if not selection or not vim.api.nvim_buf_is_valid(selection.bufnr) then
                        return
                    end
                    -- Dismiss the prompt first so CTRL-W opens the buffer in the invoking window.
                    actions.close(prompt_buf)
                    local tab = owner[selection.bufnr]
                    if switch_tab and tab and vim.api.nvim_tabpage_is_valid(tab) then
                        vim.api.nvim_set_current_tabpage(tab)
                    end
                    vim.api.nvim_set_current_buf(selection.bufnr)
                end

                local actions_mod = transform_mod({
                    select_window = function(prompt_buf)
                        open_selection(prompt_buf, false)
                    end,
                })
                map("i", "<C-w>", actions_mod.select_window)
                map("n", "<C-w>", actions_mod.select_window)
                actions.select_default:replace(function()
                    open_selection(prompt_bufnr, true)
                end)
                return true
            end,
        })
        :find()
end

return telescope.register_extension({
    exports = { buffers = scope_buffers },
})
