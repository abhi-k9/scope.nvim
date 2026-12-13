# Scope.nvim

Scope gives each Neovim tab page its own list of buffers. Use `:ls`, `:bnext`, and `:bprevious` to browse the files in the active tab. Splits in a tab share its list. Opening the same buffer in two tabs shares the edits between them.

<img width="928" height="496" alt="Switching between two tabs and cycling through each tab's buffers" src="https://github.com/user-attachments/assets/35e952db-1f00-4be0-98cd-fc50cfbcf5e2" />

This is the maintained fork of [tiagovla/scope.nvim](https://github.com/tiagovla/scope.nvim).

## Installation

Scope supports Neovim **0.12.x and 0.13.x**. The minimum version is 0.12.0.

With lazy.nvim, load Scope at startup so it sees the first tab change.

```lua
{ "abhi-k9/scope.nvim", lazy = false, opts = {} }
```

With another package manager, install `abhi-k9/scope.nvim` and call `require("scope").setup()` in your configuration.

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

Use `:tab sb 3` to share buffer 3 by number, or `:tab split other.lua` to start a tab with a different file. Use **Ctrl-W T** to move a split to a new tab. If another split still shows the file, both tabs keep it.

## Find a file across tabs

Run `:ScopeList!` to open a keyboard overview. Each row starts with a tab number, status flags and a buffer ID. The right side shows the path, keeping the filename visible on a narrow screen. Use `:ScopeList` for full paths in a text report.

```text
*1 + h [3] ~/src/server/index.lua
 2  =  [4] ~/src/client/index.lua
 3  =h [4] ~/src/client/index.lua
```

`*` marks the current tab, `+` unsaved changes, `=` a shared buffer and `h` a file hidden in that tab. Buffer 4 above is visible in tab 2 and hidden in tab 3. Editing it in either tab changes the same document.

| Key | Action |
| --- | --- |
| `j` / `k`, arrows | Select a row. |
| Enter | Visit its tab and focus an existing split if possible. |
| `m` / `c` | Move or copy membership. Pick the destination tab and press Enter. Copying shares edits and leaves the file on disk alone. |
| `?` / `r` | Toggle help or refresh the list. |
| Esc / `q` | Back out of a choice or close the overview. |

Moving the last listed buffer shares it so the source stays usable. Moving from another tab takes you to that source tab. To bind the overview without a picker plugin, add the following after setup.

```lua
vim.keymap.set("n", "<leader>bo", "<cmd>ScopeList!<cr>", { desc = "Tab and buffer overview" })
```

## Commands

| Command | Effect |
| --- | --- |
| `:ScopeList` | Show the scoped buffers for each tab, with tab numbers, buffer numbers, and filenames. |
| `:ScopeList!` | Visit, move or share buffers in the native overview. |
| `:ScopeMoveBuf [tab_nr]` | Move the current listed buffer to another tab by its displayed number. Omit the number to get a prompt. When only one listed buffer remains in the source tab, both tabs keep it. |
| `:ScopeSaveState` | Store a snapshot of the tab scopes in `g:ScopeState` before saving a session. |
| `:ScopeLoadState` | Apply `g:ScopeState` after restoring a session's tabs. |

To close a buffer within its scope, use the Lua helper. For example, this mapping asks before quitting the final tab.

```lua
vim.keymap.set("n", "<leader>bd", function()
    require("scope.core").close_buffer({ ask = true })
end, { desc = "Close scoped buffer" })
```

The helper accepts `buf` (default current buffer), `ask` (default false), and `force` (default false). It removes a shared buffer from this tab and deletes a buffer owned only by this tab. Closing the last listed buffer closes the tab. On the final tab, Neovim's usual unsaved-change checks apply unless you pass `force = true`.

When another listed buffer is available, moving or closing a file replaces it in every split that shows it in the source tab. Other tabs keep their views and edits. If hiding the last view would unload, delete or wipe a buffer during a move or shared close, Scope warns and keeps it open. For command and option details, see `:help scope.nvim`.

An explicit `:bdelete` removes the buffer from all groups. Closing a tab keeps otherwise unowned, modified file buffers and unnamed drafts reachable in the surviving tab. Save your edits before quitting. A session stores filenames only.

## Lua integrations

Use stable tab handles with the public functions. Query results are copies. Use `add` to share an existing buffer and `move` to transfer it from the active tab.

```lua
local scope = require("scope")
local tabs = vim.api.nvim_list_tabpages()
vim.print(scope.snapshot())
local here = scope.buffers()
if tabs[2] and here[1] then
    scope.add(here[1], tabs[2])
end
```

See `:help scope-lua-api` for return values and `:help scope-session-api` for filtering, cancellation and `scope.reconcile()`. The active tab uses Neovim's live list, including hidden listed files.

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

Scope calls `pre_tab_leave` before collecting the outgoing list and `post_tab_leave` after unlisting it. In the destination, `pre_tab_enter` and `post_tab_enter` surround relisting. The close hooks `pre_tab_close` and `post_tab_close` surround cache cleanup during `TabClosed`. See `:help scope-hooks` for session and deletion behavior.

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

To automate the last step, set `restore_state = true` in Scope's setup options. Scope applies the saved groups once per native session load. It clears the previous snapshot on `SessionLoadPre` so a session without metadata can use Neovim's own list.

If your session manager handles restoration, leave `restore_state` at its default of `false` and use the following hooks. Keep `globals` in `sessionoptions` when configuring the manager.

| Session manager | Options in the manager's setup |
| --- | --- |
| auto-session | `pre_save_cmds = { "ScopeSaveState" }`, `post_restore_cmds = { "ScopeLoadState" }` |
| nvim-possession | `save_hook = function() vim.cmd.ScopeSaveState() end`, `post_hook = function() vim.cmd.ScopeLoadState() end` |

nvim-possession's `update()` calls `save_hook`, but `new()` bypasses it. On Neovim 0.13, `new()` can also fail with `invalid key to 'next'`. To create a session on either supported version, save it directly in the manager's session directory. Adjust the example if you changed `sessions.sessions_path`. [nvim-possession implementation](https://github.com/gennaro-tedesco/nvim-possession/blob/559940aa77f7b78e6c2df49f4bb5233bb60f5df3/lua/nvim-possession/init.lua#L32-L64)

```lua
local sessions = vim.fn.stdpath("data") .. "/sessions/"
vim.fn.mkdir(sessions, "p")
vim.cmd.ScopeSaveState()
vim.cmd.mksession({ args = { sessions .. "work.vim" } })
```

Run this once with your tabs open. Load `work.vim` from the manager's session list to make it the current session for future updates. See `:help scope-session-api` for custom managers that store session data separately.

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

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| A bufferline shows files from other tabs | Compare `:ls` with `:ls!`. Configure the bufferline to show listed buffers and refresh it in `post_tab_enter` if needed. |
| A file explorer shows the same tree in every tab | Scope tracks buffer membership. The explorer owns its tree, root directory, and windows. Check its per-tab settings and use `:tcd` for a tab-local directory. |
| A restored tab is missing files | Check `:set sessionoptions?` for `globals` and `tabpages`. Verify that the session file contains `ScopeState` and that the manager restores tabs in their saved order. |
| A custom session hook sees `deserialize_state()` return `false` | Skip the remaining work for that restore. Another restore, a tab change or a file renamed or deleted during a callback can interrupt it. See `:help scope-session-api`. |
| A restore callback runs twice | Choose one restore path. Use either Scope's automatic restore or the manager's post-load hook. Normal tab switches while rebuilding windows also run tab hooks. |

## Development

To run Scope from a checkout, trace a tab switch through the event handlers, or find the spec for a change, start with the [contributor guide](CONTRIBUTING.md).
