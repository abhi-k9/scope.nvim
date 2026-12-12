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
local picker = require("scope.picker")

-- Enter follows the owning tab. CTRL-W omits the owner map and opens the
-- buffer in the window that launched the picker.
local function open_selection(prompt, owners)
    local selection = action_state.get_selected_entry()
    if not selection or not vim.api.nvim_buf_is_valid(selection.bufnr) then
        return
    end
    local buf = selection.bufnr
    local tab = owners and owners[buf]
    actions.close(prompt)
    if tab and vim.api.nvim_tabpage_is_valid(tab) then
        vim.api.nvim_set_current_tabpage(tab)
    end
    -- Closing the prompt and entering a tab can both run plugin callbacks.
    if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_set_current_buf(buf)
    end
end

local function scope_buffers(opts)
    opts = vim.tbl_extend("force", {}, opts or {})
    local owners = picker.owners()
    local buffers, width = picker.collect(owners, opts)
    if #buffers == 0 then
        return
    end
    local default_selection_idx = picker.sort(buffers, opts)
    opts.bufnr_width = opts.bufnr_width or width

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
                map({ "i", "n" }, "<C-w>", function()
                    open_selection(prompt_bufnr)
                end, { desc = "select_window" })
                actions.select_default:replace(function()
                    open_selection(prompt_bufnr, owners)
                end)
                return true
            end,
        })
        :find()
end

return telescope.register_extension({
    exports = { buffers = scope_buffers },
})
