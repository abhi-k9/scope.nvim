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
local core = require("scope.core")

local function scope_buffers(opts)
    opts = vim.tbl_extend("force", {}, opts or {})
    local owners = picker.owners()
    local buffers, width = picker.collect(owners, opts)
    if #buffers == 0 then
        return
    end
    local default_selection_idx = picker.sort(buffers, opts)
    opts.bufnr_width = opts.bufnr_width or width

    local valid = core.guard()
    local function open_selection(prompt, share)
        local selection = action_state.get_selected_entry()
        local buf = selection and selection.bufnr
        local tab = owners[buf]
        if not tab then
            return
        end
        actions.close(prompt)
        if valid() then
            picker.visit(buf, tab, share)
        end
    end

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
                    open_selection(prompt_bufnr, true)
                end, { desc = "select_window" })
                actions.select_default:replace(function()
                    open_selection(prompt_bufnr, false)
                end)
                return true
            end,
        })
        :find()
end

return telescope.register_extension({
    exports = { buffers = scope_buffers },
})
