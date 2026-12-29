# Plan: `amamparo/os`, a self-running, rebuildable ThinkPad

Voice: written by the planning session to the owner. "You" is the owner; "I" is the agent doing the work.

## Status

Updated when a session ends. One phase per session.

| Phase | State |
|---|---|
| 0. Accounts | In progress (owner). Done 2026-12-26: the Healthchecks check and the Google Personal-mode client, both used by `just keys`. Two-factor sign-in on GitHub confirmed by the owner on 2026-12-28. Not confirmed: the Healthchecks test email, the pruned manifest |
| 1. Device trial on stock Silverblue | Skipped by the owner on 2026-12-26, who accepts the risk ([decisions.md](decisions.md)). The recorded facts move to Phase 3, which now installs the image in one shot instead of switching from a stock install |
| 2. Repo, local check, keys | Done 2026-12-26: docs, public GitHub repo, `just check` with its fixtures, hooks, minimal locked flake, `just keys` with its rehearsal and runbook, the `main` ruleset, the `signing` environment, and the keys and secrets the owner made with `just keys` |
| 3. Minimal image, pipeline, laptop installed | Done 2026-12-28, and the go/no-go is a go. Steps 1 and 2 done 2026-12-26. Step 3: the third run was green ([run](https://github.com/amamparo/os/actions/runs/52023784116)): the VM half of the go/no-go passed (Nix under enforcing SELinux, no denial beyond Fedora's own), both fixtures were refused, the image was signed and read back under its own policy, `stable` moved, and the package is public. Two earlier runs failed, opened the issue and left nothing published, and the owner confirmed the issue's email arrived. A deliberately failing commit ([run](https://github.com/amamparo/os/actions/runs/52030020713)) published nothing, left `stable` on the same digest and opened the issue. The first daily run was green on 2026-12-27 ([run](https://github.com/amamparo/os/actions/runs/52098169643)): GitHub started it about seven hours after its 04:00 UTC slot, and it committed the new base and passed. Steps 4 to 6 became a one-shot install from a USB stick on 2026-12-26. Step 4 done 2026-12-27: the installer's rehearsal was green on its second run ([run](https://github.com/amamparo/os/actions/runs/52049135745)). With Secure Boot on, it installed `stable` onto an encrypted disk, booted it with no failed unit, found the three subvolumes, saw the installed system follow the signed image and refuse both fixtures under `/usr/share` alone, found GNOME's first-boot setup waiting, and saw the installer itself refuse both fixtures. The first run failed on a `/` line the installer writes into `/etc/fstab` and on a leftover ostree remote; the kickstart now removes both. Written and rehearsed on the Mac: `just stick`. Added 2026-12-27, since the owner has no network cable: the installer's Wi-Fi step (`installer/network.sh`), which the `network` check rehearses with stand-ins. Its rehearsal on GitHub was green on its first run ([run](https://github.com/amamparo/os/actions/runs/52134210277)): the installer joined the simulated network after one wrong password and installed `stable` over it, the installed system held neither password and no Wi-Fi profile, and a VM with no network asked for Wi-Fi and left its disk as it was. Step 5 done 2026-12-27. `just stick` wrote the installer to the owner's stick, once it had learned to take a USB disk bigger than 130 GB after its size is typed: the stick is 1 TB, and the script had skipped it without a word. On the laptop, Secure Boot was off in the firmware and the owner turned it on. The installer then started from the stick, joined the owner's Wi-Fi through the laptop's own card, installed `stable` and turned the laptop off. The first start took the passphrase and reached the desktop through GNOME's first-boot setup. Step 6 done 2026-12-28: the check in [hardware.md](hardware.md), which the installer's rehearsal had passed first ([run](https://github.com/amamparo/os/actions/runs/52147623868)), passed on the laptop after a restart. The device half of the go/no-go holds: Nix builds in its sandbox under enforcing SELinux, the laptop follows the signed image and refuses both fixtures. The owner accepted the SELinux limit in [decisions.md](decisions.md) the same day: go |
| 4. Health, drift, snapshots, holds | Done 2026-12-28. The pipeline's VM and the installer's rehearsal, with Secure Boot and encryption on, pass every part under enforcing SELinux ([run](https://github.com/amamparo/os/actions/runs/52400832759)), and a rollback went through a real restart in a VM on the Mac. The laptop passes the whole check in [hardware.md](hardware.md). Its first run named two firewall files that its installer had left, which the owner deleted, and a file that `known-drift` did not list yet. Not done on the laptop: a rollback and a restore, which are Phase 6 |
| 5. User layer and workload | In progress. The first slice has been on the laptop since 2026-12-28 ([run](https://github.com/amamparo/os/actions/runs/52430525138)): the units that apply the user environment and report to the desktop, the shell and command-line tools, the GNOME settings and extensions, Tailscale, and the plain Flatpaks. The owner has seen the terminal, window snapping and the closed overview work. The first installation of the apps was ended by a sign-out, which led to the timers that go on with it. Brave works there and is the default browser. In the repo and not yet on the laptop: the call to Healthchecks, `place-keys` with the private files that git needs, the first part of the owner's drift report, REAPER, Neovim's configuration, the IDEs, herdr's desktop app, Claude Desktop, and an image without Firefox. Still to come: the secrets key on the laptop, the backup's unit, the rest of the owner's drift report, the built-in panel's mode, and the hardware checklist |
| 6. Proofs | Not started |
| 6a. Automatic release upgrades | Not started. Decided by the owner on 2026-12-27 |
| 7. Backup and restore drill | Not started |
| 8. Rebuild drill | Not started |

## Context

The goal behind `TODO.md`, in your words: get the ethos of NixOS without moving off Fedora. The TODO spells that out as a north star: the ThinkPad T14 (Intel, Fedora 45, GNOME 51) is fully described by one public repo, updates itself, can always go back, and reports drift.

This plan rests on:

- a verified research pass dated 2026-12-26/27 (Fedora 45 and GNOME 51 post-date model training, so every load-bearing claim was re-checked against primary sources);
- the conversation that produced TODO.md, which you pasted, and your answers in this session;
- one adversarial review of the draft (TODO coverage, technical correctness, executability, NixOS fidelity);
- a comparison against `fedora-init` by three independent assessors (for, against, cost), 2026-12-26.

**Is it worth replacing `fedora-init`?** All three assessors said yes, but not as first drafted.

- Ansible on a mutable host cannot gain atomic OS generations, pinned inputs, removal when a line is deleted, or a test gate that is not the laptop. Those are the NixOS properties you asked for.
- About 70% of the north-star gain (backup, home snapshots, alerts, drift report) does not depend on the host model. The image buys the rest, at the price of a daily pipeline to keep alive.
- The draft was ordered wrong (device and workload tested last) and underpriced (about 5 days; assessors priced it at 8 to 15).

What that changed here:

- **Device first** was the plan: stock Silverblue at the start, and the real workload (audio, gaming, IDEs) tried before anything was built. The owner dropped that trial on 2026-12-26 ([decisions.md](decisions.md)), so the workload is first tried in Phase 5, on the finished image.
- **The laptop follows `stable` from the first minimal image on,** so each later piece is proven on the hardware as it lands.
- **Honest size:** about 9 to 13 working days, with a phase for porting the workload.
- **Known hardware symptoms** from the old setup are carried as test items.

Facts that shaped the design:

- The official base `quay.io/fedora/fedora-silverblue:45` is unsigned and rebuilt daily, and a superseded digest stops being pullable within about a day. A copy in our own registry does not expire.
- The stock `bootc-fetch-apply-updates.service` runs `bootc upgrade --apply`, which reboots. It is disabled on Silverblue 45 and must stay disabled.
- The host cannot verify GitHub keyless signatures, and cosign 3's default format is unreadable to it. podman's own sigstore key support avoids both.
- Fedora 45 packages Nix (2.35.6). `/nix` on a read-only root under enforcing SELinux has no documented recipe: it is the first thing to prove.
- Stock Silverblue's only OS updater is GNOME Software's rpm-ostree plugin, which would compete with ours.

## Decisions

Every decision, who made it, and the limits accepted with it: [decisions.md](decisions.md). Reopening one is the owner's call.

## NixOS ethos, mapped

| NixOS | Here | Where it falls short |
|---|---|---|
| One config describes the system | `Containerfile`, `rootfs/` and the flake in one repo, plus a committed list of machine facts the health check asserts | Two languages, by TODO.md's split; the disk passphrase and the first account are typed by hand at install |
| Pinned inputs | `flake.lock` pins nixpkgs, `base.lock` pins the Fedora base, `home/herdr.json` pins herdr; one daily bot commit bumps all three | RPMs we add, Claude Desktop, VS Code's extensions, Flatpak apps and runtimes float to latest |
| A generation is system plus user config, switched atomically | One signed image, tagged with date and commit, carries the OS and the Home Manager flake | The user closure is fetched at login: it needs network, and the two layers can be a generation apart for a while. A change needs CI and a reboot |
| Generations you can list, boot, roll back to | `just generations`; current and previous in GRUB, one pinned known-good, every older one by tag; Home Manager generations for 90 days | Beyond the local three needs the registry and the network |
| See what a switch changes | `just diff`: packages between booted and staged image, closures between Home Manager generations | Package level only |
| Try before committing | `just home-try`, `just build`, CI boots every image in a VM, and a manual run can publish a signed tag without moving `stable` to try on the device | An OS change cannot be tried live; the CI VM is not the hardware |
| Undeclared state does not survive | `/usr` is read-only; a dconf key dropped from the config is reset; the listed drift classes are reported | Reported, not removed; `/etc` and `/var` stay mutable |
| Rebuild anywhere from the config | The rebuild runbook, proven in Phase 8 | Also needs the published image, a Fedora ISO, cache.nixos.org, Flathub, the sites of herdr, SWS and ReaPack, and the backup |

## Architecture

### Repo layout

```
TODO.md  AGENTS.md  CLAUDE.md(imports both)  README.md  justfile  keys.sh  stick.sh
Containerfile  base.lock  HOLD(only while frozen)
rootfs/usr/...        host files, read-only under /usr (units, scripts, trust policy, tmpfiles)
rootfs/etc/...        the few settings that are read from /etc only (snapper, the default target, Brave's policy)
installer/            the kickstart, and the script that puts it into Fedora's installer
flake.nix flake.lock  Home Manager entry; copied into the image at /usr/share/os
home/*.nix            packages, shell, dconf, flatpaks, secrets, what the drift report compares with
secrets/  .sops.yaml  sops-encrypted mechanism secrets
tests/                repo rules, script unit tests with fixtures, VM assertions
hooks/                pre-commit and pre-push, enabled by `just hooks`
docs/                 plan.md, decisions.md, hardware.md, research-2026-12.md, proofs.md,
                      runbooks/{keys,pipeline,install,rebuild,rollback,restore,release-upgrade}.md
.github/workflows/  publish.yml (the image), installer.yml (the USB installer and its rehearsal)
```

### Layer 1: OS image

- `FROM` the mirrored base at the digest in `base.lock`.
- One `dnf5` layer adds Fedora's packages and removes Firefox and `gnome-software-rpm-ostree`, so GNOME Software can never touch the OS. A second adds Claude Desktop from its own repository, which no other step knows. Nothing goes in `/opt` or `/usr/local` (both are links into `/var` and would never update). The build ends with `RUN bootc container lint`. Stock kernel, shim and GRUB; no kernel modules, no UKI, so Secure Boot is untouched.
- **Nix:** the image contains the `/nix` directory, a `nix.mount` unit binding `/var/nix` onto it, tmpfiles for the store directories, and `nix-daemon.service` enabled (the socket unit is the one SELinux denies). No SELinux module unless a test shows denials. Nothing from the store is ever installed as a system unit.
- **Trust:** `policy.json` (default `reject`; `ghcr.io/amamparo` requires our sigstore key with `signedIdentity: matchRepository`), a `registries.d` entry with `use-sigstore-attachments: true`, and the public key, all under `/usr/share`. No copies in `/etc`, so a key rotation always arrives with an image.
- **Updates:** our own `os-update.service` (`bootc upgrade --quiet`, stage only) and timer. A build assertion fails the image if any enabled unit contains `--apply` or the stock bootc timer is enabled. `fwupd-refresh.timer` is enabled for firmware metadata.
- **Health:** one root unit, `os-health` (soon after each start, daily, on `bootc-status-updated.target`, after each update, and when a repo-owned unit fails), writes `/run/os/health.json` with three lists. *Failures:* a failed or missing unit, a failed finalization, a laptop that has not managed to look for an update for 5 days, no newly published image for 5 days, an update that waits while the running system is over 7 days old, a Fedora base more than 10 days older than the build, less than 30 days to Fedora's `SUPPORT_END`, a stuck bootloader update, SELinux not enforcing, Secure Boot off, no disk encryption, no snapshot for a day, a disk that is 90% full, and anything that could not be read. *Drift:* the host part of the drift report below. *Notices:* what is worth knowing and nothing is wrong: an update that is ready, a hold, waiting firmware, a pinned system, a new kind of SELinux denial, a subvolume the snapshots leave out. Root units only write this file, so no username is baked into the image. Everybody asks for a check through a flag file, `/run/os-health.request`, because starting a unit that is already running loses the news.
- **Reading the systems:** through `rpm-ostree status`, not `bootc status`, which waits for a running update and logs an SELinux denial on every call from a script ([research](research-2026-12.md)).
- **Snapshots:** a root-owned snapper timeline on the home subvolume, hourly. `os-snapshots`, at every start, creates `.snapshots` if it is missing and sets its owner, mode and label.
- **Hold:** `/var/lib/os/hold` (with a reason) stops both `os-update` and `os-home`. It lives in `/var`, so it survives a rollback, and the report names it for as long as it exists. Setting it also stops an update that is being fetched, and ending it looks for an update at once. A system built before Phase 4 ignores it, and `os-rollback` says so when it goes back to one. During a hold the two alarms about looking for and publishing updates are quiet. An update that was fetched before it still counts as waiting for a restart.
- **Scripts:** all of this is in `/usr/libexec/os/` in the image, so it works from a console with no clone and no `just`. The `just` recipes only call it, and `/usr/libexec/os/status` shows the report.
- Units that need the network skip when offline (`ExecCondition`), so being offline is not a failure. Units that only make sense on a deployed host are conditioned on it.

### Layer 2: user environment

- Home Manager `release-26.11` on `nixos-26.11`, `targets.genericLinux.enable` (never its GPU option: it needs sudo and creates undeclared root state). The flake exposes the pinned `home-manager` CLI and `checks.x86_64-linux.home`, so `nix flake check` is the gate. A lock that does not match `flake.nix` fails the check; nothing re-resolves it at run time.
- **Delivery:** the image holds the flake in `/usr/share/os/flake`. A user unit shipped with it, `os-home`, runs soon after signing in and every hour: if the hash of that directory is not the one applied last, and no hold exists, it has the flake's own Home Manager apply it. An environment that waits for over a day is a failure, however often the laptop was turned off meanwhile. What stood in the way of a declared file is kept beside it.
- **Apps:** nix-flatpak, user scope, Flathub remote, daily auto-update, `uninstallUnmanaged = false`. An hourly timer installs a declared app that is missing, and no unit restarts itself, because one that waits for its next try does not count as failed. Apps that have not been updated for over 5 days are a failure. GNOME Software's `download-updates` is set false so there is one Flatpak updater.
- **Settings:** `dconf.settings` with explicit keys. Login shell stays the host's bash; the terminal starts zsh from Nix.
- **Editor tooling:** Neovim's plugins, parsers and language servers all come from nixpkgs, so `flake.lock` is their one lock and nothing downloads itself outside a generation.
- **Secrets:** sops-nix with `sops.age.keyFile = ~/.config/sops/age/keys.txt`; a sops template renders the backup environment file.
- **Retention:** `nix.gc` runs weekly with `--delete-older-than 90d`, which is how far back a rollback of this layer goes. Home Manager's own expiry is not used: it leaves the generations of the Nix profile that hold the packages, so nothing would ever be freed.
- **Not committed (public repo):** git identity, SSH host lists, anything work-specific. They live in untracked include files in your home and return with the backup.
- **Trap, sandbox:** a Home Manager file is a symlink into `/nix/store`, which a Flatpak sandbox cannot see. Declared config for a Flatpak app needs a per-app read-only `/nix/store` override or a real file written at activation.
- **Trap, files apps rewrite** (DAW, editor, IDE and Claude Code settings): never a store symlink. They are seeded once or merged at activation, and their live state is covered by snapshots.

### CI: `publish.yml`

Triggers: push to `main`, daily 04:00 UTC, manual dispatch (with a `bump` and a `promote` switch). Never `pull_request` or `pull_request_target`, so a fork cannot reach the signing key. Runner `ubuntu-26.04`, actions pinned by commit SHA, `permissions: contents, packages, issues: write`, one `concurrency` group without cancellation, signing key in a GitHub Environment restricted to `main`. One job:

1. **Bump (the daily run, or a manual run with `bump`; skipped while `HOLD` is committed; also whenever `base.lock` is missing or names another Fedora release than the Containerfile):** copy the current Fedora base into `ghcr.io/amamparo/os:base-<version>`, write `base.lock`, run `nix flake update`, write herdr's newest builds into `home/herdr.json`, commit locally. Fail if the upstream base or the locked nixpkgs is more than 10 days old, so a release that stopped receiving updates cannot hide behind fresh build dates.
2. `just check`, then `nix flake check` (builds the Home Manager activation package).
3. `podman build`, including lint and the image assertions.
4. **VM test** on a deployed, labelled root: a disk-installed VM from `bcvk libvirt run`, running `tests/vm.sh`. Assert in this order: SELinux enforcing; read-only root; no unexpected failed units; `/nix` mounted and the daemon answering; user `aaron` created and given a session, in which the image's own `os-home` unit applies the real config (the two Flatpak units and `vscode-extensions` run nothing; the only failed unit allowed is `os-report`, because the VM has no desktop to show a report on); no SELinux denial other than the ones Fedora's base causes by itself, which `rootfs/usr/share/os/known-denials` lists.
5. Push the bump commit (fast-forward only; a bot push starts no second run).
6. Before anything is signed, a container of the image itself must refuse the two fixture tags (`test-unsigned`, `test-foreign-key`), each for its own reason, reading them without signing in as the laptop does: its own `policy.json`, registries.d entry, key and skopeo decide. Then sign and push with `podman push --sign-by-sigstore-private-key` to a unique tag `YYYYMMDD.<run>-<sha7>`, never overwritten, labelled with git revision and base digest, and read that image back the same way. Only then move `stable` with `skopeo copy --preserve-digests`: always on a push or the daily run, on a manual run only with `promote`.
7. On failure (a run that ran out of time included), or while `HOLD` exists: open or update a GitHub issue, which emails you. A run that moves `stable` closes it.

One run executes and one waits. A push that arrives while the daily run is waiting replaces it, so that day's bump comes with the next daily run.

### CI: `installer.yml`

Triggers: a push to `main` that changes `installer/`, the image's policy or key, `tests/install.sh`, `tests/access-point.sh` or `tests/vm.sh`; and manual dispatch. It needs no secret and has read-only permissions.

1. `installer/build.sh` puts the kickstart into Fedora's network installer ISO, pinned by checksum, in a pinned Fedora container. `ksvalidator` checks the kickstart first.
2. `tests/install.sh` rehearses it in a VM with Secure Boot on and an NVMe disk. The VM's only way to the image is a simulated Wi-Fi network, which `tests/access-point.sh` sets up in one rehearsal ISO and never on the stick. The rehearsal picks that network, types a wrong password and then the right one, types the disk passphrase and the confirmation as the owner will, lets the installer fetch and verify `stable`, boots the installed disk, unlocks it, and runs `tests/vm.sh` with the installer's extra checks (the layout, the image the system follows, a refused unsigned image, the first-boot setup waiting, no Wi-Fi password left anywhere). It then starts two more installs with a working cable, pointed at the two fixture tags: neither may ask about Wi-Fi, and each must be refused for its own reason. Last, a VM with no network at all must ask for Wi-Fi, ask again, and leave its disk as it was.
3. Only then is the installer kept, as the artifact `os-installer`. `just stick` writes the installer of the newest run to a USB stick, and only if that run passed and is at most a week old: the image changes daily, and an installer is trusted only with an image it was rehearsed with.

Tags are never pruned: they are the generation history. Repo settings: secret scanning with push protection, gitleaks in a pre-commit hook and in `just check`, `main` blocks force pushes and deletion, two-factor sign-in on the account.

### Updates, layer by layer

| Layer | Updater | Reboot | If it fails |
|---|---|---|---|
| OS, host packages | daily bot bump and build; `os-update` stages | yours | report at once; image-age alarm |
| CLI tools, dotfiles, settings | same bot bump; applied by `os-home` | arrives with the image | report at once; mismatch alarm |
| GUI apps | nix-flatpak daily timer | no | report at once |
| Backup | restic daily timer | no | report: no good backup in 3 days |
| Firmware | `fwupd-refresh.timer`; report lists pending | you apply | report |
| Bootloader (shim, GRUB) | Fedora's `bootloader-update.service`, automatic | no | health check watches it |
| Fedora and nixpkgs release | a scheduled action, about twice a year, from Phase 6a on: the next pair is built on the side and taken after four green weeks. Until then you: a one-line change each, through the same gate | yours | an issue when the next pair fails; report warns 30 days before `SUPPORT_END`; CI fails on stale inputs |

The last row was to be the one update that is not automatic, as on NixOS, where a channel bump is a deliberate edit. The owner chose on 2026-12-27 to automate it too ([decisions.md](decisions.md)).

**How a Fedora security patch reaches the laptop.** `base.lock` pins the base without freezing it: it moves every day unless `HOLD` is committed.

1. Fedora rebuilds its Silverblue 45 base every day with all current updates.
2. Our 04:00 UTC run copies that day's base into our registry, bumps `base.lock`, rebuilds the image on it (the RPMs we add are fetched fresh too), tests, signs, and moves `stable`.
3. `os-update` checks every 6 hours and stages the new image.
4. Your next reboot applies it.

Worst case from a Fedora update to "staged on the laptop" is about two days. The report escalates when an update is waiting and the running system is more than 7 days old. It counts the age of the running system, because each day's image takes the place of the one that waited. For something urgent: start the workflow by hand, then `just update` (stages now) and reboot. If the daily run goes red, updates stop arriving: the GitHub issue tells you at once and the laptop's image-age alarm fires after 5 days.

### Day to day: changing the machine means changing the repo

| You want | You do | Reboot |
|---|---|---|
| A CLI tool, dotfile, desktop setting or GUI app | Edit `home/`, run `just home-try` (applies the local checkout now), push | no |
| Something on the host (driver, daemon, system package) | Edit `Containerfile` or `rootfs/`, push; CI takes 20 to 35 minutes, `os-update` stages it | yes |
| To try something once | `nix shell nixpkgs#thing` or a toolbox; nothing to clean up | no |

After `just home-try` the report says that the user environment came from a checkout, until you start an image with another one. After a day that notice becomes drift.

### Telling you

- **One user unit, `os-report`** (at each sign-in, four times a day, and whenever `health.json` changes or a repo-owned user unit fails), merges host health with the user-layer checks.
- **Two levels.** A failure raises a critical desktop notification and calls Healthchecks at `/fail`. Drift raises one normal notification when the set of drift items changes. A call to Healthchecks carries two numbers, of failures and of drift, and never a name. "Update ready, reboot when convenient" appears once per staged image.
- **Off-machine:** one Healthchecks.io check. Explicit failures alert at once; the missed-ping timeout (start at 2 days) covers a laptop that cannot run at all.
- **CI:** the GitHub issue, plus the laptop's own image-age alarm (older than 5 days), which also covers a disabled schedule, a registry outage and a dead signing key.

### Rollback paths (each proven once in Phase 6)

| What | Immediate | Durable | Limit |
|---|---|---|---|
| OS, boots but broken | `just os-rollback`: asks which of the two installed systems should start, sets the hold, `bootc rollback`, you reboot | by cause, below | previous deployment |
| OS, does not boot | pick the previous entry in the GRUB menu, then `just os-rollback` and choose the running system: until then the broken one is still the next to start | by cause, below | previous deployment |
| OS, further back | `bootc switch --enforce-container-sigpolicy …:<tag>`, later back to `stable` | by cause, below | any tag ever published |
| Tools, dotfiles, settings | `just home-rollback`: sets the hold, `home-manager switch --rollback`. Apps that the older environment does not declare are uninstalled, and their data stays | by cause, below. The older environment stays until a system with another one starts | generations expire after 90 days |
| App version | `flatpak update --user --commit=…` plus `flatpak mask` | pin `commit=` in the repo | best effort: Flathub prunes |
| App settings and state | `just restore-app <id> <snapshot>`: reflink-copies from the snapshot, then moves the live directory aside to `~/.var/app-before-restore` and never deletes it | restic restore into a side directory | snapshot and restic retention |
| Firmware, bootloader | none | none | accepted |

Durable, by cause, then `just release` clears the hold. It warns while the newest published image is still the one you went back from, and it reminds you that a newer one is not by itself a fixed one:

- **Your own commit:** `git revert`; CI publishes the fix.
- **A bump (base, nixpkgs or herdr):** revert the bump commit and commit `HOLD`, so the next daily run does not bump again; remove `HOLD` when upstream is fixed. The issue nags while it exists.
- **An RPM we add:** pin its version in the Containerfile. `HOLD` does not hold these back. Claude Desktop's repository lists only its newest version: give `dnf5` the address of an older file from the project's GitHub releases in place of the name, with `rpmkeys --import /tmp/key` before it and `--setopt=localpkg_gpgcheck=1`.

After an OS rollback `/etc` reverts to that deployment's copy and `/var` (home, Nix store) stays. The test therefore includes running Nix against the store after rolling back.

### Drift report

- **Host:** `ostree admin config-diff` minus a committed allowlist (this also catches enabled or masked units); layered or overridden packages; `usr-overlay`; tracked image reference other than `stable`; an initramfs built on the laptop; changed kernel arguments; mounts added to `/etc/fstab`; anything in `/var/usrlocal` or `/var/opt`; system-scope Flatpaks; every changed setting of a dnf package source; a `policy.json` in `/etc` or root's home. A hold and a pinned system are notices.
- **User:** `nix profile` entries beyond Home Manager; undeclared Flatpaks, overrides and masks, and remotes, the system's included; declared dconf keys whose value differs, and undeclared keys under the GNOME desktop, shell and mutter paths; user-installed GNOME extensions; executables in `~/.local/bin`; autostart entries; user units not from the image or Home Manager; `mise` and `uv` global tools against the declared list; toolbox and Podman containers (listed). In now: undeclared Flatpak apps and overrides, `nix profile` entries, and the dconf keys. The rest is still to come.
- One allowlist file in the repo for each part, tuned in Phases 4 to 6. The host's is `rootfs/usr/share/os/known-drift`.

### Backup and restore (Google Drive)

- restic 0.20 from nixpkgs through its rclone backend, declared with Home Manager `services.restic` as one user job: backup, forget and prune, then `check --read-data-subset` and `rclone dedupe --dedupe-mode list` (any output is a failure; an open restic issue reports duplicate folders on Drive that `check` misses). `initialize = false`, because a silent re-init could start an empty second repository; the repository is created once by hand.
- rclone gets its remote only from `RCLONE_CONFIG_GDRIVE_*` variables in the sops-rendered environment file, with `RCLONE_CONFIG=/dev/null`, so no writable config file exists. The stored token is the whole JSON rclone produced.
- Google side: your own Cloud project in **Personal** mode, a Desktop client, scope `drive.file`. This avoids the 7-day token expiry of test apps. restic must create the folder itself.
- Scope: `/var/home/aaron` minus caches, user Flatpak binaries, container storage and tool installs the repo reproduces. Wi-Fi passwords, fingerprints, Bluetooth pairings and the Tailscale login are system state: the rebuild runbook lists them as manual re-enrolment.
- **Risks of Drive as the only destination:** whoever holds the laptop's token can permanently delete the repository; a Google account suspension removes the only off-machine copy; `drive.file` ties the repository to one OAuth client (if Google deletes the client, recovery is a new client with the full `drive` scope, written into the restore runbook); pruned data sits in Drive's trash for 30 days, counts against quota (the 15 GB free tier is shared with Gmail and Photos, so audio projects probably need paid storage), and can only be emptied by hand in the web UI. A `restic copy` to a USB disk is the real mitigation; it needs your hands and is listed under Later.

### Fast local check

`just check`: one command on the Mac, the laptop and CI, tools run from pinned containers (docker or podman). hadolint, shellcheck, actionlint, JSON/TOML/YAML validity, `nix flake check --no-build --all-systems`, script unit tests against fixtures, gitleaks, and the repo rules: no `--apply` in any unit; every repo-owned unit triggers the report on failure; no `pull_request` trigger; `matchRepository` present in the policy; every file under `secrets/` is sops-encrypted; the kickstart gives the installer the image's policy and key, installs only the signed image, and holds no passphrase, password or key; lock files in step with their sources. A pre-push hook runs it. Green means safe to push; only CI's gate decides what reaches the laptop. On the Mac the whole check takes under a minute, most of it Nix fetching its inputs. `AGENTS.md` says how checks and their fixtures are laid out. `just build` on the laptop (podman build with `bootc container lint`) is the deeper local check.

## Software manifest

Corrected on 2026-12-28 against the apps and settings of `fedora-init`, and against what Flathub, nixpkgs 26.11 and Fedora 45 carry that day ([research](research-2026-12.md), "Phase 5"). **In** means that the code is in the repo. The status table says what has reached the laptop.

| Name | Home | State and settings |
|---|---|---|
| bat, btop, eza, fd, fzf, gitleaks, herdr, jq, just, lazygit, podman-tui, ripgrep, uv, vim, yq (the Go one), zoxide, gh, AWS CLI, Claude Code, Clojure CLI on JDK 25 | Home Manager | In. No settings of their own |
| zsh with oh-my-zsh | Home Manager | In. Theme `robbyrussell`, plugin `git`, the keys of fzf, `vi` and `vim` open Neovim, `docker` is Podman. The login shell stays bash |
| herdr's desktop app, with the `herdr-core` it needs | The maker's build in the home directory, an exception the owner made ([decisions.md](decisions.md)) | In: `home/herdr.nix`. Its usage report is switched off |
| mise | Home Manager | In. The owner's global tools and versions were never saved, so they are declared once the owner has chosen them again |
| git, git-delta | Home Manager | In. Signing with the SSH key. No commit works until three private files exist: `~/.config/git/identity` (name and email address), `~/.config/git/allowed_signers` and `~/.ssh/id_ed25519`. `/usr/libexec/os/place-keys` makes them |
| Neovim with LazyVim | Home Manager | In: `home/neovim.nix` and `home/files/nvim`. Kotlin has highlighting and a linter, and no language server |
| Brave, Extension Manager, GIMP, Podman Desktop, qpwgraph, Steam | Flatpak | In. Brave is the default browser. `steam-devices` goes in the image only if a controller needs it |
| VS Code, IntelliJ IDEA | Flatpak, if they pass the hardware checklist | In: `home/ides.nix`, with what each needs to reach Podman and the host's shell |
| REAPER with SWS, ReaPack, the Reapertips theme and its settings | Flatpak, if it passes the hardware checklist | In: `home/reaper.nix`. ReaPack is in place and starts by itself once the Flathub build has the library it lacks ([the fix](https://github.com/flathub/fm.reaper.Reaper/pull/124), open on 2026-12-28). The toolbar and track icons are private, because most of them are in a paid pack too: the owner copies them in once |
| Tailscale, snapper | Image | In. Fedora's own packages. The owner signs in to Tailscale once |
| GNOME extensions: AppIndicator, Blur my Shell, No overview | Image | In. Fedora's own packages. The build fails if one does not name the image's GNOME, or if Blur my Shell is older than 75 |
| GNOME extension: window snapping | Image | In. The owner's own, under `rootfs/usr/share/gnome-shell/extensions` |
| Desktop settings: dark style, wallpaper, window buttons, touchpad, keys, empty dash | Home Manager | In: `home/desktop.nix`. Fifteen settings the owner used to tune by hand were never saved. They are set once on the laptop and then declared |
| Terminal: Ptyxis | Base | In. Moonfly colours, starts zsh |
| Built-in panel at 1680x1050, 100% scale, variable refresh | Home Manager | Next. The mode's exact name is read on the laptop first. `monitors.xml` holds the panel's serial number and is never committed |
| Audio: 128 frames for REAPER, the Pro Audio profile of the interface | Home Manager | 128 frames are in. The profile only if the checklist shows that it is needed |
| Fonts for REAPER: Roboto, Fira Sans | Image; Fira Sans from nixpkgs, as a file | In. Fedora 45 has no Fira Sans package |
| Fingerprint login, PipeWire's JACK and `pw-*` tools, Podman | Base | Nothing to add. The user's Podman socket is on |
| Firefox | Not in the image | Taken out on 2026-12-28, once the owner had seen Brave work on the laptop |
| Claude Desktop | Image, from a third-party repository, an exception the owner made ([decisions.md](decisions.md)) | In. Anthropic publishes it for Debian and Ubuntu only |

Left out, and why: JetBrains Toolbox (updates itself outside every generation, and the Flatpak replaces it), every vendor repository, TLP and the RPM Fusion codecs and driver (only if a device test fails), Btrfs Assistant (a root GUI on the host), and everything that only served the old repo's own method.

## Known hardware symptoms

Problems seen on this T14 under the old setup are test items. They are listed with the device checklist in [hardware.md](hardware.md).

## Phases

About 9 to 13 working days in total. Rules for every phase:

- At the start of a session I ask for a go-ahead to commit and push for that phase.
- Every destructive or boot-changing command on the laptop (wipe, `bootc switch`, `bootc rollback`, reboot, uninstall, restore) is shown first and waits for your yes, even though you have said the laptop's contents do not matter. The `just` recipes that do such things confirm too. This is an `AGENTS.md` invariant.
- One phase per session. `docs/plan.md` carries a status line per phase, updated when a session ends.
- Until Claude Code is on the laptop (it arrives with Home Manager in Phase 5), you type the commands there.
- Until Phase 7 is done there is no backup: keep nothing on the laptop you cannot lose.

### Now: up to the go/no-go (about 4 to 5 days)

**Phase 0. Accounts (you, about 45 min).** Two-factor sign-in on GitHub. A Healthchecks.io account with one check; send a test alert and confirm the email arrives. A Google Cloud project in Personal mode with a Desktop client. `docs/runbooks/keys.md` has the steps for those two accounts, under "Getting the three things". Prune the manifest.

**Phase 1. Device trial on stock Silverblue (skipped).** It would have answered, before anything was built, whether this hardware and workload are acceptable on image-based Fedora at all. The owner skipped it on 2026-12-26 and accepts finding that out later ([decisions.md](decisions.md)). The facts it would have recorded are gathered in Phase 3, by the installer's rehearsal and then on the installed laptop. The workload and the checklist in [hardware.md](hardware.md) are tried in Phase 5.

**Phase 2. Repo, local check, keys (Mac, about half a day).**
1. `git init`, create `amamparo/os` (public), apply the repo settings.
2. Commit the skeleton: `TODO.md` unchanged, `AGENTS.md` (invariants and traps, not inventories), `docs/plan.md` (this plan), `docs/decisions.md` (including the two exceptions you granted to TODO.md's `fedora-init` rule: names, and the symptoms list), `docs/hardware.md`, `docs/research-2026-12.md` (dated facts with source URLs), `justfile`, `tests/`, hooks, and a minimal locked flake with an empty Home Manager config and its check.
3. With you, by `just keys`, which `docs/runbooks/keys.md` describes (tools run in a container): age key (recipient committed, key to the password manager); signing key pair (public key committed; private key and passphrase to the password manager and the GitHub Environment; no copy written to disk); authorize Google once and keep the whole token; encrypt the restic password, Google client and token, and alert URL into `secrets/`.

Verify: `just check` passes; every rule fails on a deliberately broken fixture, including a broken home module evaluated on the Mac.

**Phase 3. Minimal image, whole pipeline, laptop installed (Mac, CI and laptop, 2 to 3 days).** Go or no-go for the whole design.
1. Containerfile with Nix, the trust files and `os-update`; the complete `publish.yml`; the two fixture tags.
2. Establish what the CI VM proves: `bcvk ephemeral` is tried, and if it is not enforcing on a labelled, deployed root, the test moves to a disk-installed VM (`bcvk to-disk` or libvirt).
3. Pipeline checks: a green run; `stable` is signed and pulls under the policy; both fixtures are refused; a deliberately failing commit leaves `stable` unmoved and the issue email arrives; the scheduled path runs once by manual dispatch; the package is made public.
4. The one-shot installer. `installer/` puts a kickstart into Fedora's own network installer, which then installs `ghcr.io/amamparo/os:stable` straight onto an encrypted disk and verifies it with the image's own policy and key. The `installer` workflow rehearses it in a VM with Secure Boot on: the install as you will do it, a boot of the result under `tests/vm.sh`, and a refusal of both fixtures. Only an installer whose rehearsal passed is kept.
5. On the Mac, `just stick` writes that installer to a USB stick. On the laptop, [runbooks/install.md](runbooks/install.md): start from the stick, join the Wi-Fi when the installer asks, type the disk passphrase, confirm, wait until the laptop turns itself off, start it again, and make the account `aaron` in GNOME's first-boot setup. This wipes the disk.
6. On the installed laptop: record the facts in [hardware.md](hardware.md), and confirm that `bootc status` names the signed image and that `bootc upgrade --check` verifies it under the image's own policy.

**Go or no-go:** the Nix daemon and a small build work under enforcing SELinux, in the VM and on the device, with no SELinux denial other than the ones Fedora's base causes by itself ([decisions.md](decisions.md), Accepted limits). If it cannot be made to work within about one extra day, stop: TODO.md forbids weakening SELinux.

From here the laptop follows `stable`, so every later phase lands on the real hardware after a reboot. Corrects `install.md` from what was actually typed, and writes the rotation part of `keys.md`, `release-upgrade.md`, and the first draft of `rebuild.md`.

### Then: finish and prove (about 5 to 8 days)

**Phase 4. Health, drift, snapshots, holds (1 to 2 days).** `os-health`, the drift script, snapper config, hold handling, the `just` recipes, each with fixture tests, then checked on the device.

**Phase 5. User layer and workload (3 to 5 days).**
1. Home Manager modules, the manifest, sops wiring, the restic job (repository not yet created), `os-home`, `os-report`.
2. Port the workload: REAPER settings (seeded, not symlinked), Neovim with its language servers and plugins, GNOME extensions and keybindings, audio settings, the monitor configuration, and a fix for each hardware symptom that reproduces on the device.
3. Place the age key on the laptop; log in and let `os-home` apply.
4. Work through the checklist in [hardware.md](hardware.md). Each failure gets a named home with your say: an image package, a vendor build in your home, or dropped.

Verify: `nix flake check` green in CI; the VM test activates the real config as specified in CI step 4; on the device no SELinux denial beyond Fedora's own; the whole hardware checklist passes on the finished image, or each failure has its named home.

**Phase 6. Proofs (laptop, about 1 day).**
- OS: `bootc rollback`; booting the previous deployment from the GRUB menu; a switch to an older tag and back to `stable`; Nix still works after each.
- One upstream-style rollback end to end: revert a bump commit, commit `HOLD`, see the fixed image arrive, release.
- User layer rollback with the hold; app version rollback; `restore-app` leaving the moved-aside copy in place.
- Signature: a switch to `test-unsigned` and to `test-foreign-key` both fail and leave the deployment unchanged.
- A staged update does not reboot the machine and applies on your reboot.
- Planted drift of each class appears in the report; a deliberately failed unit produces the desktop notification and the Healthchecks alert; an old image trips the age alarm.

Each proof goes into `docs/proofs.md` as a short redacted excerpt with its date (the repo is public: no ping URLs, account names or serials), with the count of red pipeline days since Phase 3. Writes `rollback.md`.

**Phase 6a. Automatic release upgrades (Mac and CI, about 1 day).** A scheduled workflow takes the next Fedora release as soon as Fedora calls it released, never a development branch, together with the nixpkgs and Home Manager release that carries the same GNOME. Every day it builds that pair on the side and puts it through the whole gate: the VM test, the signature checks, and the installer's rehearsal on the next release's own network installer. It publishes nothing the laptop follows. After 28 green days in a row it commits the pair to `main` (the base, `base.lock`, the flake's inputs, the installer's pinned ISO), and the usual pipeline moves `stable`. On the laptop, the report says that the next restart is a release upgrade, and the last deployment of the old release is pinned before the new one is staged. A pair that fails opens the issue; the `SUPPORT_END` warning is the backstop. `TODO.md` names Fedora 45 and GNOME 51, and only the owner changes it. Verify: the workflow run against Fedora's development branch, with the commit step held back; the first real run comes when Fedora 46 and its matching nixpkgs release both exist, around June 2027.

**Phase 7. Backup and restore drill (laptop, about 3 h).** Create the repository, first backup, then the drill: snapshots, restore into a side directory with `--verify`, `check`, dedupe list. Writes `restore.md` from what worked.

**Phase 8. Rebuild drill (you, about 4 h).** Wipe the laptop and follow `rebuild.md` literally, using only the repo, the backup and the key. Fix every gap the drill exposes. Then pin the known-good deployment; the machine is in service.

**Later.** A second backup copy (`restic copy` to USB); TPM unlock through systemd-pcrlock; the Home Manager closure inside the image; automated bumps of action pins.

## Unverified until built (each has a fallback)

| Assumption | Proven in | Fallback |
|---|---|---|
| The workload is acceptable as Flatpaks on this hardware (DAW latency and plugins, Steam, IDEs reaching the host) | 5 | Per app: an image package, a vendor build in your home, or dropped |
| The hardware works on the image without RPM Fusion or TLP | 5 | Add the one package the failing test needs |
| Anaconda puts home on its own subvolume | 3, in the installer's rehearsal and on the device | Record the real layout and adapt the snapshot unit |
| The Google Personal-mode token still works after its first 7 days (the sign-in and a first Drive call worked on 2026-12-26) | 7 | External app published "In production" |
| Fedora's Nix RPM works on a `/var/nix` bind mount under enforcing SELinux | Settled in the deployed VM in 3: it works, with no policy module. The device is still open | A policy module only for the denials seen; else no-go |
| `bcvk ephemeral` gives an enforcing, labelled, deployed root | Settled in 3: it does not (SELinux off, no deployment) | Disk-installed VM in CI, which is what the pipeline uses |
| Mirroring the base into GHCR and building from `base.lock` | Settled in 3: it works | Resolve the digest inside each run; base regressions are then waited out on a hold |
| Fedora's installer deploys the image onto an encrypted btrfs disk and the result boots (upstream tests no such combination) | 3, in the installer's rehearsal and on the device | Install stock Silverblue 45 and run `bootc switch --enforce-container-sigpolicy`, as first planned |
| bootc honours `policy.json` and `registries.d` under `/usr/share` | Proven in 3, in the rehearsal: the installed system has no `/etc` copy, accepts `stable` and refuses both fixtures. Seen again on the device in step 6 | Keep `/etc` copies and add them to the drift check |
| Removing `gnome-software-rpm-ostree` has no side effect | 3 | Keep it and rely on `download-updates=false` |
| A staged update applies on an ordinary reboot (upstream says this may change) | 3 onward, formally in 6 | Report "staged but not booted"; add a shutdown-time apply |
| snapper works on the home subvolume under SELinux | 4, in the pipeline's VM, the installer's rehearsal and on the device | A root timer with plain `btrfs subvolume snapshot -r` |
| Home Manager activation fits in the CI VM | 5 | The runner-built activation package is the gate; the VM proves the daemon and a small build |
| Host fonts and declared config are visible inside Flatpak sandboxes | 5 | Per-app override |
| cache.nixos.org covers the declared tools | 5, by CI timing | Replace the package that builds locally |
| `rpm-ostree db diff` works between container deployments | Settled in 4 on a simulated host: it works. Seen on the device in 6 | Ship an RPM list file in the image |
| Healthchecks' free plan sends email alerts | 0 | Another channel or the paid plan |
| The scheduled workflow stays enabled through bot commits | Over time | The laptop's image-age alarm; re-enable by hand |

## Critical files

- `Containerfile`, `base.lock`, `rootfs/usr/share/containers/{policy.json,registries.d/os.yaml}`, `rootfs/usr/lib/systemd/{system,user}/os-*`, `rootfs/usr/libexec/os/*` (health, drift, report, restore)
- `flake.nix`, `flake.lock`, `home/*.nix`, `.sops.yaml`, `secrets/`
- `.github/workflows/{publish,installer}.yml`, `justfile`, `tests/`, `installer/`, `stick.sh`
- `AGENTS.md`, `docs/plan.md`, `docs/decisions.md`, `docs/hardware.md`, `docs/research-2026-12.md`, `docs/proofs.md`, `docs/runbooks/*`

`AGENTS.md` says how docs here are written.

## Verification

- **The installer:** the `installer` workflow installs the signed image in a VM with Secure Boot on, boots it and sees both fixtures refused, before any installer is kept.
- **Every change:** `just check` locally, then the CI gate: flake check, image build with lint and assertions, VM boot on a deployed root with Home Manager activation and no SELinux denial beyond Fedora's own, signed push, verified pull of `stable`, both fixtures refused.
- **Once, on the device (Phases 3 to 6):** the `/usr/share` trust policy, Nix under enforcing SELinux, the hardware checklist on the finished image, every rollback path, signature enforcement, no self-reboot, drift reporting, the notification channels, the image-age alarm.
- **Once, end to end (Phases 7 and 8):** restore drill, then a full rebuild from a blank disk with only the repo, the backup and the key.
- **Ongoing:** the daily report and the Healthchecks timeout say whether hands-off is still working.
- Tests ship with the behaviour they cover: each script under `rootfs/usr/libexec/os/` has fixture-driven tests under `tests/`, run by `just check`, and CI shows the count.
