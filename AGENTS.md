# os

One public repo that describes one laptop: a custom Fedora bootc image, plus a Nix and Home Manager user environment. The goal is the ethos of NixOS without leaving Fedora.

`TODO.md` is the owner's statement of what to build and what must always hold. Read it first. It wins over everything else here, and only the owner edits it.

## Read before working

- `docs/decisions.md`: what is decided, by whom, and the limits accepted. Reopening a decision is the owner's call, not yours.
- `docs/plan.md`: the design, the phases, and a status table saying what exists. Until that table says a phase is done, its build, check or CI does not exist. Work one phase per session and update the table when the session ends.
- `docs/research-2026-12.md`: facts checked against primary sources. Fedora 45, GNOME 51, bootc and the Nix releases used here are newer than model training data. Trust that file over memory, and read current upstream docs before relying on anything it does not cover.
- `docs/hardware.md`: the device checklist and known hardware symptoms.

## How TODO.md's rules apply here

These add to `TODO.md`; they repeat none of it.

- **Destructive or boot-changing** means a wipe, `bootc switch`, `bootc rollback`, a reboot, an uninstall, a restore or a firmware update. Show the exact command and wait for the owner's yes, every time. An earlier yes does not carry over. A `just` recipe that does one of these confirms too.
- **"Never restarts itself"** covers every unit, timer and script: none reboots the machine or runs `bootc upgrade --apply`.
- **If something works only with SELinux, Secure Boot or image verification relaxed,** stop and tell the owner. There is no temporary exception.
- **Public repo** covers commit messages, CI logs and docs as well as files, and covers alert URLs, account names and serial numbers as well as secrets. The owner's email address appears only as git author metadata, never in content.
- **Commit and push only on the owner's go-ahead.** No pull requests.
- **Never fix something only on the laptop.** The fix goes in the repo and reaches the laptop from there.
- **Host-level software comes only from Fedora's own repositories.** A third-party repository, or any exception to the one-home-per-kind split, is the owner's decision.
- **Anything that can fail on the laptop reports its failure,** and new behaviour ships with its tests in the same commit.
- **`fedora-init` stays unread.** The two exceptions the owner granted are both used; `docs/decisions.md` records them.

## The local check

`just check` is the fast check: green means safe to push. Only CI decides what reaches the laptop. Run `just hooks` once in a new clone, so that commits and pushes run it.

- Each line of `tests/images` is one check. Its script is `tests/checks/<check>.sh`, run inside that pinned image with the tree under test as the working directory.
- A check must pass on the repo and reject every tree under `tests/fixtures/<check>/`. A fixture directory is named after the text its failure must print, up to the first dot. A tree named `pass` must pass.
- A new rule or check ships with a fixture that fails it. Its script skips `tests/fixtures`, or the repo's own run would trip over the broken trees.
- Secrets are sops files in JSON under `secrets/`: the `plaintext-secret` rule reads no other format.
- The `flake` image stays on the Nix version Fedora ships, so the lock file is checked by the Nix that reads it on the laptop.
- Keys and secret values are the owner's alone. The owner makes them with `just keys`, which `docs/runbooks/keys.md` describes. Never ask for one, and never run `just keys`, `keys.sh` or that runbook's commands.
- `just keys-rehearsal` is the test for `keys.sh`. It runs on a scratch copy with throwaway keys, so you may run it, and it must pass after any change to `keys.sh`. It needs a container runtime on the host, so `just check` does not include it.
- `just stick-rehearsal` is the test for `stick.sh`. It runs on a Mac against stand-in disks, so you may run it, and it must pass after any change to `stick.sh`. Never run `just stick` or `stick.sh`: they erase a disk.
- The `network` check rehearses `installer/network.sh` on a terminal of its own, with stand-ins for `nmcli` and `curl`. The stand-ins answer only the commands the real ones were seen to answer in the installer, so a change to what the script asks them is proven by the `installer` workflow, not by this check. Each of its fixtures is `installer/network.sh` with one change, so they are made again from the script when its dialogue changes.
- The USB installer is proven by the `installer` workflow, which builds it, joins a simulated Wi-Fi network and installs the signed image with it in a VM, boots the result, sees both fixtures refused, and sees a VM with no network leave its disk alone. A change to `installer/`, `tests/install.sh`, `tests/access-point.sh` or `tests/vm.sh` is proven by a run of it, and the owner's stick is only ever written from an installer that passed.
- The image's boot test is `tests/vm.sh`. It runs in the two workflows' VMs, so a change to it, to a unit or to the Containerfile is proven by a pipeline run. The owner runs it on the laptop too, as `vm.sh laptop` (`docs/hardware.md`). That mode adds no account and stops no timer, as the VM's modes do, and the `installer` workflow rehearses it. `just build` proves only that the image builds and passes its own assertions.

## Traps

- In the image, nothing goes in `/opt` or `/usr/local`. Both are links into `/var`, so their contents would never update with the image.
- The stock `bootc-fetch-apply-updates` units reboot the machine. They stay disabled.
- Nothing from the Nix store is installed as a system unit.
- The pipeline commits to `main` every day and is the only writer of `base.lock`. Pull before you commit.
- The image's policy refuses local images too (`containers-storage:` and image tar files), not only unsigned ones from the registry. The pipeline's VM therefore boots a copy of the image with an open policy. A test that needs a wider policy changes that copy, and `rootfs/usr/share/containers/policy.json` stays as it is.
- Fedora's installer fetches the image under its own policy, which accepts anything. The kickstart's `%pre` gives it the image's policy, registries.d entry and key, and `--erroronfail` stops the install if that fails.
- Fedora's installer copies to the installed system what a `%pre` script prints, its own logs, and every saved NetworkManager profile with its password. `installer/network.sh` therefore speaks only to the terminal and makes its Wi-Fi profile with `save no`.
- A text-mode kickstart install boots to a console unless the kickstart says `xconfig --startxonboot`, and the account is made only by GNOME's first-boot setup, which `firstboot --disable` would hide. Either mistake leaves a laptop nobody can sign in to.
- A Home Manager file is a symlink into `/nix/store`. A Flatpak sandbox cannot see it, and an app that rewrites its own settings breaks on it. Such files are written as real files at activation.

## Writing docs here

Document invariants and traps, not inventories. Point at the file that is the source of truth instead of copying it. When a line turns out wrong, correct it in place.
