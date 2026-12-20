local test_utils = require("tests.test_utils")

describe("Telescope scope buffers", function()
    if vim.env.TELESCOPE_PATH then
        vim.opt.runtimepath:append(vim.env.TELESCOPE_PATH)
    elseif #vim.api.nvim_get_runtime_file("lua/telescope/init.lua", false) == 0 then
        pending("set TELESCOPE_PATH to run the Telescope integration")
        return
    end

    local telescope = require("telescope")
    before_each(function()
        test_utils.setup()
        telescope.setup({})
        telescope.load_extension("scope")
    end)
    after_each(test_utils.teardown)

    -- Select by ID so the assertions are independent of MRU order and layout.
    local function select_buffer(buf, count, opts)
        telescope.extensions.scope.buffers(opts)
        local state = require("telescope.state")
        local prompt = state.get_existing_prompt_bufnrs()[1]
        local picker = state.get_status(prompt).picker
        assert.is_true(vim.wait(3000, function()
            return picker.manager and picker.manager:num_results() == count
        end))
        for i = 1, count do
            if picker.manager:get_entry(i).bufnr == buf then
                picker:set_selection(picker:get_row(i))
                return prompt
            end
        end
        error("missing buffer " .. buf)
    end

    it("deduplicates shared buffers, excludes sibling directories, and selects the owning tab", function()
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

        local opts = { cwd = project, sort_mru = true, previewer = false }
        local actions = require("telescope.actions")
        actions.select_default(select_buffer(shared, 2, opts))
        assert.equals(second_tab, vim.api.nvim_get_current_tabpage())
        actions.select_default(select_buffer(first_buf, 2, opts))
        assert.equals(first_tab, vim.api.nvim_get_current_tabpage())
        assert.equals(first_buf, vim.api.nvim_get_current_buf())
        assert.is_nil(opts.bufnr_width, "a reused options table should not retain a previous picker's width")
    end)

    for _, mode in ipairs({ "i", "n" }) do
        it("opens CTRL-W in the calling window from mode " .. mode, function()
            vim.cmd.edit(test_utils.temp_file("remote.lua"))
            local remote = vim.api.nvim_get_current_buf()
            vim.cmd.tabnew(test_utils.temp_file("local.lua"))
            local window = vim.api.nvim_get_current_win()
            select_buffer(remote, 1, { ignore_current_buffer = true, previewer = false })
            local mapping = vim.fn.maparg("<C-w>", mode, false, true)
            assert.is_function(mapping.callback)
            mapping.callback()
            assert.equals(window, vim.api.nvim_get_current_win())
            assert.equals(remote, vim.api.nvim_get_current_buf())
            assert.is_true(vim.bo[remote].buflisted)
            vim.cmd.tabprevious()
            assert.is_true(vim.bo[remote].buflisted)
        end)
    end

    it("does not share a stale CTRL-W selection after session restore", function()
        vim.cmd.edit(test_utils.temp_file("remote.lua"))
        local remote = vim.api.nvim_get_current_buf()
        local name = test_utils.temp_file("local.lua")
        vim.cmd.tabnew(name)
        local original = vim.api.nvim_get_current_buf()
        select_buffer(remote, 1, { ignore_current_buffer = true, previewer = false })
        local mapping = vim.fn.maparg("<C-w>", "n", false, true)
        local state = vim.json.encode({ cache = { {}, { name } } })
        assert.is_true(require("scope.session").deserialize_state(state))
        mapping.callback()
        assert.equals(original, vim.api.nvim_get_current_buf())
        assert.equals(0, vim.fn.buflisted(remote))
    end)
end)
