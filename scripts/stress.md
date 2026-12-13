# Stress testing tab ownership

Run [stress.lua](stress.lua) in a disposable editor from the repository root.

```sh
nvim --headless -u NONE -n -i NONE -l scripts/stress.lua
```

The script creates 1,000 named buffers across ten tabs without writing the files. It warms up for ten cycles and measures the next 100. Each cycle moves half the hidden files to the preceding tab by restoring an alternating JSON layout, repeats the same restore, switches tabs, checks all owners and listed flags, captures a session and reconciles it. It then creates, moves and closes a temporary tab and waits for scheduled work. The close timer covers only the close command. A separate final probe wipes 100 unlisted buffers owned by an inactive tab.

CI passes `--verify` after the script name to fail if the wipe probe leaves stale IDs. Timing and RSS are diagnostics. For a longer run, set `SCOPE_STRESS_CYCLES` to a positive multiple of 100, such as 1000. The script records memory at the start and at each quarter of the run.

To compare revisions, use the same script, Neovim executable, empty working directory and disposable XDG paths. Set `SCOPE_STRESS_RTP` to an absolute directory containing the revision's `lua/` tree and `SCOPE_STRESS_ROOT` to a fixed unused absolute path for synthetic names. Reuse the same paths for each run. Set `SCOPE_STRESS_SAMPLES=1` to print the timings in execution order before sorting.

## Linux measurements

The pin was `3a7eeb591f75e7e478b5d9ebf00ddf94516a9a11`. The revised Lua tree was `6cc604166a1bff3951b7e3b81fcb24bafbc35c0d`. Each version ran in four fresh processes in the order pin, revised, revised, pin. Match cycle numbers within the first pair and then within the second pair. Each row has **200 pairs**. Cells show **median / p95 / minimum–maximum** in milliseconds. The p95 uses nearest rank. The last column summarizes revised minus pin for each pair. Negative changes mean less elapsed time.

The revised code enumerates buffers once per warm restore or reconciliation, down from twice. A miss during filename resolution can run callbacks, so Scope refreshes the list in that case. Unchanged restores and reconciliation had lower medians on all three versions. A changed restore rechecks the resolved names after unlisting, which adds work. Use the distributions to judge small differences. These runs exclude session file I/O, window reconstruction and user plugins.

### Neovim 0.12.0

| Operation | Pin | Revised | Paired change |
| --- | --- | --- | --- |
| Active list | 0.1305 / 0.1833 / 0.1260–1.8874 | 0.1294 / 0.1891 / 0.1248–0.3472 | -0.0007 / 0.0600 / -1.7214–0.2196 |
| Inactive list | 0.0058 / 0.0144 / 0.0050–0.0571 | 0.0058 / 0.0093 / 0.0049–0.0587 | -0.0003 / 0.0026 / -0.0515–0.0532 |
| All owners | 0.1329 / 0.2021 / 0.1255–0.2933 | 0.1323 / 0.1914 / 0.1260–0.4718 | -0.0015 / 0.0553 / -0.1631–0.3412 |
| Capture | 0.3595 / 0.5340 / 0.3276–0.6213 | 0.3630 / 0.5729 / 0.3272–1.8835 | -0.0006 / 0.2188 / -0.2360–1.5483 |
| Reconcile | 0.2306 / 0.3665 / 0.2032–0.5566 | 0.2216 / 0.3507 / 0.1844–0.7176 | -0.0179 / 0.0945 / -0.3148–0.4952 |
| Unchanged restore | 0.8080 / 1.0426 / 0.7396–1.8108 | 0.7760 / 0.9979 / 0.7184–1.3146 | -0.0319 / 0.2018 / -1.0863–0.5279 |
| Changed restore | 1.7237 / 2.1368 / 1.5600–3.5141 | 1.7994 / 2.2733 / 1.6551–4.4169 | 0.0910 / 0.4840 / -1.7726–2.6602 |
| Switch | 1.7776 / 2.0471 / 1.6389–8.3991 | 1.7554 / 2.0287 / 1.6500–2.7735 | -0.0103 / 0.2705 / -6.7036–0.9614 |
| Close | 0.9125 / 1.1261 / 0.8420–1.4674 | 0.9118 / 1.1118 / 0.8509–1.7060 | 0.0020 / 0.2128 / -0.4716–0.7883 |

### Neovim 0.12.6

