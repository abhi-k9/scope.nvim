local utils = require("tests.test_utils")
local scope = require("scope")
local session = require("scope.session")
local api = vim.api

local function restore(groups)
    return session.deserialize_state(vim.json.encode({ cache = groups }))
end

-- Allow real recursive events. Use a buffer-specific callback so unrelated
-- work done by the nested operation cannot accidentally satisfy a test.
local function once(event, buf, fn)
    api.nvim_create_autocmd(event, { group = utils.group, buffer = buf, once = true, nested = true, callback = fn })
end

describe("membership during callback reentry", function()
    before_each(utils.setup)
    after_each(utils.teardown)

    it("stops both older loops across BufAdd -> BufDelete -> restore", function()
        local outer = utils.temp_file("outer.txt")
        local first = vim.fn.bufadd(outer)
        local stale = utils.temp_file("stale.txt")
        local middle = utils.temp_file("middle.txt")
        local winner = utils.temp_file("winner.txt")
        local finished, replayed, middle_result = false, {}, nil
        api.nvim_create_autocmd("BufAdd", {
            group = utils.group,
            callback = function(e)
                if finished then
                    table.insert(replayed, e.buf)
                end
            end,
        })
        once("BufAdd", first, function()
            once("BufDelete", first, function()
                assert.is_true(restore({ { winner } }))
                finished = true
            end)
            middle_result = restore({ { middle } })
        end)
        assert.is_false(restore({ { outer, stale } }))
        assert.is_true(finished)
        assert.is_false(middle_result)
        assert.same({}, replayed)
        assert.same({ vim.fn.bufnr(winner) }, scope.buffers())
    end)

    for _, event in ipairs({ "BufAdd", "BufEnter", "TabClosed" }) do
        it("does not undo a " .. event .. " restore when the original tab entry finishes", function()
            local src, dst, new = utils.temp_file("src.txt"), utils.temp_file("dst.txt"), utils.temp_file("new.txt")
            vim.cmd.edit(src)
            local source = api.nvim_get_current_tabpage()
            vim.cmd.tabnew(dst)
            local dest, old = api.nvim_get_current_tabpage(), api.nvim_get_current_buf()
            vim.cmd.tabnew()
            local finished, replayed = false, 0
            api.nvim_create_autocmd("BufAdd", {
                group = utils.group,
                buffer = old,
                callback = function()
                    if finished then
                        replayed = replayed + 1
                    end
                end,
            })
            once(event, event ~= "TabClosed" and old or nil, function()
                assert.is_true(restore({ { src, dst }, { new } }))
                finished = true
            end)
            -- Exercise a BufEnter handler registered before Scope as well.
            if event == "BufEnter" then
                scope.setup()
            end
            if event == "TabClosed" then
                vim.cmd.tabclose()
            else
                api.nvim_set_current_tabpage(dest)
            end
            assert.is_true(finished)
            assert.equals(0, replayed)
            assert.same({ vim.fn.bufnr(new) }, scope.buffers())
            assert.is_true(vim.tbl_contains(scope.buffers(source), old))
            -- A subsequent explicit visit is still allowed to share that file.
            vim.cmd.buffer(vim.fn.bufnr(new))
            vim.cmd.buffer(old)
            assert.is_true(vim.bo[old].buflisted)
        end)
    end

    it("keeps a BufDelete restore in the outgoing tab when the switch completes", function()
        local destination, other = utils.temp_file("destination.txt"), utils.temp_file("other.txt")
        vim.cmd.edit(destination)
        local expected = api.nvim_get_current_buf()
        vim.cmd.tabnew(utils.temp_file("leaving.txt"))
        local source = api.nvim_get_current_tabpage()
        local applied
        once("BufDelete", api.nvim_get_current_buf(), function()
            applied = restore({ { destination }, { other } })
        end)
        vim.cmd.tabprevious()
        assert.is_true(applied)
        assert.same({ expected }, scope.buffers())
        assert.same({ vim.fn.bufnr(other) }, scope.buffers(source))
        vim.cmd.tabnext()
        assert.same({ vim.fn.bufnr(other) }, scope.buffers())
    end)

    it("keeps one owned callback per event across repeated setup and leaves other groups alone", function()
        local observed = 0
        api.nvim_create_autocmd("BufAdd", {
            group = utils.group,
            callback = function()
                observed = observed + 1
            end,
        })
        for i = 1, 100 do
            scope.setup({ restore_state = i % 2 == 0 })
        end
        local seen = {}
        for _, command in ipairs(api.nvim_get_autocmds({ group = "ScopeAU" })) do
            assert.is_nil(seen[command.event])
            seen[command.event] = true
        end
        assert.is_true(seen.SessionLoadPost)
        scope.setup({ restore_state = false })
        assert.same({}, api.nvim_get_autocmds({ group = "ScopeAU", event = "SessionLoadPost" }))
        api.nvim_create_buf(true, false)
        assert.equals(1, observed)
    end)
end)
