# Omnix resource policy — implementation plan

Goal: keep browsing and editing responsive during builds, preserve useful caches, and prevent storage surprises without a resident monitor. Omnix only. Each step is independently reversible except deletion. No automatic rebuilds, uploads, or package removals.

## Architecture handoff — Sol and reviewers

Planning only. Sol consolidates evidence; reviewers return findings, not edits. Use concise sequential commits per behavior; do not include existing staged kernel changes in a planning or resource-policy commit. For each candidate record the actual consumer, measured cost, smallest alternative (including no change), regression test and rollback. Prioritize by user impact, not package count. Unknown usage means retain. Start with just one demonstrated bottleneck.

- Hardware: Ryzen 7 8845HS (8C/16T), Radeon 780M, 13 GiB usable RAM, NVMe with separate ext4 root/home, MT7922, 1920×1200 at 60 Hz in this sample. **Already enabled:** 6.7 GiB zstd zram at priority 10 plus a separate 16 GiB disk swapfile at priority -1. Zram is not hibernation capacity. Compare AC and battery separately with fixed brightness and workload; measure Wh and elapsed time, not just idle RAM. Keep the 7.4-rc6 ELAN experiment isolated; real cursor speed and two-finger scroll after resume matter more than device registration.
- Desktop reviewer: trace loaded KDL, includes, startup and user units, not just `modules/desktops/wayland/niri/config.kdl`. Files under `~/.config/niri/dms/` do not prove DMS is active. Map actual consumers before replacing anything. Verify bindings, window rules, scratchpads, workspaces, gestures, launcher providers, clipboard, tray, notifications, locking, screenshots, screencasting, audio, external displays and customization. Mark unavailable hardware tests pending. No UX loss for marginal savings.
- Workload reviewer: compare normal Zen browsing + Kitty/editor alongside a real Rust or JS build. Check Android, container, VM, remote infrastructure and occasional gaming workflows before removals. Preserve offline essentials. Prior observations: 12 target directories ~77 GiB (only 11 confirmed Cargo), node_modules ~13 GiB. These are footprints, not permission to delete or projected savings. Recheck current sizes and rebuild costs.

## Verified evidence and replacement decisions

Latest read-only checks: `niri validate` exited 0; active KDL is byte-identical to the repository source and has zero include lines. Earlier claims that active config is DMS-split were incorrect. `grim`, `slurp`, `swappy`, `wl-copy` and `notify-send` are available. Fusuma, Walker and SwayNC user services are running; process/service existence alone does not verify their UX. Battery full energy is 48.98 Wh of 57 Wh design (~86%), 409 cycles; earlier 40.98 Wh summary was incorrect.

Five-second live sample showed no current CPU/memory pressure, not a controlled idle benchmark. Compositor ~3.8% of one CPU and 140 MiB RSS; browser web-content RSS is shared and cannot be summed as unique memory. Do not claim power or performance improvement from this sample.

| Component | Decision and evidence | Required acceptance check |
|---|---|---|
| Niri | Keep. Active config matches repository | Validate bindings, workspace/window rules and scratchpads |
| Walker/Elephant vs Fuzzel | Keep. Config uses app and clipboard modes; no parity or measured saving established | App search, clipboard history/selection and every used provider |
| Fusuma vs compositor gestures | Trial only. `modules/desktop-utils/fusuma.nix` emits xdotool events, potentially inappropriate on Wayland | Record each working gesture; trial native equivalent without dropping actions |
| Waybar vs Quickshell/DMS | Keep. No demonstrated benefit from rebuilding shell | Toggle, tray, audio/network controls, restart/relogin |
| grim/slurp/swappy vs Niri screenshots | Keep. Editing and clipboard flows exceed plain capture | Full-file, full-clipboard, region-edit and region-clipboard |
| SwayNC/Swaylock | Keep. No evidence justifying replacement | Notification actions/history, lock authentication, relogin |
| TLP, zram, oomd | Keep existing setup during measurements | AC/battery build pressure, no unexpected OOM or resume regressions |
| Ollama/Steam/VM/Chrome/OCI/Rustup | User/workflow review, not removal approval | Test actual client, game, VM, browser and toolchain use, plus offline cold start |