| Operation | Pin | Revised | Paired change |
| --- | --- | --- | --- |
| Active list | 0.1362 / 0.1864 / 0.1268–0.3775 | 0.1311 / 0.1620 / 0.1268–0.2388 | -0.0039 / 0.0236 / -0.2155–0.1096 |
| Inactive list | 0.0057 / 0.0102 / 0.0050–0.0270 | 0.0057 / 0.0075 / 0.0051–0.0489 | 0.0000 / 0.0012 / -0.0103–0.0260 |
| All owners | 0.1389 / 0.1967 / 0.1273–0.3584 | 0.1348 / 0.1925 / 0.1291–0.2278 | -0.0027 / 0.0335 / -0.2251–0.0853 |
| Capture | 0.3705 / 0.5173 / 0.3399–1.2461 | 0.3624 / 0.5173 / 0.3339–2.3994 | -0.0118 / 0.1369 / -0.7728–2.0097 |
| Reconcile | 0.2400 / 0.4248 / 0.2110–0.9133 | 0.2154 / 0.3391 / 0.1871–0.4299 | -0.0260 / 0.1114 / -0.7182–0.2128 |
| Unchanged restore | 0.8246 / 1.1312 / 0.7515–2.6192 | 0.7721 / 0.9705 / 0.7244–2.8727 | -0.0419 / 0.1107 / -1.8721–2.0368 |
| Changed restore | 1.7678 / 2.1591 / 1.6065–14.9968 | 1.7456 / 2.0436 / 1.6532–3.5224 | 0.0082 / 0.3315 / -13.2694–1.6234 |
| Switch | 1.7749 / 2.2088 / 1.6386–4.1235 | 1.7309 / 1.9248 / 1.6519–2.3477 | -0.0411 / 0.1760 / -2.3289–0.6697 |
| Close | 0.9087 / 1.1675 / 0.8463–2.9451 | 0.9003 / 1.0686 / 0.8507–1.4534 | -0.0103 / 0.1628 / -2.0533–0.5491 |

### Neovim 0.13.0

| Operation | Pin | Revised | Paired change |
| --- | --- | --- | --- |
| Active list | 0.1764 / 0.2257 / 0.1679–0.4205 | 0.1790 / 0.2217 / 0.1691–4.3117 | 0.0025 / 0.0461 / -0.2380–4.1385 |
| Inactive list | 0.0054 / 0.0109 / 0.0047–0.0315 | 0.0060 / 0.0161 / 0.0048–0.1902 | 0.0004 / 0.0082 / -0.0263–0.1827 |
| All owners | 0.1558 / 0.2068 / 0.1455–0.3396 | 0.1558 / 0.2002 / 0.1485–0.4292 | 0.0012 / 0.0419 / -0.1830–0.2790 |
| Capture | 0.3957 / 0.5158 / 0.3676–0.6108 | 0.4058 / 0.5558 / 0.3746–0.7589 | 0.0106 / 0.1359 / -0.2298–0.3775 |
| Reconcile | 0.2617 / 0.4285 / 0.2364–0.5482 | 0.2394 / 0.3535 / 0.2090–0.4802 | -0.0218 / 0.0829 / -0.3234–0.2337 |
| Unchanged restore | 0.8578 / 1.0946 / 0.8016–4.4677 | 0.8291 / 1.0754 / 0.7777–3.1060 | -0.0270 / 0.2378 / -3.5975–2.2990 |
| Changed restore | 1.6972 / 2.0353 / 1.5847–2.6656 | 1.7991 / 2.1234 / 1.6916–2.3590 | 0.0855 / 0.4270 / -0.7949–0.6861 |
| Switch | 1.6784 / 1.9346 / 1.6101–4.8039 | 1.6975 / 2.0153 / 1.6076–10.4886 | 0.0175 / 0.3449 / -3.0271–8.8243 |
| Close | 0.9297 / 1.0283 / 0.8789–2.7703 | 0.9210 / 1.1066 / 0.8688–1.3855 | -0.0125 / 0.1804 / -1.7297–0.4743 |

## Visibility, cache size and retained memory

Each changed restore fired 50 BufAdd and 50 BufDelete events. Unchanged restores and reconciliation fired neither. A switch fired 100 of each and closing the temporary tab fired 100 adds and one delete. The 1,000 live memberships and ten base tabs survived every cycle. The final wipe probe left 100 dead IDs on the pin and zero on the revision.

With automatic restore enabled, Scope registered eight handlers on the pin and ten on the revised tree. The additional handlers track BufLeave and BufWipeout. Counts for Scope and for the whole editor stayed constant across all five checkpoints in each process.

The table shows increases in KiB between cycle 0 after warmup and cycle 100. Each cell gives the two runs in pair order. Lua heap samples follow two full collections. RSS covers the entire process.

| Neovim | Pin Lua | Revised Lua | Pin RSS | Revised RSS |
| --- | --- | --- | --- | --- |
| 0.12.0 | 62.1, 63.3 | 67.8, 65.8 | 512, 640 | 640, 384 |
| 0.12.6 | 56.9, 60.5 | 73.6, 66.1 | 640, 256 | 512, 256 |
| 0.13.0 | 68.4, 61.9 | 78.4, 86.4 | 640, 384 | 384, 640 |

In a separate 0.12.6 control with `--cmd 'lua jit.off()'`, Lua changed from 684.1 to 684.0 KiB on the pin and 687.0 to 686.9 KiB on the revision. Both RSS readings were unchanged. The control helps distinguish JIT warmup from retained membership data. A 100-cycle run cannot rule out slower growth over longer sessions.
