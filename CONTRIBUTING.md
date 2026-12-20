# Working on Scope.nvim

## Run a clean checkout

Use Neovim 0.12.0 or newer on the 0.12 or 0.13 release line. Clone the test dependencies beside the plugin. Plenary runs the tests. Telescope and Resession are optional for local development.

```sh
git clone https://github.com/abhi-k9/scope.nvim.git
git clone --depth 1 https://github.com/nvim-lua/plenary.nvim.git
git clone --depth 1 https://github.com/nvim-telescope/telescope.nvim.git
git clone --depth 1 https://github.com/stevearc/resession.nvim.git
cd scope.nvim
nvim -u NONE -i NONE -n --cmd "set rtp+=." -c "lua require('scope').setup()"
```

Try the [two-tab walkthrough](README.md#try-it-in-two-tabs). Compare `:ls` with `:ScopeList` and inspect the registered handlers with `:autocmd ScopeAU`. Run `:helptags doc` to index the [help file](doc/scope.txt) in a fresh checkout.

## Test a change

Run from the repository root. The [workflow](.github/workflows/test.yml) pins the dependency revisions and Neovim archives for reproducible tests. It covers Linux, macOS and Windows, with an extra minimum-version job on Linux.

```sh
export TELESCOPE_PATH="$(cd ../telescope.nvim && pwd)"
export RESESSION_PATH="$(cd ../resession.nvim && pwd)"
for spec in tests/*_spec.lua; do
    SCOPE_SPEC="$spec" nvim --headless -u NONE -i NONE -n --cmd "set rtp+=.,../plenary.nvim" \
        -c "lua require('plenary.busted').run(vim.env.SCOPE_SPEC)" || break
done
stylua --check lua tests scripts
nvim --headless -u NONE -i NONE -n -l scripts/stress.lua
```

For a single spec, replace `tests/*_spec.lua` with its path. Omit an optional plugin's export if you have no checkout. Its integration spec will report pending. Keep each spec in its own Neovim process. The [test helpers](tests/test_utils.lua) create temporary files and clear buffers and tabs between cases. Register test autocommands in `utils.group` and use real editor commands to exercise event order.

## Trace a change

| Area | Implementation | Specs under `tests/` |
| --- | --- | --- |
| Setup, commands and hooks | [init](lua/scope/init.lua), [config](lua/scope/config.lua) | `cache_spec.lua`, `ownership_spec.lua` |
| Tab changes and buffer lifetime | [core](lua/scope/core.lua) | `new_tab_spec.lua`, `move_buffer_spec.lua`, `close_buffer_spec.lua`, `shared_buffer_spec.lua` |
| Queries, shared ownership and reconciliation | [membership](lua/scope/membership.lua) | `membership_spec.lua`, `ownership_spec.lua` |
| Session format, paths and cancellation | [session](lua/scope/session.lua), [utils](lua/scope/utils.lua), [Resession](lua/resession/extensions/scope.lua) | `session_spec.lua`, `restore_policy_spec.lua`, `resession_spec.lua` |
| Reports, overview and selection | [overview](lua/scope/overview.lua), [picker](lua/scope/picker.lua), [Telescope](lua/telescope/_extensions/scope.lua) | `overview_spec.lua`, `telescope_spec.lua` |

- The active list comes from `buflisted`. `TabLeave` snapshots it under a stable tab handle before unlisting. `TabEnter` restores the destination. Session groups use display order because handles change across processes.
- A temporary autocmd window can enter a hidden file during `bufload()`. Several `:tab` commands also inherit the source window briefly. An immediate edit after `:tab sb` can look like a replacement. Schedule a separate edit with `vim.schedule()` to keep both files.
- Scope's visibility changes fire `BufDelete` after unlisting. Native deletion of a listed buffer fires it before unlisting. A wipe can skip that event entirely. Deleting a shared file may close a tab before the replacement exists.
- A callback can invalidate windows, buffers or an entire restore. Recheck ownership after callbacks. Reporting and capturing must leave the pending group intact. Keep integration predicates pure and assert the live list as well as inactive owners.

## Stress and timing

The [stress script](scripts/stress.lua) warms up for ten cycles, then runs 100 cycles on 1,000 named buffers in ten tabs. Each cycle changes and repeats a restore, switches tabs, captures and reconciles ownership, and closes a temporary tab. Assertions check owners, visibility events, handler counts and stale IDs. Memory and timing are diagnostics.

Set `SCOPE_STRESS_CYCLES=1000` for a longer run. Use `SCOPE_STRESS_SAMPLES=1` for raw timings. For comparisons, run the same script with the same editor and disposable XDG paths. Set `SCOPE_STRESS_RTP` to the checkout being measured and `SCOPE_STRESS_ROOT` to a fixed unused path for synthetic filenames.

For shorter measurements, run `nvim --headless -u NONE -i NONE -n -l scripts/benchmark.lua 1000`. The [benchmark](scripts/benchmark.lua) prints buffer count and median milliseconds for a tab switch, owner lookup, JSON capture and warm restore. The count must be a positive multiple of ten.
