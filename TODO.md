# os: north star and non-negotiables

For Claude Code. This file says what to build and what must always hold. How you build it (tools, layout, schedules, naming) is your call. Choose the simplest design that meets the north star, and check every choice against current docs, because this ecosystem changes monthly and your training data is stale.

Repo: `amamparo/os` (public). Machine: ThinkPad T14 (Intel), Fedora 45, GNOME 51.

## North star

My laptop is fully described by this one repo, runs itself, and can always go back.

- **Rebuild.** A blank disk becomes my machine again from the repo, plus my backup and one secrets key. The steps are written down and have been proven once.
- **Hands-off.** Once the first boot is set up, the only thing I do routinely is reboot. The OS, my tools and my apps keep themselves up to date.
- **Rollback.** When something breaks I can go back, and a rollback brings back as much as possible: the OS, my tools and config, my apps, and their settings and state. Every rollback path has been tested once.
- **No drift.** The repo is the source of truth. Installing or changing something means changing the repo, and anything on the machine that the repo doesn't know about gets reported.

## Non-negotiables

### Shape

- Fedora, not NixOS. The system is a custom Fedora bootc image, defined by a plain Containerfile (no BlueBuild) and built, signed and published by CI.
- My user environment (CLI tools, dotfiles, desktop settings, app list) is declared with Nix and Home Manager.
- One public repo holds both.
- The baseline is a fresh Fedora 45 / GNOME 51 install. That means Fedora's own Silverblue image, since a bootc image needs the Atomic edition, and not a Universal Blue image. Add only what I ask for, or what the hardware proves it needs when tested on the device.
- Do not read, port from, or model anything on `amamparo/fedora-init`. This is a clean start.

### Behaviour

- Every kind of software has one home. Host-level software goes in the image, and only when it truly has to be on the host. CLI tools, dotfiles and settings go in Home Manager. GUI apps are Flatpaks declared in the repo.
- Updates are automatic at every layer, and the machine never restarts itself. Updates that need a reboot wait for mine.
- Hands-off must not mean silently broken. When an update, backup or check fails, I get told.
- Rolling back settings and state must not silently discard my documents or recent work.
- Data and secrets live outside the repo and have their own tested restore path: an off-machine backup, and a key I keep elsewhere.

### Safety

- The repo is public, so no secret ever lands in it in plain text.
- Never weaken the OS's security to make something work. SELinux stays enforcing, Secure Boot stays on, and the laptop only installs images it can verify.
- `main` publishes what my laptop installs automatically, so nothing reaches it unchecked.
- Ask me before running anything destructive or boot-changing on the laptop.
- A fresh LLM session must be able to maintain this. Keep the conventions written down in the repo, and keep a fast local check that tells you whether a change is safe.

## Ask me before you build

- My username and hostname.
- The software I want, from scratch: apps, tools, and anything that must run on the host.
- Which secrets the machine needs, and where the key will live.
- Where off-machine backups should go.
- Any choice where being more hands-off costs rollback depth, or the reverse.
