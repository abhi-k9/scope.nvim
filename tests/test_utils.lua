local M = {}
local temp_dir
local sessionoptions

-- Compare lists of buffer IDs or filenames without reordering the live cache.
function M.assert_members(members, expected, label)
    assert.is_not_nil(members, "missing list for " .. label)
    local actual = vim.list_slice(members)
    local wanted = vim.list_slice(expected)
    table.sort(actual)
    table.sort(wanted)
    assert.same(wanted, actual, "buffer membership does not match in " .. label)
end

-- Native Windows session scripts can mix forward slashes from :mksession
-- with backslashes from the expanded home directory. Keep all other bytes.
function M.comparable_path(path)
    if vim.fn.has("win32") == 1 then
        return (path:gsub("\\", "/"))
    end
    return path
end

function M.assert_cache(tab, expected, label)
    local core = require("scope.core")
    assert.is_not_nil(core.cache[tab], "missing cache for " .. label)
    local buffers = core.cache[tab]
    local names = {}
    for _, buf in ipairs(buffers) do
        assert.is_true(vim.api.nvim_buf_is_valid(buf), "invalid cached buffer in " .. label)
        names[#names + 1] = M.comparable_path(vim.api.nvim_buf_get_name(buf))
    end
    M.assert_members(names, vim.tbl_map(M.comparable_path, expected), label)
end

function M.temp_file(name, lines)
    local path = vim.fn.fnamemodify(temp_dir .. "/" .. name, ":p")
    assert.equals(0, vim.fn.writefile(lines or { "" }, path), "could not create temp file: " .. path)
    return path
end

-- Session round-trip tests reuse the files on disk but need fresh buffers and an empty Scope cache.
-- Also used by setup/teardown. Closing tabs can fire handlers, so clear the cache afterwards.
function M.reset_nvim_session()
    vim.cmd("silent! tabonly!")
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(buf) then
            pcall(vim.api.nvim_buf_delete, buf, { force = true })
        end
    end
    local core = require("scope.core")
    core.invalidate()
    core.cache = {}
    core.last_tab = 0
    vim.g.ScopeState = nil
    vim.cmd("enew!")
end

function M.setup()
    temp_dir = vim.fn.tempname()
    assert.equals(1, vim.fn.mkdir(temp_dir, "p"), "could not create temp directory")
    -- Neovim resolves the macOS /var symlink in buffer names. Resolve just
    -- the fixture directory so filename assertions still compare exact bytes.
    temp_dir = assert(vim.uv.fs_realpath(temp_dir))
    sessionoptions = vim.o.sessionoptions
    M.group = vim.api.nvim_create_augroup("ScopeTest", {})
    require("scope").setup({ restore_state = false, hooks = {} })
    M.reset_nvim_session()
end

function M.teardown()
    -- Drop test callbacks before cleanup itself fires tab and buffer events.
    vim.api.nvim_del_augroup_by_id(M.group)
    require("scope").setup({ restore_state = false, hooks = {} })
    vim.o.sessionoptions = sessionoptions
    M.reset_nvim_session()
    vim.fn.delete(temp_dir, "rf")
end

return M
