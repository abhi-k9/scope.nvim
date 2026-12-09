local test_utils = require("tests.test_utils")

describe("session state", function()
    before_each(test_utils.setup)
    after_each(test_utils.teardown)

    it("restores the saved scopes and active tab from a session file", function()
        local files = {
            test_utils.temp_file("tab1-a.lua"),
            test_utils.temp_file("tab1-b.lua"),
            test_utils.temp_file("tab2-a.lua"),
            test_utils.temp_file("tab2-b.lua"),
        }
        local session_file = test_utils.temp_file("scope.session")
        vim.cmd.edit(files[1])
        vim.cmd.edit(files[2])
        local tab1 = vim.api.nvim_get_current_tabpage()
        vim.cmd.tabnew(files[3])
        vim.cmd.edit(files[4])
        vim.api.nvim_set_current_tabpage(tab1)

        vim.cmd.ScopeSaveState()
        local saved = vim.json.decode(vim.g.ScopeState)
        test_utils.assert_names(saved.cache[1], { files[1], files[2] }, "saved tab 1")
        test_utils.assert_names(saved.cache[2], { files[3], files[4] }, "saved tab 2")
        assert.equals(1, saved.last_tab, "save should record current tab")
        vim.opt.sessionoptions = { "buffers", "tabpages", "globals" }
        vim.cmd.mksession({ args = { session_file }, bang = true })
        test_utils.reset_nvim_session()
        local core = require("scope.core")

        assert.equals(1, #vim.api.nvim_list_tabpages(), "reset should leave one tab")
        vim.cmd("source " .. vim.fn.fnameescape(session_file))
        vim.cmd.ScopeLoadState()

        local tabs = vim.api.nvim_list_tabpages()
        assert.equals(2, #tabs, "restore should recover two tabs")
        test_utils.assert_cache(tabs[1], { files[1], files[2] }, "restored tab 1")
        test_utils.assert_cache(tabs[2], { files[3], files[4] }, "restored tab 2")
        assert.equals(tabs[1], core.last_tab, "restore should recover saved last tab")

        local current = vim.api.nvim_get_current_tabpage()
        for _, tab in ipairs(tabs) do
            for _, buf in ipairs(core.cache[tab]) do
                assert.equals(tab == current, vim.bo[buf].buflisted, "restore should list only current tab buffers")
            end
        end
    end)

    it("snapshots the live tab without firing tab hooks", function()
        local hooks = require("scope.config").hooks
        local events = 0
        local previous_hook = hooks.pre_tab_leave
        hooks.pre_tab_leave = function()
            events = events + 1
        end
        local file = test_utils.temp_file("live.lua")
        vim.cmd.edit(file)
        local session = require("scope.session")
        local manual = vim.json.decode(session.serialize_state())
        vim.cmd.ScopeSaveState()
        hooks.pre_tab_leave = previous_hook
        test_utils.assert_names(manual.cache[1], { file }, "manual snapshot")
        assert.equals(0, events)
    end)

    it("restores literal filenames and reuses shared buffers after tab reordering", function()
        local session = require("scope.session")
        local original = vim.api.nvim_get_current_tabpage()
        local visible = test_utils.temp_file("visible.lua")
        vim.cmd.edit(visible)
        vim.cmd.tabnew(test_utils.temp_file("second-tab.lua"))
        local second = vim.api.nvim_get_current_tabpage()
        vim.cmd("tabmove 0")
        local name = test_utils.temp_file("inactive [1] #100% | notes.lua")
        local state = vim.json.encode({ cache = { { name, name }, { visible, name } }, last_tab = 2 })
        session.deserialize_state(state)
        test_utils.assert_cache(second, { name }, "first position")
        test_utils.assert_cache(original, { visible, name }, "second position")
        assert.equals(original, require("scope.core").last_tab)
        local restored = require("scope.core").cache[second][1]
        assert.equals(1, vim.fn.buflisted(restored))
        assert.is_false(vim.api.nvim_buf_is_loaded(restored))
        assert.equals(restored, require("scope.core").cache[original][2])
    end)

    it("preserves the current scope when a session is malformed", function()
        local file = test_utils.temp_file("unsaved-scope.lua")
        vim.cmd.edit(file)
        local buf = vim.api.nvim_get_current_buf()
        local session = require("scope.session")
        assert.has_error(function()
            session.deserialize_state("{")
        end)
        assert.has_error(function()
            session.deserialize_state('{"cache":[[42]]}')
        end)
        assert.equals(1, vim.fn.buflisted(buf))
    end)
end)
