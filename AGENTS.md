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

## Traps

- In the image, nothing goes in `/opt` or `/usr/local`. Both are links into `/var`, so their contents would never update with the image.
- The stock `bootc-fetch-apply-updates` units reboot the machine. They stay disabled.
- Nothing from the Nix store is installed as a system unit.
- A Home Manager file is a symlink into `/nix/store`. A Flatpak sandbox cannot see it, and an app that rewrites its own settings breaks on it. Such files are written as real files at activation.

## Writing docs here

Document invariants and traps, not inventories. Point at the file that is the source of truth instead of copying it. When a line turns out wrong, correct it in place.
