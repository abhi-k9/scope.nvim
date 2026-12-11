local config = require("scope.config")
local core = require("scope.core")
local session = require("scope.session")

local M = {}

---Register tab tracking before opening tabs or loading a session.
---@param overrides? scope.Config
function M.setup(overrides)
    assert(vim.fn.has("nvim-0.12") == 1, "scope.nvim requires Neovim 0.12 or newer")
    config.setup(overrides)

    -- Recreating the named group clears old callbacks when setup() runs again.
    local group = vim.api.nvim_create_augroup("ScopeAU", {})
    vim.api.nvim_create_autocmd("BufEnter", { group = group, callback = core.on_buf_enter })
    vim.api.nvim_create_autocmd("TabEnter", { group = group, callback = core.on_tab_enter })
    vim.api.nvim_create_autocmd("TabLeave", { group = group, callback = core.on_tab_leave })
    vim.api.nvim_create_autocmd("TabClosed", { group = group, callback = core.on_tab_closed })
    vim.api.nvim_create_autocmd("TabNewEntered", { group = group, callback = core.on_tab_new_entered })
    vim.api.nvim_create_user_command("ScopeSaveState", session.save_state, {})
    vim.api.nvim_create_user_command("ScopeLoadState", session.load_state, {})
    vim.api.nvim_create_user_command("ScopeList", core.print_summary, {})
    if config.restore_state then
        vim.api.nvim_create_autocmd("SessionLoadPost", { group = group, callback = session.load_state })
    end
    vim.api.nvim_create_user_command("ScopeMoveBuf", core.move_current_buf, { nargs = "?" })
end

return M
