# palmrej — kernel-assisted palm rejection for fastnote

**Status:** scaffold only (no code yet). Licence: GPL-2.0-only (`LICENSE`), separate from KOReader's AGPL-3.0, because this code links against the Linux kernel.

`palmrej.ko` is an out-of-tree Linux module for the Kobo Libra Colour (`KoboMonza`, Elan combo digitizer). It registers an `input_handler` on the digitizer and runs in one of three modes, set through `/sys/module/palmrej/parameters/mode`:

| Mode | What it does |
|---|---|
| `off` | Loaded, idle. |
| `observe` | Publishes per-contact palm/pen verdicts on `/dev/palmrej`; the input stream is untouched. fastnote joins verdicts by `(slot, tracking_id)`. |
| `filter` | Also mutes palm contacts for every reader of the device (frame lookahead under `event_lock`). Falls back to `observe` on a watchdog timeout, a failed lookahead check, or the all-mute breaker, and latches `tripped`. |

The fastnote software gate (`plugins/fastnote.koplugin/lib/palmreject.lua`) stays the default and the fallback; every kernel failure degrades to it.

## Layout

| Directory | Holds | Built or run by |
|---|---|---|
| `core/` | Pure C decision logic (`prj_types.h`, `prj_core.{h,c}`): no kernel headers beyond types, no allocation, no locks, no clock, no 64-bit division | every layer below |
| `glue/` | Kernel side: handler registration, lookahead, misc device, module params, watchdog, `prj_compat.h`, `Kbuild` | Kbuild |
| `tests/` | KUnit suites (`palmrej_core`, `palmrej_filter`) and `.kunitconfig` | `kunit.py` on UML (mainline) |
| `user/` | Userspace runner and fuzzer for `core/` (ASan/UBSan) | host gcc; static ARMv7 build for the device |
| `tools/` | Fixture generators, `prj-replay`/`prj-capture`, `recon.sh`, `devload.sh`, `device-selftest.sh` | host / device over SSH |
| `fixtures/` | `palm_cases.json` (schema 1), the one source of truth for Lua, C and KUnit; `captures/` holds raw `evtest` traces from the device | all consumers |
| `../../qemu/` | 4.9.77 x86_64 guest config fragments, initramfs, run/diff scripts | L3 rig |

## Test ladder

A change reaches the device only after it passes L3 for the exact source revision being deployed.

| Layer | Where | Gate |
|---|---|---|
| L0 | `busted` (Lua policy) | specs green |
| L1 | host C, sanitizers, fuzz | fixtures green, sanitizers clean |
| L1a | ARMv7 cross-build, static runner on device | no `__aeabi_*` links; runner passes |
| L2 | KUnit on UML | suites green |
| L3 | QEMU 4.9.77 guest, uinput replay | zero diffs; load/unload loop and lockdep clean |
| L4a / L4b | device over SSH (observe / filter) | counters match `evtest`; 30-min soak |

## Safety rules

- Never autoload; never install into `/lib/modules`. Load only through `tools/devload.sh` (dead-man `rmmod` after 60 s unless kept alive).
- Never `EVIOCGRAB` the digitizer. Never drop `ABS_MT_SLOT`, `ABS_MT_TOOL_TYPE` or stylus-class events.
- Each `.ko` ships with a build-identity manifest; the fastnote loader refuses a mismatch.

## Plan

The staged plan lives outside this repo (the maintainer's notes); design background is in `.agents/planning/kernel-palm-rejection/` at the repo root.