## Measurement protocol and release gates

For each approved trial, collect three comparable baseline and candidate runs: same project revision, warm/cold cache state, browser tabs, display brightness, AC state and kernel. Use `/usr/bin/time` if available or the Nix-provided GNU time executable for elapsed/user/system time and max RSS; read `/proc/pressure/*`, swap, free space and cgroup accounting before/after. A build command must come from that project's existing instructions; don't invent or execute untrusted project scripts. Keep private raw reports outside Git. Do not benchmark destructive GC or network downloads as compilation performance.

Acceptance: no lost desktop feature, no new failed unit, no unexpected OOM, no input stalls; document build throughput and responsiveness tradeoffs rather than asserting lower concurrency saves total CPU or battery. Power comparison needs discharge energy over a meaningful interval with equivalent useful work; AC snapshots are not power measurements. Memory comparisons should use PSS/cgroup accounting where possible, not summed RSS. Disk gains require actual allocated-space and free-space deltas after root/snapshot effects. Mark external monitor, Bluetooth device, screen-share call, Android device, actual daily workload and resume tests pending until exercised on hardware.

Sequential rollout: (1) this evidence/plan; (2) build concurrency only; (3) store retention/thresholds only after protected fallback; (4) maintenance report mode and fixture tests; (5) approved native cache pruning; (6) one optional service/package per commit. Scheduler changes and gesture trials only if their prerequisite measurements demonstrate a problem. Review each diff, run focused checks plus repository gates, and let operator activate. No speed or UX claims until actual trials pass.

## Evaluated service inventory — follow-up

Evaluated Omnix options confirm Docker is disabled (`virtualisation.docker.enable = false`, `enableOnBoot = false`), libvirtd is enabled, Steam is enabled, and Ollama is wanted by `multi-user.target`. Importing Docker configuration does not imply an active Docker daemon. Do not implement Docker socket activation as an optimization here. Existing container storage can belong to other engines and must be inspected independently.

`hosts/omnix/ollama.nix` claims startup is disabled, but `services.ollama.enable = true` generates a boot dependency. Its explicit `OLLAMA_KEEP_ALIVE = "15m"` may retain loaded models longer than the default mentioned in its comment; unloaded service RSS alone is not representative. Candidate trial: remove only boot wantedBy while retaining the service, client and model files, after verifying automatic/API clients and a convenient start path. Trial cold start and API use before acceptance; do not silently replace always-available inference with manual sudo. Leave GPU memory/firmware settings alone: this laptop has 13 GiB usable RAM and a shared-memory GPU, so generic large VRAM recommendations are inappropriate without testing.

## Execution status and blockers

- Build policy implemented in commit `5107f51`: two derivations, four requested cores per derivation. All-system checks, evaluation and online full build passed; operator activation and representative workload comparison remain pending. Do not infer lower total CPU or power consumption.
- Existing screenshot cleanup failure confirmed from the user journal: `env: bash: No such file or directory` (exit 127). `scheduled-scripts/scripts/cleanup-screenshots.sh` uses an env Bash shebang; `modules/core/command-scheduler/command-scheduler.nix` executes the raw script without an explicit Bash runtime. Repair would activate deletion of matching screenshots older than 30 days. Do not silently enable it: approve personal-file retention first, test only disposable fixtures and keep changes separate from resource tuning.
- Do not expand implementation past the live measurement gate solely because evaluation/build passes. Outstanding inputs: operator activation and representative browser/build test; package/workflow choices; explicit approval of deletion policy; verification/protection of a known-good boot fallback before GC retention changes. Current kernel files remain separately staged and must not enter resource commits.

## 0. Baseline and rollback

