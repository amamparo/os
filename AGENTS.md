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
- **`fedora-init` is read only for its apps and settings, and only until Phase 5 is done.** Its method is never ported. `docs/decisions.md` records this exception and the two that are used up.

## The local check

`just check` is the fast check: green means safe to push. Only CI decides what reaches the laptop. Run `just hooks` once in a new clone, so that commits and pushes run it.

- Each line of `tests/images` is one check. Its script is `tests/checks/<check>.sh`, run inside that pinned image with the tree under test as the working directory.
- A check must pass on the repo and reject every tree under `tests/fixtures/<check>/`. A fixture directory is named after the text its failure must print, up to the first dot. A tree named `pass` must pass.
- A new rule or check ships with a fixture that fails it. Its script skips `tests/fixtures`, or the repo's own run would trip over the broken trees.
- Secrets are sops files in JSON under `secrets/`: the `plaintext-secret` rule reads no other format.
- The `flake` image stays on the Nix version Fedora ships, so the lock file is checked by the Nix that reads it on the laptop.
- Keys and secret values are the owner's alone. The owner makes them with `just keys`, which `docs/runbooks/keys.md` describes. Never ask for one, and never run `just keys`, `keys.sh` or that runbook's commands.
- A check in `tests/vm.sh` for something new in the image fails in the `installer` run that its own push starts, because that run installs `stable` before the new image is there. Start the workflow again once `publish` has moved `stable`, and count that run.
- `/usr/libexec/os/place-keys` puts the real key on the laptop, and only the owner runs it there. The `host` check rehearses it on a terminal of its own, with the real `age`, `ssh-keygen` and `git` and a throwaway key.
- `just keys-rehearsal` is the test for `keys.sh`. It runs on a scratch copy with throwaway keys, so you may run it, and it must pass after any change to `keys.sh`. It needs a container runtime on the host, so `just check` does not include it.
- `just stick-rehearsal` is the test for `stick.sh`. It runs on a Mac against stand-in disks, so you may run it, and it must pass after any change to `stick.sh`. Never run `just stick` or `stick.sh`: they erase a disk.
- The `host` check runs the scripts in `rootfs/usr/libexec/os` against stand-ins for the tools they call, each scenario on a stage of its own. A scenario is a function in `tests/checks/host.sh` whose name starts with the script's name, and it runs because of that name alone. `snapshots` has none: `tests/vm.sh` tests it on a real btrfs filesystem. The fixtures are `sed` scripts, each of which breaks one script; a fixture is named after the laptop that the scenario which must notice begins with, and only that scenario runs on it. The stand-ins answer as the real tools were seen to answer (`docs/research-2026-12.md`), so a change to what a script asks a tool is proven against the real tool, not by this check.
- The `network` check rehearses `installer/network.sh` on a terminal of its own, with stand-ins for `nmcli` and `curl`. The stand-ins answer only the commands the real ones were seen to answer in the installer, so a change to what the script asks them is proven by the `installer` workflow, not by this check. Each of its fixtures is `installer/network.sh` with one change, so they are made again from the script when its dialogue changes.
- The USB installer is proven by the `installer` workflow, which builds it, joins a simulated Wi-Fi network and installs the signed image with it in a VM, boots the result, sees both fixtures refused, and sees a VM with no network leave its disk alone. A change to `installer/`, `tests/install.sh`, `tests/access-point.sh` or `tests/vm.sh` is proven by a run of it, and the owner's stick is only ever written from an installer that passed.
- The image's boot test is `tests/vm.sh`. It runs in the two workflows' VMs, so a change to it, to a unit or to the Containerfile is proven by a pipeline run. The owner runs it on the laptop too, as `vm.sh laptop` (`docs/hardware.md`). That mode adds no account and stops no timer, as the VM's modes do, and the `installer` workflow rehearses it. `just build` proves only that the image builds and passes its own assertions.

## Traps

