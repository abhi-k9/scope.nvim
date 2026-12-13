# Stress testing tab ownership

Run [stress.lua](stress.lua) in a disposable editor from the repository root.

```sh
nvim --headless -u NONE -n -i NONE -l scripts/stress.lua
```

The script creates 1,000 named buffers across ten tabs without writing the files. It warms up for ten cycles and measures the next 100. Each cycle moves half the hidden files to the preceding tab by restoring an alternating JSON layout, repeats the same restore, switches tabs, checks all owners and listed flags, captures a session and reconciles it. It then creates, moves and closes a temporary tab and waits for scheduled work. The close timer covers only the close command. A separate final probe wipes 100 unlisted buffers owned by an inactive tab.

CI passes `--verify` after the script name to fail if the wipe probe leaves stale IDs. Timing and RSS are diagnostics. For a longer run, set `SCOPE_STRESS_CYCLES` to a positive multiple of 100, such as 1000. The script records memory at the start and at each quarter of the run.

To compare revisions, use the same script, Neovim executable, empty working directory and disposable XDG paths. Set `SCOPE_STRESS_RTP` to an absolute directory containing the revision's `lua/` tree and `SCOPE_STRESS_ROOT` to a fixed unused absolute path for synthetic names. Reuse the same paths for each run. Set `SCOPE_STRESS_SAMPLES=1` to print the timings in execution order before sorting.

## Linux measurements

The pin was `3a7eeb591f75e7e478b5d9ebf00ddf94516a9a11`. The revised Lua tree was `a25272e6e2ec30539aae22a03b9bb5f7e9a9de3a`. Each version ran in four fresh processes in the order pin, revised, revised, pin. Match cycle numbers within the first pair and then within the second pair. Each row has **200 pairs**. Cells show **median / p95 / minimum–maximum** in milliseconds. The p95 uses nearest rank. The last column summarizes revised minus pin for each pair. Negative changes mean less elapsed time.

The revised code enumerates buffers once per warm restore or reconciliation, down from twice. A miss during filename resolution can run callbacks, so Scope refreshes the list in that case. Unchanged restores and reconciliation had lower medians on all three versions. A changed restore rechecks the resolved names after unlisting, which adds work. Use the distributions to judge small differences. These runs exclude session file I/O, window reconstruction and user plugins.

### Neovim 0.12.0

| Operation | Pin | Revised | Paired change |
| --- | --- | --- | --- |
| Active list | 0.1296 / 0.1873 / 0.1243–0.3604 | 0.1294 / 0.1600 / 0.1234–0.1906 | -0.0001 / 0.0260 / -0.2297–0.0632 |
| Inactive list | 0.0057 / 0.0096 / 0.0050–0.0430 | 0.0057 / 0.0077 / 0.0049–0.0501 | -0.0001 / 0.0017 / -0.0234–0.0182 |
| All owners | 0.1327 / 0.1898 / 0.1253–1.0051 | 0.1325 / 0.1808 / 0.1256–0.4061 | -0.0007 / 0.0407 / -0.8740–0.2422 |
| Capture | 0.3586 / 0.5390 / 0.3283–0.7734 | 0.3551 / 0.4383 / 0.3264–0.7086 | -0.0032 / 0.0909 / -0.4249–0.3368 |
| Reconcile | 0.2293 / 0.3701 / 0.2011–0.5519 | 0.2164 / 0.2969 / 0.1878–0.5306 | -0.0132 / 0.0668 / -0.3246–0.1825 |
| Unchanged restore | 0.8089 / 1.0027 / 0.7369–1.2279 | 0.7726 / 0.8901 / 0.7267–1.2145 | -0.0264 / 0.1133 / -0.4941–0.4147 |
| Changed restore | 1.7144 / 2.0506 / 1.5550–4.9009 | 1.7463 / 1.9879 / 1.6578–2.1498 | 0.0593 / 0.3265 / -3.1140–0.5219 |
| Switch | 1.7628 / 2.1111 / 1.6287–3.8766 | 1.7552 / 1.9841 / 1.6594–3.1144 | 0.0099 / 0.2505 / -2.1121–1.4595 |
| Close | 0.8996 / 1.0847 / 0.8348–2.5386 | 0.9035 / 1.0872 / 0.8498–1.2414 | 0.0045 / 0.2005 / -1.6661–0.3826 |

### Neovim 0.12.6

| Operation | Pin | Revised | Paired change |
| --- | --- | --- | --- |
| Active list | 0.1320 / 0.2099 / 0.1274–0.4592 | 0.1319 / 0.1695 / 0.1269–2.4712 | -0.0002 / 0.0332 / -0.3266–2.3391 |
| Inactive list | 0.0059 / 0.0136 / 0.0050–0.0327 | 0.0058 / 0.0170 / 0.0051–0.0546 | -0.0000 / 0.0086 / -0.0205–0.0488 |
| All owners | 0.1342 / 0.2077 / 0.1275–0.4250 | 0.1348 / 0.1825 / 0.1287–0.8664 | -0.0002 / 0.0416 / -0.2856–0.7330 |
| Capture | 0.3696 / 0.5484 / 0.3399–0.9502 | 0.3661 / 0.4608 / 0.3357–2.3898 | -0.0084 / 0.1069 / -0.5880–2.0434 |
| Reconcile | 0.2331 / 0.3972 / 0.2036–0.6888 | 0.2148 / 0.3403 / 0.1886–0.4712 | -0.0181 / 0.0716 / -0.4695–0.2614 |
| Unchanged restore | 0.8270 / 1.3252 / 0.7509–6.8618 | 0.7861 / 0.9119 / 0.7312–1.1915 | -0.0431 / 0.1185 / -5.9896–0.3750 |
| Changed restore | 1.7715 / 2.5857 / 1.5897–8.0821 | 1.7747 / 2.0293 / 1.6627–2.3125 | 0.0307 / 0.3052 / -6.2553–0.5008 |
| Switch | 1.7577 / 2.4328 / 1.6250–14.6113 | 1.7423 / 2.0111 / 1.6769–7.7339 | -0.0084 / 0.2746 / -12.8431–5.8780 |
| Close | 0.9045 / 1.1760 / 0.8398–1.8357 | 0.9124 / 1.0583 / 0.8505–1.4063 | 0.0030 / 0.1201 / -0.9597–0.5430 |

