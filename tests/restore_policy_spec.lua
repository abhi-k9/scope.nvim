local utils = require("tests.test_utils")
local scope = require("scope")
local session = require("scope.session")
local api = vim.api

describe("restore policy", function()
    before_each(utils.setup)
    after_each(utils.teardown)

    it("filters at the policy boundary without persisting runtime buffers or changing the live list", function()
        local path = utils.temp_file("ordinary.txt")
        vim.cmd.edit(path)
        local panel = api.nvim_create_buf(true, true)
        api.nvim_buf_set_name(panel, "panel")
        local saved = vim.json.decode(session.serialize_state(nil, {
            reset_last_tab = true,
            filter = function(buf)
                return vim.bo[buf].buftype == ""
            end,
        }))
        assert.same({ cache = { { path } }, last_tab = 0 }, saved)
        assert.is_true(vim.bo[panel].buflisted)
        table.insert(saved.cache[1], "term://old")
        assert.is_true(session.deserialize_state(vim.json.encode(saved), {
            reset_last_tab = true,
            filter = function(name)
                return not name:match("^term://")
            end,
        }))
        assert.equals(-1, vim.fn.bufnr("term://old"))
        assert.equals(0, require("scope.core").last_tab)
    end)

    it("preserves unsaved named and unnamed buffers across incomplete maps", function()
        local draft = api.nvim_get_current_buf()
        api.nvim_buf_set_lines(draft, 0, -1, false, { "draft" })
        vim.cmd("hide enew")
        local file = api.nvim_get_current_buf()
        api.nvim_buf_set_name(file, utils.temp_file("changed.txt"))
        api.nvim_buf_set_lines(file, 0, -1, false, { "changed" })
        assert.is_true(session.deserialize_state('{"cache":[]}'))
        assert.same({ draft, file }, scope.buffers())
        assert.is_true(vim.bo[draft].modified and vim.bo[file].modified)
    end)

    it("stops resolving names as soon as a BufNew callback supersedes the saved metadata", function()
        local first, stale = utils.temp_file("first.txt"), utils.temp_file("stale.txt")
        vim.g.ScopeState = vim.json.encode({ cache = { { first, stale } } })
        api.nvim_create_autocmd("BufNew", {
            group = utils.group,
            once = true,
            callback = function()
                vim.g.ScopeState = nil
            end,
        })
        assert.is_false(session.load_state())
        assert.equals(-1, vim.fn.bufnr(stale))
        assert.is_true(vim.bo.buflisted)
    end)

    it("rescues an edit when BufDelete interrupts its transfer by reordering tabs", function()
        vim.cmd.tabnew(utils.temp_file("edited.txt"))
        local buf = api.nvim_get_current_buf()
        api.nvim_buf_set_lines(buf, 0, -1, false, { "in flight" })
        vim.cmd("hide enew")
        api.nvim_create_autocmd("BufDelete", {
            group = utils.group,
            buffer = buf,
            once = true,
            callback = function()
                vim.cmd("tabmove 0")
            end,
        })
        local state = vim.json.encode({ cache = { { api.nvim_buf_get_name(buf) }, {} } })
        assert.is_false(session.deserialize_state(state))
        assert.is_true(vim.bo[buf].buflisted)
        assert.same({ "in flight" }, api.nvim_buf_get_lines(buf, 0, -1, false))
    end)

    it("ignores a stale deferred deletion when another restore takes over", function()
        vim.cmd.edit(utils.temp_file("old-owner.txt"))
        local stale = api.nvim_get_current_buf()
        vim.cmd.edit(utils.temp_file("shared.txt"))
        vim.cmd.split()
        vim.cmd("wincmd T")
        vim.cmd.bdelete()
        local replacement = api.nvim_get_current_buf()
        assert.is_true(session.deserialize_state('{"cache":[[]]}'))
        local done = false
        vim.schedule(function()
            done = true
        end)
        assert.is_true(vim.wait(1000, function()
            return done
        end))
        assert.equals(replacement, api.nvim_get_current_buf())
        assert.equals(0, vim.fn.buflisted(stale))
    end)

    it("does not overwrite a nested restore during reconciliation", function()
        local initial = utils.temp_file("initial.txt")
        local first = vim.fn.bufadd(utils.temp_file("first.txt"))
        local last = vim.fn.bufadd(utils.temp_file("last.txt"))
        api.nvim_create_autocmd("BufAdd", {
            group = utils.group,
            buffer = first,
            once = true,
            callback = function()
                assert.is_true(session.deserialize_state(vim.json.encode({ cache = { { initial } } })))
            end,
        })
        assert.is_false(scope.reconcile(function()
            return true
        end))
        assert.same({ vim.fn.bufnr(initial) }, scope.buffers())
        assert.is_false(vim.bo[last].buflisted)
    end)

    it("reuses buffers by their current names after a filesystem rename or deletion", function()
        local path = utils.temp_file("original [λ] 100%.txt")
        local new = path .. ".renamed"
        local id = vim.fn.bufadd(path)
        vim.bo[id].buflisted = true
        vim.fn.bufload(id)
        assert(vim.uv.fs_rename(path, new))
        local saved = session.serialize_state()
        assert.is_true(session.deserialize_state(saved))
        assert.equals(path, api.nvim_buf_get_name(id))
        api.nvim_buf_set_name(id, new)
        assert.is_true(session.deserialize_state(saved))
        assert.equals(new, api.nvim_buf_get_name(id))
        assert.is_false(vim.bo[id].buflisted)
        assert(vim.uv.fs_unlink(new))
        assert.is_true(session.deserialize_state(vim.json.encode({ cache = { { new } } })))
        assert.same({ id }, scope.buffers())
        assert.is_nil(vim.uv.fs_stat(path))
        assert.is_nil(vim.uv.fs_stat(new))
    end)

    it("keeps a real terminal, help, quickfix and scratch panel out of a file-only snapshot", function()
        vim.cmd.edit(utils.temp_file("one.txt"))
        local file = api.nvim_buf_get_name(0)
        local term = api.nvim_create_buf(true, false)
        api.nvim_open_term(term, {})
        vim.cmd("help help")
        vim.fn.setqflist({ { filename = file, lnum = 1, text = "item" } })
        vim.cmd.copen()
        api.nvim_create_buf(true, true)
        local saved = session.serialize_state(nil, {
            filter = function(buf)
                return vim.bo[buf].buftype == ""
            end,
        })
        assert.same({ { file } }, vim.json.decode(saved).cache)
    end)

    if vim.fn.has("win32") == 1 then
        it("preserves a literal UNC name without requiring an SMB share", function()
            -- Use loopback and an unloaded buffer. Never try to open a remote file.
            local path = [[\\localhost\scope_missing\東京 [2] 100%.txt]]
            assert.is_true(session.deserialize_state(vim.json.encode({ cache = { { path, path } } })))
            local ids = scope.buffers()
            assert.equals(1, #ids)
            assert.equals(utils.comparable_path(path), utils.comparable_path(api.nvim_buf_get_name(ids[1])))
            assert.is_false(api.nvim_buf_is_loaded(ids[1]))
        end)
    end

    it("skips reconciliation predicates if the manager has already cancelled", function()
        api.nvim_create_buf(false, false)
        assert.is_false(scope.reconcile(function()
            error("cancelled candidate")
        end, function()
            return false
        end))
    end)
end)
