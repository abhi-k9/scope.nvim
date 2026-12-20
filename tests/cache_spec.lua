local test_utils = require("tests.test_utils")

describe("tab buffer cache", function()
    before_each(test_utils.setup)
    after_each(test_utils.teardown)

    it("lists a buffer opened from another tab with :buffer", function()
        vim.cmd.edit(test_utils.temp_file("shared.lua"))
        local shared_buf = vim.api.nvim_get_current_buf()
        vim.cmd.edit(test_utils.temp_file("private.lua"))
        local private_buf = vim.api.nvim_get_current_buf()

        vim.cmd.tabnew()
        local tab = vim.api.nvim_get_current_tabpage()
        assert.equals(0, vim.fn.buflisted(shared_buf))

        -- Opening by ID can select a buffer unlisted by TabLeave. BufEnter should adopt just this one.
        vim.cmd("buffer " .. shared_buf)

        assert.equals(tab, vim.api.nvim_get_current_tabpage())
        assert.equals(shared_buf, vim.api.nvim_get_current_buf())
        assert.equals(1, vim.fn.buflisted(shared_buf), "the buffer opened in this tab should appear in :ls")
        assert.equals(0, vim.fn.buflisted(private_buf), "the other buffer should stay scoped to its original tab")

        vim.cmd.tabprevious()
        assert.is_true(vim.tbl_contains(require("scope.core").cache[tab], shared_buf))
        vim.cmd.tabnext()
        assert.equals(
            1,
            vim.fn.buflisted(shared_buf),
            "the opened buffer should stay listed when returning to this tab"
        )
        assert.equals(0, vim.fn.buflisted(private_buf))
    end)

    it("keeps each tab's buffers separate", function()
        local core = require("scope.core")

        local files = {
            test_utils.temp_file("tab1-a.lua"),
            test_utils.temp_file("tab1-b.lua"),
            test_utils.temp_file("tab2-a.lua"),
            test_utils.temp_file("tab2-b.lua"),
        }

        vim.cmd.edit(files[1])
        local tab1_buf_a = vim.api.nvim_get_current_buf()
        vim.cmd.edit(files[2])
        local tab1_buf_b = vim.api.nvim_get_current_buf()
        local tab1 = vim.api.nvim_get_current_tabpage()

        vim.cmd.tabnew(files[3])
        local tab2_buf_a = vim.api.nvim_get_current_buf()
        local tab2 = vim.api.nvim_get_current_tabpage()
        vim.cmd.edit(files[4])
        local tab2_buf_b = vim.api.nvim_get_current_buf()
        vim.api.nvim_set_current_tabpage(tab1)

        test_utils.assert_members(core.cache[tab1], { tab1_buf_a, tab1_buf_b }, "tab 1")
        test_utils.assert_members(core.cache[tab2], { tab2_buf_a, tab2_buf_b }, "tab 2")
    end)

    it("finishes switches and reports errors from failing user hooks", function()
        local scope = require("scope")
        vim.cmd.edit(test_utils.temp_file("one.txt"))
        local one = vim.api.nvim_get_current_buf()
        vim.cmd.tabnew(test_utils.temp_file("two.txt"))
        local two = vim.api.nvim_get_current_buf()
        local function fail()
            error("broken user hook")
        end
        scope.setup({ hooks = { pre_tab_leave = fail, pre_tab_enter = fail } })
        local notify, errors = vim.notify, {}
        vim.notify = function(msg, level)
            if level == vim.log.levels.WARN then
                table.insert(errors, msg)
            end
        end
        local ok, err = pcall(vim.cmd.tabprevious)
        vim.notify = notify
        assert.is_true(ok, tostring(err))
        assert.same({ one }, scope.buffers())
        assert.equals(2, #errors)
        assert.is_truthy(errors[1]:find("pre_tab_leave", 1, true))
        scope.setup({ hooks = {} })
        vim.cmd.tabnext()
        assert.same({ two }, scope.buffers())
    end)

    it("leaves a working configuration in place after an invalid setup", function()
        local scope = require("scope")
        local called = 0
        scope.setup({
            hooks = {
                post_tab_enter = function()
                    called = called + 1
                end,
            },
        })
        assert.has_error(function()
            scope.setup({ hooks = { pre_tab_enter = "invalid" }, restore_state = true })
        end)
        assert.is_false(require("scope.config").restore_state)
        vim.cmd.tabnew()
        assert.equals(1, called)
    end)
end)