### Neovim 0.13.0

| Operation | Pin | Revised | Paired change |
| --- | --- | --- | --- |
| Active list | 0.1789 / 0.2254 / 0.1664–0.6112 | 0.1801 / 0.2180 / 0.1691–0.2584 | -0.0002 / 0.0385 / -0.4352–0.0673 |
| Inactive list | 0.0055 / 0.0116 / 0.0048–0.0249 | 0.0055 / 0.0087 / 0.0046–0.0324 | -0.0000 / 0.0029 / -0.0201–0.0269 |
| All owners | 0.1570 / 0.2150 / 0.1483–0.3709 | 0.1580 / 0.2195 / 0.1476–0.2669 | 0.0016 / 0.0405 / -0.2172–0.0842 |
| Capture | 0.4054 / 0.6159 / 0.3746–0.7557 | 0.4077 / 0.5590 / 0.3752–0.8136 | 0.0037 / 0.1261 / -0.3345–0.3229 |
| Reconcile | 0.2654 / 0.4009 / 0.2404–4.2496 | 0.2454 / 0.3520 / 0.2105–0.8403 | -0.0228 / 0.0700 / -3.9669–0.5975 |
| Unchanged restore | 0.8781 / 1.1146 / 0.8011–1.3098 | 0.8298 / 0.9517 / 0.7808–1.2845 | -0.0462 / 0.0917 / -0.4911–0.2731 |
| Changed restore | 1.7390 / 2.0844 / 1.6113–2.5721 | 1.7868 / 2.0322 / 1.6849–3.9934 | 0.0499 / 0.3392 / -0.7716–2.1894 |
| Switch | 1.7178 / 1.9678 / 1.6168–2.6499 | 1.6847 / 1.8791 / 1.6140–2.1501 | -0.0313 / 0.1464 / -0.9816–0.4326 |
| Close | 0.9428 / 1.1501 / 0.8821–2.3598 | 0.9206 / 1.0933 / 0.8614–11.5544 | -0.0203 / 0.1702 / -1.4247–10.5806 |

## Visibility, cache size and retained memory

Each changed restore fired 50 BufAdd and 50 BufDelete events. Unchanged restores and reconciliation fired neither. A switch fired 100 of each and closing the temporary tab fired 100 adds and one delete. The 1,000 live memberships and ten base tabs survived every cycle. The final wipe probe left 100 dead IDs on the pin and zero on the revision.

With automatic restore enabled, Scope registered eight handlers on the pin and ten on the revised tree. The additional handlers track BufLeave and BufWipeout. Counts for Scope and for the whole editor stayed constant across all five checkpoints in each process.

The table shows increases in KiB between cycle 0 after warmup and cycle 100. Each cell gives the two runs in pair order. Lua heap samples follow two full collections. RSS covers the entire process.

| Neovim | Pin Lua | Revised Lua | Pin RSS | Revised RSS |
| --- | --- | --- | --- | --- |
| 0.12.0 | 62.9, 60.6 | 65.3, 69.2 | 256, 384 | 256, 256 |
| 0.12.6 | 60.1, 51.4 | 73.5, 73.1 | 256, 128 | 256, 384 |
| 0.13.0 | 60.9, 59.1 | 85.9, 72.6 | 512, 512 | 256, 384 |

In a separate 0.12.6 control with `--cmd 'lua jit.off()'`, the Lua heap changed from 684.7 to 684.6 KiB on the pin and stayed at 688.1 KiB on the revision. RSS stayed constant on the pin and rose by 128 KiB on the revision.

### Longer runs

Each process ran the revised code with 1,000 buffers for 1,000 measured cycles. Every checkpoint retained ten Scope handlers and 1,000 memberships, and each wipe probe left zero dead IDs. The table shows the Lua heap and RSS in KiB after warmup, at cycle 250 and at cycle 1,000. These are process measurements, so JIT compilation and allocator reuse affect the readings.

| Neovim | Lua at 0 / 250 / 1,000 | RSS at 0 / 250 / 1,000 |
| --- | --- | --- |
| 0.12.0 | 958.7 / 1037.9 / 1038.3 | 40884 / 41652 / 41780 |
| 0.12.6 | 969.7 / 1043.5 / 1043.5 | 40916 / 41684 / 41684 |
| 0.13.0 | 981.4 / 1063.2 / 1063.5 | 41100 / 41868 / 41868 |
| 0.12.6, JIT off | 720.4 / 720.3 / 720.3 | 40400 / 40400 / 40528 |