- [ ] Keep staged kernel changes separate. Record the running, booted and previous known-good systems. Verify a bootable fallback exists and is protected from generation expiry before relying on GC. Check boot partition capacity. Don't change kernel, TLP, swap, hibernation or touchpad hooks during comparison.
- [ ] Measure idle and the same representative development build with browser/editor open: elapsed time, CPU time, peak memory, swap, `/proc/pressure/{cpu,memory,io}`, desktop stalls and `df -h / /home /boot`. Compare like-for-like warm builds, not cache misses against hits. Record the current closure with `nix path-info -Sh /run/current-system`. Keep detailed reports local.

## 1. Build and store settings

- [ ] Use existing `nix.settings` in `hosts/omnix/configuration.nix`. Leave `profiles/base.nix` and `profiles/desktop.nix` untouched. Test `max-jobs = 2; cores = 4;` instead of 16/all. These are concurrency controls, not CPU caps. Keep existing signed substituters including Cachix, deduplication and disabled keep-outputs/keep-derivations. No extra trust keys.
- [ ] Dry-run the whole closure before updates. Record download bytes, locally built derivations and missing heavy outputs for baseline/candidate. Keep signed official-cache-first priorities; don't add arbitrary substituters or trust keys to chase a hit. Stop on unexpected kernel, browser, LLVM or other heavy source builds; investigate exact output cache availability or defer the update. Allow normal system assembly. Strict no-local builds need a suitable remote builder; do not set zero jobs by default. Non-Nix Cargo/npm builds do not use Nix caches.
- [ ] Treat all proposed numbers as trial hypotheses, not measured optima. Separately keep `min-free` at 10 GiB, reduce `max-free` from 50 to 20 GiB on the store filesystem. This targets less cache eviction during low-space GC, not a free-space guarantee. Keep weekly GC; propose `nix.gc.options = "--delete-older-than 14d";` instead of 3 days while testing kernels. Check other cleanup jobs and boot entry limits. Age alone does not guarantee rollback. Measure before changing retention if boot space is tight.
- [ ] Verify evaluated and effective settings, timer schedule, fallback and build performance. Don't fill the disk or force GC to test it.

## 2. Home storage, report first

- [ ] Reuse existing user timer conventions. If needed add `hosts/omnix/maintenance.nix`, imported only by Omnix. Weekly user oneshot on AC, low priority, bounded runtime, no overlapping runs. No recursive scan of the entire home directory. Only explicitly selected project roots. Journal totals/errors only; private per-path report, no command histories.
- [ ] Report verified Cargo outputs inactive for 60+ days, then old npm/npx caches. Report `node_modules`, virtual environments, browser runtimes and container storage separately. Measure allocated blocks and actual free-space change; don't sum shared paths as guaranteed savings. Never use directory mtime alone as proof of inactivity.
- [ ] Test with temporary fixtures: fresh nested output in old directory, active build, path with spaces, symlink, shared/external target, opt-out and unrelated `target`. Report mode must leave all files unchanged. Fail closed on uncertain paths, locks or metadata.
- [ ] After review and explicit approval only, enable one native prune action at a time (start with `uv cache prune` if installed). Prefer existing Go/Gradle retention. Keep project cleanup manual unless an opt-in per-project policy can exclude concurrent builds and protect non-reproducible files. No blanket cache wipes, model, volume, source or personal-file deletion. Verify a second run is harmless and common builds still work.

## 3. CPU, memory, services and packages

- [ ] Compare phase 1 against baseline before adding scheduling rules. If contention persists, inspect `modules/desktop-utils/performance-optimization.nix` and actual cgroup placement. Trial lower CPU/I/O weights on maintenance only; verify controller support and effective weights. Avoid global limits on the desktop or Nix daemon. Keep existing memory policy unless sustained pressure or OOM events justify a separate experiment.
- [ ] Review one candidate at a time: Ollama startup and clients, Steam, virt-manager/QEMU and VM validation, Orca, Chrome, OCI CLI and Rust toolchains. Check GUI use, indirect clients and `nix why-depends` before decisions. Prefer on-demand for infrequent tools. Don't remove accessibility or development dependencies based on shell history.
- [ ] For each approved change compare built closures with `nix store diff-closures`, running units and idle memory. Test the affected workflow including cold start. Keep only changes with measured benefit. Never replace the full package list or change shared defaults to remove one desktop app.

