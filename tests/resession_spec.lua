local utils = require("tests.test_utils")
local scope = require("scope")
local api = vim.api

describe("Resession extension", function()
    if vim.env.RESESSION_PATH then
        vim.opt.runtimepath:append(vim.env.RESESSION_PATH)
    elseif #api.nvim_get_runtime_file("lua/resession/init.lua", false) == 0 then
        pending("set RESESSION_PATH to run the Resession integration")
        return
    end

    local resession = require("resession")
    local dir = "scope-test-" .. vim.fn.getpid() .. "-" .. vim.uv.hrtime()
    local opts = { dir = dir, attach = false, notify = false }
    before_each(utils.setup)
    after_each(function()
        local util = require("resession.util")
        vim.fn.delete(util.get_session_file("roundtrip", dir))
        vim.fn.delete(util.get_session_dir(dir), "d")
        utils.teardown()
    end)

    it("round-trips inactive files without saving paths rejected by the manager", function()
        local hidden = utils.temp_file("hidden.txt")
        local excluded = utils.temp_file("excluded.txt")
        local first = utils.temp_file("first.txt")
        local second = utils.temp_file("second.txt")
        resession.setup({
            extensions = { scope = {} },
            buf_filter = function(buf)
                local path = api.nvim_buf_get_name(buf)
                return vim.bo[buf].buftype == ""
                    and path ~= ""
                    and utils.comparable_path(path) ~= utils.comparable_path(excluded)
            end,
        })
        vim.cmd.edit(hidden)
        vim.cmd.edit(excluded)
        vim.cmd.edit(first)
        vim.cmd.tabnew(second)
        local before = scope.snapshot()
        resession.save("roundtrip", opts)
        assert.same(before, scope.snapshot())
        local filename = require("resession.util").get_session_file("roundtrip", dir)
        local saved = require("resession.files").load_json_file(filename)
        local groups = vim.json.decode(saved.scope.state).cache
        utils.assert_members(
            vim.tbl_map(utils.comparable_path, groups[1]),
            vim.tbl_map(utils.comparable_path, { hidden, first }),
            "filtered payload"
        )
        assert.same({ utils.comparable_path(second) }, vim.tbl_map(utils.comparable_path, groups[2]))

        utils.reset_nvim_session()
        resession.load("roundtrip", opts)
        local tabs = api.nvim_list_tabpages()
        assert.equals(2, #tabs)
        assert.equals(tabs[2], api.nvim_get_current_tabpage())
        utils.assert_cache(tabs[1], { first, hidden }, "inactive")
        assert.equals(-1, vim.fn.bufnr(excluded))
        assert.equals(0, vim.fn.buflisted(vim.fn.bufnr(hidden)))
        vim.cmd.tabprevious()
        assert.equals(1, vim.fn.buflisted(vim.fn.bufnr(hidden)))
        assert.equals(0, vim.fn.buflisted(vim.fn.bufnr(second)))
    end)
end)
