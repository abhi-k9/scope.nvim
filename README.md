# Scope.nvim

Scope gives each Neovim tab page its own list of buffers. Use `:ls`, `:bnext`, and `:bprevious` to browse the files in the active tab. Splits in a tab share its list. Opening the same buffer in two tabs shares the edits between them.

<img width="928" height="496" alt="Switching between two tabs and cycling through each tab's buffers" src="https://github.com/user-attachments/assets/35e952db-1f00-4be0-98cd-fc50cfbcf5e2" />

This is the maintained fork of [tiagovla/scope.nvim](https://github.com/tiagovla/scope.nvim).

## Installation

With lazy.nvim, load Scope at startup so it sees the first tab change.

```lua
{ "abhi-k9/scope.nvim", lazy = false, opts = {} }
```

With another package manager, install `abhi-k9/scope.nvim` and call `require("scope").setup()` in your configuration. The commands below require Neovim 0.7 or newer. Neovim 0.6 has basic tab scoping through autocommands.

## Try it in two tabs

Starting in a fresh Neovim instance with Scope enabled, run these commands one at a time.

```vim
:edit app.lua
:edit notes.md
:tabnew test.lua
:ScopeList
:tabprevious
:ScopeMoveBuf 2
:tabnext
:ls
```

The first `:ScopeList` shows `app.lua` and `notes.md` in tab 1 and `test.lua` in tab 2. Back in tab 1, `:ScopeMoveBuf 2` moves the current buffer, `notes.md`. The final `:ls` in tab 2 shows `test.lua` and `notes.md`. To share the current buffer with a new tab, use `:tab sb`.

## Commands

| Command | Effect |
| --- | --- |
| `:ScopeList` | Show the scoped buffers for each tab, with tab numbers, buffer numbers, and filenames. |
| `:ScopeMoveBuf [tab_nr]` | Move the current listed buffer to another tab by its displayed number. Omit the number to get a prompt. When only one listed buffer remains in the source tab, both tabs keep it. |
| `:ScopeSaveState` | Store a snapshot of the tab scopes in `g:ScopeState` before saving a session. |
| `:ScopeLoadState` | Apply `g:ScopeState` after restoring a session's tabs. |

To close a buffer within its scope, use the Lua helper. For example, this mapping asks before quitting the final tab.

```lua
vim.keymap.set("n", "<leader>bd", function()
    require("scope.core").close_buffer({ ask = true })
end, { desc = "Close scoped buffer" })
```

The helper accepts `buf` (default current buffer), `ask` (default false), and `force` (default false). It removes a shared buffer from this tab and deletes a buffer owned only by this tab. Closing the last listed buffer closes the tab. On the final tab, Neovim's usual unsaved-change checks apply unless you pass `force = true`. For command and option details inside Neovim, use `:help scope.nvim`.

## Hooks

Use `hooks` in your setup options to run Lua functions around Scope's tab handlers. For example, a status line can refresh once Scope has restored the active buffer list.

```lua
require("scope").setup({
    hooks = {
        post_tab_enter = function()
            vim.cmd("redrawstatus")
        end,
    },
})
```

The available pairs are `pre_tab_enter` / `post_tab_enter`, `pre_tab_leave` / `post_tab_leave`, and `pre_tab_close` / `post_tab_close`. The close hooks surround cache cleanup during Neovim's `TabClosed` event.

## Telescope

After setting up Telescope and Scope, load the extension and run `:Telescope scope buffers`.

```lua
require("telescope").load_extension("scope")
```

Press **Enter** to open the selected buffer in a tab that owns it. If the current tab owns it, you stay there. Press **Ctrl-W** to open the selection in the current window, adding it to this tab's scope. For a project-local picker, use `:Telescope scope buffers cwd_only=true`.

## Sessions

### Native sessions and session managers

Scope remembers which named buffers belong to each tab, including files hidden behind another buffer. Neovim or your session manager recreates the tab layout. Write edited files before quitting if you want their contents on disk.

Add these session options to your configuration. `globals` lets `:mksession` write Scope's snapshot, and appending keeps your other session options.

```lua
vim.opt.sessionoptions:append({ "buffers", "tabpages", "globals" })
```

1. Run `:ScopeSaveState`, then `:mksession! Session.vim`.
2. In the next Neovim instance, load Scope, run `:source Session.vim`, then `:ScopeLoadState`.

To automate the last step, set `restore_state = true` in Scope's setup options. It loads the scope on `SessionLoadPost`. When using a session manager, you can instead set its save and restore hooks as shown below.

| Session manager | Options in the manager's setup |
| --- | --- |
| auto-session | `pre_save_cmds = { "ScopeSaveState" }`, `post_restore_cmds = { "ScopeLoadState" }` |
| nvim-possession | `save_hook = function() vim.cmd("ScopeSaveState") end`, `post_hook = function() vim.cmd("ScopeLoadState") end` |

For a custom session manager, see `:help scope-session-api` for the Lua save and restore sequence, including how hidden files and shared buffers are restored.

### Resession.nvim

Enable the Scope extension in Resession for full-editor sessions. Its default buffer filter skips unlisted files, including files scoped to an inactive tab. This filter includes named files and help buffers in every tab.

```lua
require("resession").setup({
    extensions = { scope = {} },
    buf_filter = function(buf)
        local kind = vim.bo[buf].buftype
        return kind == "help"
            or ((kind == "" or kind == "acwrite") and vim.api.nvim_buf_get_name(buf) ~= "")
    end,
})
```

## Development

Run the headless test suite from the repository root with Neovim and a checkout of plenary.nvim. Adjust the runtime path to your Plenary checkout.

```sh
nvim --headless -u NONE -i NONE --cmd 'set rtp+=../plenary.nvim' \
  -c 'runtime plugin/plenary.vim' -c 'PlenaryBustedDirectory tests'
stylua --check lua tests
```

Set `TELESCOPE_PATH` to the absolute path of a compatible Telescope checkout to include the picker integration test.

For changes to session handling, run just `:PlenaryBustedFile tests/session_spec.lua`. It includes a round trip for `hidden 100%.txt` with fresh buffer and tab handles.
