local test_utils = require("tests.test_utils")

describe("Telescope scope buffers", function()
    if vim.env.TELESCOPE_PATH then
        vim.opt.runtimepath:append(vim.env.TELESCOPE_PATH)
    elseif #vim.api.nvim_get_runtime_file("lua/telescope/init.lua", false) == 0 then
        pending("set TELESCOPE_PATH to run the Telescope integration")
        return
    end

    before_each(test_utils.setup)
    after_each(test_utils.teardown)

    it("deduplicates shared buffers, excludes sibling directories, and selects the owning tab", function()
        local telescope = require("telescope")
        telescope.setup({})
        telescope.load_extension("scope")
        local project = vim.fn.fnamemodify(test_utils.temp_file("project"), ":h") .. "/src"
        local other = project .. "-old"
        vim.fn.mkdir(project)
        vim.fn.mkdir(other)
        vim.cmd.edit(project .. "/only-first.lua")
        local first_buf = vim.api.nvim_get_current_buf()
        local first_tab = vim.api.nvim_get_current_tabpage()
        vim.cmd.edit(other .. "/sibling.lua")
        vim.cmd.edit(project .. "/shared.lua")
        local shared = vim.api.nvim_get_current_buf()
        vim.cmd("tab sb")
        local second_tab = vim.api.nvim_get_current_tabpage()
        -- Model a wipe in an inactive tab between its last snapshot and opening the picker.
        local stale = vim.fn.bufadd(project .. "/wiped.lua")
        table.insert(require("scope.core").cache[first_tab], stale)
        vim.api.nvim_buf_delete(stale, { force = true })

        local function select(buf)
            telescope.extensions.scope.buffers({ cwd = project, sort_mru = true, previewer = false })
            local state = require("telescope.state")
            local prompt = state.get_existing_prompt_bufnrs()[1]
            local picker = state.get_status(prompt).picker
            assert.is_true(vim.wait(3000, function()
                return picker.manager and picker.manager:num_results() == 2
            end))
            for i = 1, 2 do
                if picker.manager:get_entry(i).bufnr == buf then
                    picker:set_selection(picker:get_row(i))
                    require("telescope.actions").select_default(prompt)
                    return
                end
            end
            error("missing buffer " .. buf)
        end

        select(shared)
        assert.equals(second_tab, vim.api.nvim_get_current_tabpage())
        select(first_buf)
        assert.equals(first_tab, vim.api.nvim_get_current_tabpage())
        assert.equals(first_buf, vim.api.nvim_get_current_buf())
    end)
end)
