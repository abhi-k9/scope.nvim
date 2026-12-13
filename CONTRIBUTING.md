# Working on Scope.nvim

## Run the checkout

Use Neovim 0.12.x or 0.13.x to run the checkout. Scope's minimum is 0.12.0. When changing Neovim API calls or event handling, run the affected specs on both supported release lines. Plenary supplies the test runner, and Telescope is optional for its picker spec.

```sh
git clone https://github.com/abhi-k9/scope.nvim.git
git clone --depth 1 https://github.com/nvim-lua/plenary.nvim.git
cd scope.nvim
nvim -u NONE -i NONE --cmd "lua vim.opt.runtimepath:prepend(vim.fn.getcwd())" -c "lua require('scope').setup()"
```

This starts Neovim with the local checkout and your personal configuration disabled. Try `:edit first.lua`, `:tabnew second.lua`, then `:tabprevious`. Run `:ls` to see the active tab's listed buffers and `:ScopeList` to inspect membership across both tabs. Use `:autocmd ScopeAU` to see which handlers Scope registered.

## Follow a tab switch

Start in [init.lua](lua/scope/init.lua), where `setup()` connects Neovim events to the handlers in [core.lua](lua/scope/core.lua).

1. **While editing**, the active tab's list lives in Neovim's `buflisted` flags. Opening a buffer from an inactive tab by number can add it to the active tab too. Both tabs then refer to the same buffer ID and its edits.
2. **On `TabLeave`**, Scope collects the listed IDs into `core.cache[tab_handle]` before unlisting them. Changing tabs can leave a file hidden and still loaded. A native `:bdelete` fires `BufDelete` while the ID is still listed. Scope's visibility changes fire it after unlisting. Wiping an already unlisted file can skip that event, so `BufWipeout` removes the stale ID.
3. **On `TabEnter`**, Scope relists the valid buffers in the destination's snapshot. To inspect the live active list, use `require("scope.utils").get_valid_buffers()`. To update its cache entry without firing the tab hooks, use `core.revalidate()`.

Tab handles remain stable across `:tabmove`. The number a user sees in `:tabs` can change. Commands resolve display numbers to handles, while session files store groups in display order so they can be restored into a new process. A buffer can belong to multiple groups.

### Event ordering to watch

- A hidden file read by `bufload()` can fire `BufEnter` in a temporary window. Check `win_gettype()` before adopting that file or counting it as a visible owner.
- `:tab sb N`, `:tab split file`, and `:tab help` can fire `TabNewEntered` while the new window still displays the source file. The first `BufEnter` in that window can replace this temporary view. A plain `:tab sb` keeps the file. In scripts, use `vim.schedule()` for a subsequent edit in that window if you want to keep both files. An immediate replacement in the same event-loop turn looks like a single `:tab split file` command.
- Moving or closing a buffer changes every source split showing it. A window switch can wipe a buffer before the next line of Lua. Recheck the handle before touching its options.
- `:bdelete` can close a tab before unlisting the shared file. The deferred recovery in `core.lua` uses the closed tab's snapshot only while the surviving tab still shows the empty replacement.

### Follow a session load

Native sessions run `:doautoall SessionLoadPre`, assign globals, rebuild windows, then run `:doautoall SessionLoadPost`. Each event can fire for several buffers. Scope clears stale metadata before globals load and applies one snapshot per native load.

In `session.lua`, validate every group before resolving filenames. `bufadd()` can trigger `BufNew`, and changing `buflisted` can trigger `BufDelete` or `BufAdd`. Those callbacks can move tabs or restore another session synchronously. Check cache identity and tab ownership before continuing. Keep the test that restores a literal filename into fresh handles when changing this code.

A nested restore can finish during a tab switch. Publishing a new cache cancels older loops and deferred repairs. The remaining `BufEnter` still belongs to the old switch and must respect the new ownership. A real `BufLeave` ends this protection so a later visit can share the same file. A session capture during relisting reads live flags without overwriting the pending group.

The host supplies pure filters. Keep terminal URI, project and filetype policies outside Scope. A restore indexes exact live names once, falls back to literal `bufadd()` on misses and checks ownership after callbacks. If a tab reorder interrupts a transfer, rescue unowned edits without rolling back a newer restore.

The supported integration functions are listed in `:help scope-lua-api`. The cache, event handlers, and picker helpers are internal implementation details.

## Find the code and its tests

