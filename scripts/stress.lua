-- Use a clean headless Neovim. Run this same file from the checkout being measured.
vim.opt.rtp:prepend(vim.env.SCOPE_STRESS_RTP or vim.fn.getcwd())
local api = vim.api
local scope = require("scope")
local core = require("scope.core")
local session = require("scope.session")
local picker = require("scope.picker")
scope.setup({ restore_state = true })

-- Whole 100-cycle blocks finish on the same tab and layout. Preallocate
-- all timing slots before the first memory reading, even for longer runs.
local cycles = tonumber(vim.env.SCOPE_STRESS_CYCLES or "100")
assert(cycles and cycles > 0 and cycles % 100 == 0, "SCOPE_STRESS_CYCLES must be a positive multiple of 100")
local tabs, files, layout = {}, {}, {}
local root = vim.env.SCOPE_STRESS_ROOT or vim.fn.tempname()
for i = 1, 10 do
    if i > 1 then
        vim.cmd.tabnew()
    end
    tabs[i] = api.nvim_get_current_tabpage()
    files[i], layout[i] = {}, {}
    for j = 1, 100 do
        local b = j == 1 and api.nvim_get_current_buf() or api.nvim_create_buf(true, false)
        api.nvim_buf_set_name(b, ("%s/tab %02d/file [%03d].txt"):format(root, i, j))
        files[i][j], layout[i][j] = b, api.nvim_buf_get_name(b)
    end
end
-- Rotate half the hidden files to the next tab, keeping each displayed file in place.
local rotated = vim.deepcopy(layout)
for i = 1, 10 do
    for j = 51, 100 do
        rotated[i][j] = layout[i % 10 + 1][j]
    end
end
local states = { session.serialize_state(), vim.json.encode({ cache = rotated }) }
local stats = {}
local phase
local group = api.nvim_create_augroup("ScopeStress", {})
api.nvim_create_autocmd({ "BufAdd", "BufDelete" }, {
    group = group,
    callback = function(e)
        if phase then
            phase[e.event] = phase[e.event] + 1
        end
    end,
})

local function measure(key, fn, ...)
    local row = stats[key]
    if not row then
        row = { samples = {}, count = 0, BufAdd = 0, BufDelete = 0 }
        for i = 1, cycles do
            row.samples[i] = 0
        end
        stats[key] = row
    end
    phase = row
    local start = vim.uv.hrtime()
    local result = fn(...)
    local elapsed = vim.uv.hrtime() - start
    row.count = row.count + 1
    row.samples[row.count] = elapsed / 1e6
    phase = nil
    return result
end

local function include_all()
    return true
end

local function cycle(i)
    local index = (i - 1) % 10 + 1
    local active = tabs[index]
    local target = i % 2 + 1
    assert(measure("changed", session.deserialize_state, states[target]))
    assert(measure("retained", session.deserialize_state, states[target]))
    measure("switch", api.nvim_set_current_tabpage, active)
    assert(#measure("active", scope.buffers) == 100)
    assert(#measure("inactive", scope.buffers, tabs[index % 10 + 1]) == 100)
    local owners = measure("owners", picker.owners)
    -- Verify all owners and live flags outside the timed region. Files
    -- 51..100 in the rotated layout belong to the preceding tab.
    for t, list in ipairs(files) do
        for j, b in ipairs(list) do
            local expected = target == 2 and j > 50 and tabs[(t + 8) % 10 + 1] or tabs[t]
            assert(owners[b] == expected and (vim.fn.buflisted(b) == 1) == (active == expected))
        end
    end
    measure("capture", session.serialize_state)
    assert(measure("reconcile", scope.reconcile, include_all))
    vim.cmd("tab sb")
    vim.cmd("tabmove -1") -- Make the original tab the next one when this copy closes.
    measure("close", vim.cmd.tabclose)
    assert(api.nvim_get_current_tabpage() == active)
    -- Include deferred deletion checks before sampling retained memory.
    local drained = false
    vim.schedule(function()
        drained = true
    end)
    assert(vim.wait(1000, function()
        return drained
    end, 1))
    assert(#api.nvim_list_tabpages() == 10 and #api.nvim_list_bufs() == 1000)
    local live = scope.snapshot()
    for tab, group in pairs(live) do
        assert(#group == 100)
        local seen = {}
        for _, buf in ipairs(group) do
            assert(not seen[buf] and owners[buf] == tab, "wrong ownership after closing the temporary tab")
            seen[buf] = true
        end
    end
    for tab in pairs(core.cache) do
        assert(live[tab], "closed tab remained cached")
    end
end

local function sample(i)
    collectgarbage("collect")
    collectgarbage("collect")
    local lua_kib = collectgarbage("count")
    local rss_kib = vim.uv.resident_set_memory() / 1024
    local registered = #api.nvim_get_autocmds({ group = "ScopeAU" })
    local total = #api.nvim_get_autocmds({})
    local entries = 0
    for _, bufs in pairs(core.cache) do
        entries = entries + #bufs
    end
    assert(entries == 1000)
    io.write(
        ("cycle=%d lua_KiB=%.1f rss_KiB=%.0f scope_handlers=%d all_handlers=%d cached=%d\n"):format(
            i,
            lua_kib,
            rss_kib,
            registered,
            total,
            entries
        )
    )
    return registered, total
end

-- Warm the JIT and preallocate the counters before measuring retained memory.
for i = 1, 10 do
    cycle(i)
end
for _, row in pairs(stats) do
    row.count, row.BufAdd, row.BufDelete = 0, 0, 0
end
local registered, total = sample(0)
for i = 1, cycles do
    cycle(i)
    if i % (cycles / 4) == 0 then
        local now, all = sample(i)
        assert(registered == now and total == all)
    end
end
for _, key in ipairs({
    "active",
    "inactive",
    "owners",
    "capture",
    "reconcile",
    "retained",
    "changed",
    "switch",
    "close",
}) do
    local r = stats[key]
    local samples = r.samples
    assert(r.count == cycles)
    if vim.env.SCOPE_STRESS_SAMPLES then
        io.write("samples ", key, " ", table.concat(samples, " "), "\n")
    end
    table.sort(samples)
    io.write(
        ("%-10s n=%d median=%.5f p95=%.5f min=%.5f max=%.5f ms BufAdd=%d BufDelete=%d\n"):format(
            key,
            r.count,
            (samples[cycles / 2] + samples[cycles / 2 + 1]) / 2,
            samples[cycles * 95 / 100],
            samples[1],
            samples[cycles],
            r.BufAdd,
            r.BufDelete
        )
    )
end
assert(stats.retained.BufAdd + stats.retained.BufDelete == 0)
assert(stats.changed.BufAdd == 50 * cycles and stats.changed.BufDelete == 50 * cycles)
assert(stats.reconcile.BufAdd + stats.reconcile.BufDelete == 0)
assert(stats.switch.BufAdd == 100 * cycles and stats.switch.BufDelete == 100 * cycles)

-- Wiping an unlisted buffer need not fire BufDelete. Check the raw inactive
-- snapshot as public queries intentionally hide invalid handles.
local tab = tabs[1]
local initial = #core.cache[tab]
for _ = 1, 100 do
    local b = api.nvim_create_buf(false, false)
    assert(scope.add(b, tab))
    api.nvim_buf_delete(b, { force = true })
end
io.write("dead IDs retained after 100 inactive wipes = ", #core.cache[tab] - initial, "\n")
assert(#core.cache[tab] == initial, "wiped buffer IDs remained in the inactive tab")