- In the image, nothing goes in `/opt` or `/usr/local`. Both are links into `/var`, so their contents would never update with the image.
- The stock `bootc-fetch-apply-updates` units reboot the machine. They stay disabled.
- Nothing from the Nix store is installed as a system unit.
- A script reads the installed systems with `rpm-ostree status --json`, never with `bootc status`, which waits for as long as an update is being fetched and logs an SELinux denial on every call from a unit's script.
- `bootc rollback` swaps the two systems, so running it twice changes nothing, and after a pick in the boot menu the broken system is still the next to start. `/usr/libexec/os/rollback` asks which one is wanted and checks the result.
- systemd reports a unit that a condition skipped as a success, and snapper reports an empty list when its directory is broken. A check looks for the result it wants (a recent stamp, a recent snapshot), not for the absence of an error. In `/usr/libexec/os/health`, a fact that cannot be read is a failure.
- The address for alerts is a secret. `/usr/libexec/os/report` gives it to `curl` through a pipe, never as an argument, and prints nothing that `curl` says. What it sends is counts, because a unit's or a file's name can name the owner.
- `sops-nix.service` is skipped while the key is missing, or every switch would fail, so a check looks for the unlocked secret and not for a failed unit. The image, `os-home` and the `flake` check each copy `secrets/` beside `home/`: sops-nix reads the locked file from the flake.
- `known-drift`, `known-user-drift` and `known-denials` in `rootfs/usr/share/os` are lists of patterns, and an empty pattern matches everything: a script that reads one treats an empty or missing list as unreadable. A line is added only once its cause is known to be Fedora's own or the owner's normal use.
- To check the host again, `os-health-request.service` is started and not `os-health.service`, because starting a unit that is already running does nothing.
- The pipeline commits to `main` every day and is the only writer of `base.lock` and `home/herdr.json`. Pull before you commit.
- The image's policy refuses local images too (`containers-storage:` and image tar files), not only unsigned ones from the registry. The pipeline's VM therefore boots a copy of the image with an open policy. A test that needs a wider policy changes that copy, and `rootfs/usr/share/containers/policy.json` stays as it is.
- Fedora's installer fetches the image under its own policy, which accepts anything. The kickstart's `%pre` gives it the image's policy, registries.d entry and key, and `--erroronfail` stops the install if that fails.
- Fedora's installer copies to the installed system what a `%pre` script prints, its own logs, and every saved NetworkManager profile with its password. `installer/network.sh` therefore speaks only to the terminal and makes its Wi-Fi profile with `save no`.
- A text-mode kickstart install boots to a console unless the kickstart says `xconfig --startxonboot`, and the account is made only by GNOME's first-boot setup, which `firstboot --disable` would hide. Either mistake leaves a laptop nobody can sign in to.
- A unit of the user's session asks for the internet with `/usr/libexec/os/online`. The question that root's units ask NetworkManager is refused to a session without a seat, such as the one in the test VMs, and a condition that fails skips the unit in silence.
- Every unit that Home Manager makes needs `OnFailure=os-user-failed@%n.service` and `OnSuccess=os-user-succeeded@%n.service`. `home/default.nix` lists them, and the `flake` check stops at one that is missing. A unit of the image's own needs both too, or a failure of it is reported for ever.
- Signing out of GNOME restarts the session's message bus. A `flatpak` that holds a connection to it ends with exit code 1 and no message, so the units that install and update apps run without a bus. The next sign-in clears systemd's list of failed units, so failures are also kept in `~/.local/state/os/failed`.
- `home/herdr.nix` turns on lingering: the owner's units start with the laptop, before anybody signs in, and one user manager serves every session until the restart. A timer with `OnStartupSec` therefore does not fire again at a sign-in. One whose work must go on then is `PartOf=graphical-session.target`, wanted by it, and uses `OnActiveSec`.
- systemd starts `OnSuccess=` also for a run that an `ExecCondition=` skipped, and not for one that a `Condition…=` skipped. Only `ExecStart=` of the started unit can tell the two apart, by `$MONITOR_SERVICE_RESULT`.
- systemd ends the start of a user unit after 45 seconds, `ExecCondition=` included, unless it is `Type=oneshot`. That counts as a failure, not as a skipped run, so a condition that waits stays well below it.
- A unit of Home Manager's that runs a script of the image has `ConditionPathExists=` on it, because a rollback can bring back a system from before the script. The `flake` check stops at one that has none.
- Home Manager leaves the user's units alone while the session is still starting, and says so only in its output. `os-home` is therefore `Type=exec` and waits for the session, and a unit that Home Manager starts and that takes long is `Type=exec` too.
- A Home Manager file is a symlink into `/nix/store`. A Flatpak sandbox cannot see it, and an app that rewrites its own settings breaks on it. Such files are written as real files at activation.
- REAPER writes its settings when it closes, over whatever is there, so `reaper-settings` waits until it is closed. A line in `home/reaper.nix` wins at every sign-in over what the owner set in REAPER.
- Flatpak permissions of an app that `home/*.nix` declares are put back every hour, so a change made in Flatseal or with `flatpak override` does not last. They are changed in the repo.
- `bcvk libvirt run` ignores `--disk-size`. `--root-size` sets the size of the VM's disk.
- `tests/install.sh` runs `vm.sh laptop` in its VM too, where no app is installed, so a check for the laptop alone also asks `systemd-detect-virt`.

## Writing docs here

Document invariants and traps, not inventories. Point at the file that is the source of truth instead of copying it. When a line turns out wrong, correct it in place.
