local config = require("scope.config")
local core = require("scope.core")
local session = require("scope.session")
local membership = require("scope.membership")

local M = {
    buffers = membership.buffers,
    snapshot = membership.snapshot,
    add = core.add,
    move = core.move_buf,
    reconcile = membership.reconcile,
}

local function move_current_buf(opts)
    if not vim.bo.buflisted then
        return
    end
    local arg = opts.args ~= "" and opts.args or vim.fn.input("Move buffer to tab: ")
    if arg == "" then
        return
    end
    local number = arg:match("^%d+$") and tonumber(arg)
    local target = number and vim.api.nvim_list_tabpages()[number]
    if not target then
        vim.notify("Scope: invalid target tab", vim.log.levels.ERROR)
        return
    end
    M.move(vim.api.nvim_get_current_buf(), target)
end

local function list(opts)
    local overview = require("scope.overview")
    if opts.bang then
        overview.open()
    else
        overview.print()
    end
end

---Register tab tracking before opening tabs or loading a session.
---@param overrides? scope.Config
function M.setup(overrides)
    assert(vim.fn.has("nvim-0.12") == 1, "scope.nvim requires Neovim 0.12 or newer")
    config.setup(overrides)
    core.invalidate()

    -- Recreating the named group clears old callbacks when setup() runs again.
    local group = vim.api.nvim_create_augroup("ScopeAU", {})
    vim.api.nvim_create_autocmd("BufLeave", { group = group, callback = core.on_buf_leave })
    vim.api.nvim_create_autocmd("BufEnter", { group = group, callback = core.on_buf_enter })
    vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, { group = group, callback = core.on_buf_delete })
    vim.api.nvim_create_autocmd("TabEnter", { group = group, callback = core.on_tab_enter })
    vim.api.nvim_create_autocmd("TabLeave", { group = group, callback = core.on_tab_leave })
    vim.api.nvim_create_autocmd("TabClosed", { group = group, callback = core.on_tab_closed })
    vim.api.nvim_create_autocmd("TabNewEntered", { group = group, callback = core.on_tab_new_entered })
    vim.api.nvim_create_user_command("ScopeSaveState", session.save_state, {})
    vim.api.nvim_create_user_command("ScopeLoadState", session.load_state, {})
    vim.api.nvim_create_user_command("ScopeList", list, { bang = true })
    vim.api.nvim_create_user_command("ScopeMoveBuf", move_current_buf, { nargs = "?" })

    -- :mksession runs SessionLoadPre before assigning saved globals, even for
    -- sessions with no Scope metadata. Clear the previous value for manual loads too.
    local restored = false
    vim.api.nvim_create_autocmd("SessionLoadPre", {
        group = group,
        callback = function()
            core.invalidate()
            vim.g.ScopeState = nil
            restored = false
        end,
    })
    if config.restore_state then
        vim.api.nvim_create_autocmd("SessionLoadPost", {
            group = group,
            callback = function()
                -- Native sessions use :doautoall, firing once per loaded buffer.
                -- Mark this load before running hooks that can trigger another event.
                if not restored then
                    restored = true
                    session.load_state()
                end
            end,
        })
    end
end

return M
