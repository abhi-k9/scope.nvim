local U = {}

-- Some Neovim versions coerce fractional handles to integers. Never use
-- that conversion for a membership lookup or a destructive operation.
function U.valid_id(id)
    return type(id) == "number" and id > 0 and id % 1 == 0 and id <= 2147483647
end

function U.destructive_hide(policy)
    return policy == "wipe" or policy == "delete" or policy == "unload"
end

---Return the live listed buffer IDs, including listed buffers with no window.
---TabLeave scans every buffer, so use the native buflisted() predicate for this hot path.
---@return integer[]
function U.get_valid_buffers(buffers)
    local ids = {}
    local buflisted = vim.fn.buflisted
    for _, buf in ipairs(buffers or vim.api.nvim_list_bufs()) do
        if buflisted(buf) == 1 then
            ids[#ids + 1] = buf
        end
    end
    return ids
end

---Convert a cached group to session names. Wiped IDs can remain in an inactive tab's snapshot.
---@param buf_nums integer[]
---@return string[] names Unnamed buffers contribute an empty string, which restore skips.
function U.get_buffer_names(buf_nums, include)
    local buf_names = {}
    for _, buf in ipairs(buf_nums) do
        if vim.api.nvim_buf_is_valid(buf) and (not include or include(buf)) then
            buf_names[#buf_names + 1] = vim.api.nvim_buf_get_name(buf)
        end
    end
    return buf_names
end

---Check the whole group before bufadd() can create a partial set of buffers.
function U.validate_buffer_names(names)
    assert(vim.islist(names), "Scope: expected a list of buffer names")
    for _, name in ipairs(names) do
        assert(type(name) == "string" and not name:find("%z"), "Scope: expected a buffer name without NUL bytes")
    end
end

-- Build an exact-name index once per restore. bufadd() searches the
-- editor's buffer list for every call. Only misses need that search and
-- Neovim's native path handling (case folding, separators, aliases, etc.).
function U.resolver(current, include, buffers)
    local by_name = {}
    for _, buf in ipairs(buffers or vim.api.nvim_list_bufs()) do
        by_name[vim.api.nvim_buf_get_name(buf)] = buf
    end
    local may_have_changed = false
    local expected = {}
    local function resolve(names)
        local ids, seen = {}, {}
        for _, name in ipairs(names) do
            if name ~= "" and (not include or include(name)) then
                local buf = by_name[name]
                -- A previous BufNew callback could rename or wipe an indexed buffer.
                if
                    not buf
                    or (
                        may_have_changed
                        and (not vim.api.nvim_buf_is_valid(buf) or vim.api.nvim_buf_get_name(buf) ~= name)
                    )
                then
                    may_have_changed = true
                    buf = vim.fn.bufadd(name)
                    if current and not current() then
                        return nil
                    end
                    assert(buf > 0 and vim.api.nvim_buf_is_valid(buf), "Scope: could not restore buffer " .. name)
                    local actual = vim.api.nvim_buf_get_name(buf)
                    -- A BufNew handler may have renamed this very buffer. A
                    -- different spelling can also be a legitimate alias, so
                    -- ask Neovim whether the original path still resolves here.
                    if current and actual ~= name and (vim.fn.bufadd(name) ~= buf or not current()) then
                        return nil
                    end
                    by_name[name] = buf
                    expected[buf] = expected[buf] or actual
                end
                if not seen[buf] then
                    ids[#ids + 1] = buf
                    seen[buf] = true
                    expected[buf] = expected[buf] or name
                end
            end
        end
        return ids
    end

    -- A later callback can also invalidate a file resolved in an earlier
    -- group. Only recheck names across operations that can run callbacks.
    local function intact(after_events)
        if may_have_changed or after_events then
            for buf, name in pairs(expected) do
                if not vim.api.nvim_buf_is_valid(buf) or vim.api.nvim_buf_get_name(buf) ~= name then
                    return false
                end
            end
            may_have_changed = false
        end
        return true
    end
    return resolve, intact
end

---Resolve one group of literal names in order, skipping unnamed entries and duplicate IDs.
---@param buf_names string[]
---@return integer[] buffers
function U.get_buffer_ids(buf_names)
    U.validate_buffer_names(buf_names)
    return U.resolver()(buf_names)
end

---Preserve the original no-return contract for integrations that only create buffers.
---@deprecated Use get_buffer_ids instead.
---@param buf_names string[]
function U.open_bufs_if_closed(buf_names)
    U.get_buffer_ids(buf_names)
end

return U