| If you are changing… | Start here | Exercise it with |
| --- | --- | --- |
| Setup, options, or hooks | [init.lua](lua/scope/init.lua), [config.lua](lua/scope/config.lua) | `tests/cache_spec.lua`, `tests/session_spec.lua` |
| Tab membership, moving a window, or `:ScopeMoveBuf` | [core.lua](lua/scope/core.lua) | `tests/cache_spec.lua`, `tests/new_tab_spec.lua`, `tests/move_buffer_spec.lua` |
| Closing a buffer or recovering from `:bdelete` | [core.lua](lua/scope/core.lua) | `tests/close_buffer_spec.lua`, `tests/shared_buffer_spec.lua` |
| Session JSON, literal filenames, or Resession's payload | [session.lua](lua/scope/session.lua), [utils.lua](lua/scope/utils.lua), [Resession extension](lua/resession/extensions/scope.lua) | `tests/session_spec.lua` covers Scope's save and restore API |
| Nested events, interrupted restores and callback registration | [Core](lua/scope/core.lua), [Session](lua/scope/session.lua) | `tests/ownership_spec.lua` |
| Public membership and reconciliation | [Membership](lua/scope/membership.lua), [API exports](lua/scope/init.lua) | `tests/membership_spec.lua`, `tests/restore_policy_spec.lua` |
| Interactive and text reports | [Overview](lua/scope/overview.lua), [Picker data](lua/scope/picker.lua) | `tests/overview_spec.lua` |
| Cross-tab picking, filtering, or selection | [Picker data](lua/scope/picker.lua), [Telescope extension](lua/telescope/_extensions/scope.lua) | `tests/telescope_spec.lua` |

## Run tests

From the repository root, run one spec in a fresh Neovim process. Substitute the relevant spec path from the table.

```sh
nvim --headless -u NONE -i NONE --cmd "set rtp+=.,../plenary.nvim" -c "lua require('plenary.busted').run('tests/cache_spec.lua')"
```

To run the whole suite, let Plenary start a clean Neovim process for each spec file. Set `TELESCOPE_PATH` to the absolute path of a compatible Telescope checkout to include the picker test. With Telescope unavailable, that spec reports pending.

```sh
nvim --headless -u NONE -i NONE --cmd "set rtp+=../plenary.nvim" -c "runtime plugin/plenary.vim" -c "PlenaryBustedDirectory tests { minimal_init = 'NONE' }"
stylua --check lua tests scripts
```

Use `test_utils.setup` and `test_utils.teardown` around each new case. They provide temporary files and reset tabs, buffers, Scope's cache, hooks, restore option, and `sessionoptions`. Register test autocommands with `group = test_utils.group` for automatic cleanup. Trigger changes with real editor commands so Neovim supplies the event order. For membership bugs, assert the cached owners and the live `buflisted` flags after switching back. [Test helpers](tests/test_utils.lua)

CI runs every spec with Telescope on Linux, macOS, and Windows using Neovim 0.12.6 and 0.13.0. An additional Linux job checks 0.12.0. The workflow pins Plenary and Telescope revisions so you can reproduce the same environment locally. [Test workflow](.github/workflows/test.yml)

The README contains the user walkthrough. Neovim's command, option, and session API reference lives in [doc/scope.txt](doc/scope.txt).


## Benchmark the same workload across revisions

For 100 restore, switch and close cycles with 1,000 buffers, run
`nvim --headless -u NONE -n -i NONE -l scripts/stress.lua`.
The [stress test guide](scripts/stress.md) explains the paired timing,
visibility, memory and stale-ID checks and records results for both supported
release lines.

From the checkout under test, point the command at the same copy of
[scripts/benchmark.lua](scripts/benchmark.lua) for both revisions. Run with
the same Neovim binary and disposable XDG paths.

```sh
for count in 100 500 1000; do
    nvim --headless -u NONE -i NONE -l scripts/benchmark.lua "$count"
done
```

Columns are buffer count, one tab switch, building the preferred-owner map
for all buffers, JSON capture and restoring the same JSON, in milliseconds.
Each run warms up twice, takes the median of 11 samples and checks actual
membership before and after. Ten tabs have equal numbers of named buffers.
This measures warm restores with matching IDs and paths. It excludes disk
reads, editor startup, user plugins and window reconstruction.

Linux, Neovim 0.13.0, median of three alternating runs. Each cell shows
`0342fc3` → `d7ea8c0`. Timing varies with hardware and editor hooks.

| Buffers | Switch | Owner map | Capture | Warm restore |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 0.1253 → 0.1388 | 0.0140 → 0.0150 | 0.0334 → 0.0326 | 0.6840 → 0.1190 |
| 500 | 0.6205 → 0.6559 | 0.0683 → 0.0664 | 0.1507 → 0.1510 | 6.4963 → 0.3524 |
| 1,000 | 1.1713 → 1.3137 | 0.1306 → 0.1338 | 0.3073 → 0.3110 | 21.7375 → 0.6675 |

The exact-name index avoids a native buffer search for every existing path.
Switching costs slightly more with explicit deletion tracking and callback
checks. Keep those checks when experimenting with the list update loop.
