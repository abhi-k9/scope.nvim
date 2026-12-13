-- Run in a clean process from either checkout. See CONTRIBUTING.md.
vim.opt.rtp:prepend(vim.fn.getcwd())
local scope = require("scope")
local session = require("scope.session")
local picker = require("scope.picker")
local api = vim.api
scope.setup()

local function median(fn, iterations)
    local timings = {}
    for i = 1, 13 do
        collectgarbage()
        local start = vim.uv.hrtime()
        for _ = 1, iterations do
            fn()
        end
        if i > 2 then
            table.insert(timings, (vim.uv.hrtime() - start) / iterations / 1e6)
        end
    end
    table.sort(timings)
    return timings[6]
end

local total = assert(tonumber(arg[1]), "pass the buffer count (multiple of ten)")
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local tabs, ids = {}, {}
for i = 1, 10 do
    if i > 1 then
        vim.cmd.tabnew()
    end
    tabs[i] = api.nvim_get_current_tabpage()
    for j = 1, total / 10 do
        local name = ("%s/%d [%d].txt"):format(dir, i, j)
        local buf = j == 1 and api.nvim_get_current_buf() or api.nvim_create_buf(true, false)
        api.nvim_buf_set_name(buf, name)
        ids[buf] = tabs[i]
    end
end
local state = session.serialize_state()
local function verify()
    local owners = picker.owners()
    for buf, tab in pairs(ids) do
        assert(owners[buf] == tab and vim.bo[buf].buflisted == (tab == tabs[10]))
    end
end
verify()
local switch = median(function()
    for _, tab in ipairs(tabs) do
        api.nvim_set_current_tabpage(tab)
    end
end, 2) / #tabs
local lookup = median(picker.owners, 10)
local capture = median(session.serialize_state, 10)
local restore = median(function()
    assert(session.deserialize_state(state))
end, 1)
verify()
print(("%d  %.4f  %.4f  %.4f  %.4f"):format(total, switch, lookup, capture, restore))
vim.fn.delete(dir, "d")
