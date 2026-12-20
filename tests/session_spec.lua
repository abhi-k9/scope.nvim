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

        -- Scope encodes membership in memory. The subsequent :mksession must carry it across the reset.
        vim.cmd.ScopeSaveState()
        local saved = vim.json.decode(vim.g.ScopeState)
        test_utils.assert_members(saved.cache[1], { files[1], files[2] }, "saved tab 1")
        test_utils.assert_members(saved.cache[2], { files[3], files[4] }, "saved tab 2")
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
        hooks.pre_tab_leave = function()
            events = events + 1
        end
        local file = test_utils.temp_file("live.lua")
        vim.cmd.edit(file)
        local session = require("scope.session")
        local manual = vim.json.decode(session.serialize_state())
        vim.cmd.ScopeSaveState()
        test_utils.assert_members(manual.cache[1], { file }, "manual snapshot")
        assert.equals(0, events)
    end)

    it("round-trips a hidden filename to its owning tab with fresh handles", function()
        local session = require("scope.session")
        local hidden_file = test_utils.temp_file("hidden 100%.txt", { "hidden file contents" })
        local first_file = test_utils.temp_file("first.txt")
        local second_file = test_utils.temp_file("other tab with spaces.txt")
        vim.cmd("edit " .. vim.fn.fnameescape(hidden_file))
        local old_hidden = vim.api.nvim_get_current_buf()
        vim.cmd("edit " .. vim.fn.fnameescape(first_file))
        vim.cmd("tabnew " .. vim.fn.fnameescape(second_file))
        local old_tabs = vim.api.nvim_list_tabpages()
        assert.same({}, vim.fn.win_findbuf(old_hidden))
        local state = session.serialize_state()

        -- Keep a fresh tab through reset, then recreate only the two visible files.
        vim.cmd.tabnew()
        test_utils.reset_nvim_session()
        vim.cmd("edit " .. vim.fn.fnameescape(first_file))
        vim.cmd("tabnew " .. vim.fn.fnameescape(second_file))
        for _, tab in ipairs(old_tabs) do
            assert.is_false(vim.api.nvim_tabpage_is_valid(tab))
        end
        assert.is_false(vim.api.nvim_buf_is_valid(old_hidden))
        assert.equals(-1, vim.fn.bufnr(hidden_file))

        session.deserialize_state(state)
        local tabs = vim.api.nvim_list_tabpages()
        test_utils.assert_cache(tabs[1], { first_file, hidden_file }, "owner tab")
        test_utils.assert_cache(tabs[2], { second_file }, "other tab")
        local restored = vim.fn.bufnr(hidden_file)
        assert.equals(hidden_file, vim.api.nvim_buf_get_name(restored))
        assert.is_false(vim.bo[restored].buflisted)
        vim.api.nvim_set_current_tabpage(tabs[1])
        assert.is_true(vim.bo[restored].buflisted)
        assert.same({}, vim.fn.win_findbuf(restored))
        vim.fn.bufload(restored)
        assert.same({ "hidden file contents" }, vim.api.nvim_buf_get_lines(restored, 0, -1, false))
    end)

    it("restores literal filenames and reuses shared buffers after tab reordering", function()
        local session = require("scope.session")
        local original = vim.api.nvim_get_current_tabpage()
        local visible = test_utils.temp_file("visible.lua")
        vim.cmd.edit(visible)
        vim.cmd.tabnew(test_utils.temp_file("second-tab.lua"))
        local second = vim.api.nvim_get_current_tabpage()
        vim.cmd("tabmove 0")
        local separator = vim.fn.has("win32") == 1 and " " or " | "
        local name = test_utils.temp_file("inactive [1] #100%" .. separator .. "notes.lua")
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
        local valid = test_utils.temp_file("would-create.lua")
        local malformed = { cache = { { valid }, { "bad\0name" } } }
        assert.has_error(function()
            session.deserialize_state(vim.json.encode(malformed))
        end)
        assert.equals(-1, vim.fn.bufnr(valid), "all names must be checked before bufadd")
        assert.equals(1, vim.fn.buflisted(buf))
    end)

    it("restores once per native session and skips files without Scope metadata", function()
        local plain = test_utils.temp_file("plain.vim")
        local scoped = test_utils.temp_file("scoped.vim")
        local plain_file = test_utils.temp_file("plain.lua")
        vim.opt.sessionoptions = { "buffers", "tabpages", "globals" }
        vim.cmd.edit(plain_file)
        vim.cmd.mksession({ args = { plain }, bang = true })
        test_utils.reset_nvim_session()
        vim.cmd.edit(test_utils.temp_file("first.lua"))
        vim.cmd.tabnew(test_utils.temp_file("second.lua"))
        vim.cmd.ScopeSaveState()
        vim.cmd.mksession({ args = { scoped }, bang = true })
        test_utils.reset_nvim_session()

        -- A native session runs :doautoall for each loaded buffer. Count only
        -- Scope's restore calls, independently of normal TabEnter events.
        local session = require("scope.session")
        local original = session.deserialize_state
        local calls = 0
        session.deserialize_state = function(state)
            calls = calls + 1
            return original(state)
        end
        require("scope").setup({ restore_state = true })
        local ok, err = pcall(function()
            vim.cmd.source(scoped)
            assert.equals(1, calls)
            vim.cmd.source(plain)
            assert.is_nil(vim.g.ScopeState)
            assert.equals(1, calls)
            assert.equals(
                test_utils.comparable_path(plain_file),
                test_utils.comparable_path(vim.api.nvim_buf_get_name(0))
            )
            assert.is_true(vim.bo.buflisted)
            vim.cmd.source(scoped)
            assert.equals(2, calls)
        end)
        session.deserialize_state = original
        assert.is_true(ok, tostring(err))
    end)

    it("keeps retained files listed without replaying BufDelete and BufAdd", function()
        local session = require("scope.session")
        vim.cmd.edit(test_utils.temp_file("hidden.lua"))
        vim.cmd.edit(test_utils.temp_file("active.lua"))
        local events = {}
        vim.api.nvim_create_autocmd({ "BufDelete", "BufAdd" }, {
            group = test_utils.group,
            callback = function(event)
                table.insert(events, event.event)
            end,
        })
        assert.is_true(session.deserialize_state(session.serialize_state()))
        assert.same({}, events)
    end)

    it("abandons a snapshot if BufNew changes tab order during name resolution", function()
        local core = require("scope.core")
        vim.cmd.edit(test_utils.temp_file("one.lua"))
        vim.cmd.tabnew(test_utils.temp_file("two.lua"))
        local before = core.cache
        vim.api.nvim_create_autocmd("BufNew", {
            group = test_utils.group,
            once = true,
            callback = function()
                vim.cmd("tabmove 0")
            end,
        })
        local state = vim.json.encode({ cache = { { test_utils.temp_file("new.lua") }, {} } })
        assert.is_false(require("scope.session").deserialize_state(state))
        assert.is_true(core.cache == before)
        assert.is_true(vim.bo.buflisted)
    end)

    for _, event in ipairs({ "BufNew", "BufDelete", "BufAdd" }) do
        it("preserves a newer restore started by " .. event, function()
            local session = require("scope.session")
            vim.cmd.edit(test_utils.temp_file("initial.lua"))
            local inner = test_utils.temp_file("inner.lua")
            local outer = vim.json.encode({
                cache = { { test_utils.temp_file("outer.lua"), test_utils.temp_file("extra.lua") } },
            })
            vim.api.nvim_create_autocmd(event, {
                group = test_utils.group,
                once = true,
                callback = function()
                    session.deserialize_state(vim.json.encode({ cache = { { inner } } }))
                end,
            })
            assert.is_false(session.deserialize_state(outer))
            test_utils.assert_cache(vim.api.nvim_get_current_tabpage(), { inner }, "newer restore")
            assert.same({ vim.fn.bufnr(inner) }, require("scope.utils").get_valid_buffers())
        end)
    end

    it("validates the last tab before resolving any paths", function()
        local session = require("scope.session")
        local file = test_utils.temp_file("invalid-state.txt")
        local before = require("scope").snapshot()
        for _, invalid in ipairs({ false, "1", -1, 1.5, {}, vim.NIL }) do
            local state = vim.json.encode({ cache = { { file } }, last_tab = invalid })
            assert.has_error(function()
                session.deserialize_state(state)
            end)
        end
        assert.same(before, require("scope").snapshot())
        assert.equals(-1, vim.fn.bufnr(file))
    end)

    it("runs enter hooks and repairs flags even when the initial lists match", function()
        vim.cmd.edit(test_utils.temp_file("kept.txt"))
        local buf = vim.api.nvim_get_current_buf()
        local called = false
        require("scope").setup({
            hooks = {
                pre_tab_enter = function()
                    called = true
                    vim.bo[buf].buflisted = false
                end,
            },
        })
        local session = require("scope.session")
        assert.is_true(session.deserialize_state(session.serialize_state()))
        assert.is_true(called)
        assert.is_true(vim.bo[buf].buflisted)
    end)
end)
