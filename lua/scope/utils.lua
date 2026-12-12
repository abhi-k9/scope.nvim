local U = {}

---Return the live listed buffer IDs, including listed buffers with no window.
---TabLeave scans every buffer, so use the native buflisted() predicate for this hot path.
---@return integer[]
function U.get_valid_buffers()
    local ids = {}
    local buflisted = vim.fn.buflisted
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if buflisted(buf) == 1 then
            ids[#ids + 1] = buf
        end
    end
    return ids
end

---Convert a cached group to session names. Wiped IDs can remain in an inactive tab's snapshot.
---@param buf_nums integer[]
---@return string[] names Unnamed buffers contribute an empty string, which restore skips.
function U.get_buffer_names(buf_nums)
    local buf_names = {}
    for _, buf in ipairs(buf_nums) do
        if vim.api.nvim_buf_is_valid(buf) then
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

---Resolve one tab's saved names in order, skipping unnamed entries and duplicate IDs.
---Pass literal filenames, including spaces and percent signs, directly to bufadd().
---It may fire BufNew while creating an unloaded buffer.
---@param buf_names string[]
---@return integer[] buffers
function U.get_buffer_ids(buf_names)
    U.validate_buffer_names(buf_names)
    local ids = {}
    local seen = {}
    for _, name in ipairs(buf_names) do
        if name ~= "" then
            -- bufadd() reuses an existing buffer or creates an unloaded, unlisted one.
            local buf = vim.fn.bufadd(name)
            assert(buf > 0, "Scope: could not restore buffer " .. name)
            if not seen[buf] then
                ids[#ids + 1] = buf
                seen[buf] = true
            end
        end
    end
    return ids
end

---Preserve the original no-return contract for integrations that only create buffers.
---@deprecated Use get_buffer_ids instead.
---@param buf_names string[]
function U.open_bufs_if_closed(buf_names)
    U.get_buffer_ids(buf_names)
end

return U