## 4. Validation and handoff per change

- [ ] Run from repository root without sudo:

```sh
git diff --check
nix flake check --all-systems --no-build --impure
nix eval --impure .#nixosConfigurations.omnix.config.system.build.toplevel.drvPath
nix build --impure --dry-run .#nixosConfigurations.omnix.config.system.build.toplevel
```

- [ ] After reviewing substitutions, build with `nix build --impure --no-link --print-out-paths .#nixosConfigurations.omnix.config.system.build.toplevel`. Test units on isolated fixtures and use `nixos-rebuild build-vm --flake .#omnix --impure` for boot/module wiring in desktop changes; VM success is not proof of real Wayland, GPU, input, power or resume behavior. Confirm no Phoenix changes. Operator handles test/switch. Keep behavior changes separate from kernel work.
- [ ] Repeat baseline across a working week. Stop on new failures, UI stalls, OOM, unexpected recompilation or lost rollback options. Disable the affected timer or restore the previous configuration via operator. A generation rollback cannot recover deleted data. Review space, cache misses and maintenance cost after the first weekly cycle before expanding automation.

## Final desktop additions — compatibility gates

Wallpaper picker: assess `liixini/skwd-wall` without replacing the current Mod+W picker / Mod+Shift+W random flow until parity passes. The beta.29 picker from upstream nix revision `3f80b1922aa6674065970dc6b78fc948960e84d5` built from release binaries using official-cache dependencies (no app source compilation), with a 99.2 MiB picker runtime closure. Isolated temporary-HOME, no-display `--help` exited 3: it delegates to `skwd-helm`, which is absent from the inspected package definitions. Follow-up build resolves the apparent gap: the `skwd-deck` release archive supplies `skwd-helm` alongside `skwd-walld`, scanning and effects helpers. Both packages built without application source compilation; deck runtime closure is 242.4 MiB (shared with other components, not additive). Picker `--help` exits 0 with deck on PATH under a temporary HOME and no display/session bus. Picker alone is incomplete, but upstream deck supplies the missing CLI. Export/import also use helm according to source. GUI code may auto-start the daemon; any graphical trial must isolate sockets and renderer access to avoid changing live wallpaper. GUI, daemon, persistence, random switching, existing live wallpaper integration and licensed aesthetic collection remain pending. Keep current backend and shortcuts until these pass.

NectarLink: stable v0.1.7 output is advertised by upstream Cachix, unlike the development checkout. Cache trust/download and isolated actual-package launch are not yet approved/tested. Daily-count telemetry defaults on; disable before launch, avoid replacing unrelated preferences, and test without real credentials first. No automatic startup, firewall changes, Android permissions or unlock integration. Real pairing and reconnect require the user's phone and permission. Do not claim it lightweight from language/toolkit alone.

## Future Omnix reinstall — shared Btrfs space (design only)

Keep an EFI system partition and use one Btrfs filesystem for the remaining Linux space. Give `/`, `/home` and `/nix` separate subvolumes without fixed quotas. They share free space; monitor the pool and metadata headroom since a build can now crowd out the OS. Keep snapshot retention bounded so deleted build artifacts and Nix paths do not linger. Snapshots are not backups.

Preserve disk-backed hibernation with a supported, preallocated, uncompressed NOCOW swapfile in its own unsnapshotted subvolume. Recompute the Btrfs resume offset using `btrfs inspect-internal map-swapfile -r` and verify the resume device. Require a tested external restore, recovery media, explicit migration approval and real boot/hibernate/resume tests. Do not repartition the running installation as part of resource tuning.

## Later only — Phoenix

Separate server review, not an extension of laptop settings. Start with actual `phoenix-arm` workloads, dependencies, peak pressure, disk growth, service health, backup/restore and SSH recovery. Recommend only measured capacity, reliability or maintenance wins. No automatic service removal. Keep `phoenix-x86` VM-only; recheck repository deployment rules and the 8 GiB root free-space minimum. No live access or deployment authorized by this plan.
