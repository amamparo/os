# Decisions

What has been decided, by whom, and the limits accepted with it. `TODO.md` holds the requirements these decisions serve. A session working in this repo does not reopen a decision by itself: it asks the owner. The reasoning behind them, including the comparison with the owner's older `fedora-init` setup, is in the Context section of [plan.md](plan.md).

## The owner's decisions (2026-12-26)

| Topic | Decision |
|---|---|
| User, host | `aaron`, `thinkpad` |
| Laptop contents | Nothing on it needs keeping, so wiping is fine. Each destructive step is still shown and confirmed first |
| Software and settings | The apps and settings of `fedora-init`, replicated as far as they fit this repo's design and rules, decided on 2026-12-28. What does not fit is left out. Before that the decision was names only |
| Old hardware fixes | Symptoms list only: known problems are test items in [hardware.md](hardware.md), and fixes are written from scratch |
| Device trial | Skipped, decided during Phase 3 on 2026-12-26: the owner accepts the risk that a must-have turns out not to work on image-based Fedora only after the build. The hardware checklist runs once, on the finished image |
| Install | One shot, decided during Phase 3 on 2026-12-26: the laptop is installed straight from this repo's signed image, with no stock Silverblue install and no first switch. The owner chose this knowing the session's estimate of about a day of new work for it |
| Install network | Wi-Fi, decided during Phase 3 on 2026-12-26: the owner has no network cable, so the installer asks for the Wi-Fi network and its password and joins it. It first checks that it can fetch the image, and it goes no further until it can |
| Backups | Google Drive, as the only off-machine copy for now |
| Secrets key | One age key, kept in the owner's password manager |
| Base image | Fedora's official Silverblue 45. The GHCR package is public, which cannot be undone |
| User layer delivery | Ships inside the signed image and is applied at login after a reboot |
| Firmware | Notify only. The owner applies it |
| Disk unlock | LUKS passphrase at boot, no TPM enrolment. Kept on 2026-12-27, after the install: the owner weighed unlock by the TPM, which would let anyone holding the laptop reach the sign-in screen, and chose to go on typing the passphrase |
| Release upgrades | Automatic, decided 2026-12-27. A scheduled action builds the next Fedora release on the side from the day it exists, and moves the repo to it once the matching nixpkgs release exists too and the pair has passed the whole gate four weeks in a row. The laptop says that the next restart is a release upgrade, and keeps the last system of the old release pinned. The owner accepts that nobody tries a new release on this hardware before it lands, with rollback as the net. Built after the rollback proofs ([plan.md](plan.md), Phase 6a) |
| Window snapping | The owner's own extension from `fedora-init` comes along, decided on 2026-12-28: Super+Alt+arrows, cycling through 1/2, 2/3 and 1/3. It ships in the image, so it rolls back with the GNOME Shell it must match. It had never run on GNOME 51, and CI does not test the desktop, so its first proof is on the laptop |
| Terminal | Fedora's own (Ptyxis) with the Moonfly colours, starting zsh, decided on 2026-12-28. Ghostty would have needed a third-party repository in the image |
| Browser | Brave only, and the default without being asked, decided on 2026-12-28. Firefox left the image once Brave worked on the laptop. The policy that stops Brave from asking makes it say that it is managed by an organization. The owner accepts that there is then no spare browser if the Brave Flatpak breaks |
| herdr | Both the terminal program, from nixpkgs, and the desktop app, decided on 2026-12-28. The app is on neither Flathub nor nixpkgs, so the maker's build in the home directory is an exception to the rule that apps are Flatpaks. Its daily usage report is switched off |
| Claude Desktop | The unofficial repackaging of Anthropic's Debian package, from its volunteer's repository, built into the image, decided on 2026-12-28. An exception to the rule that host software comes only from Fedora. The owner accepts that this repository is trusted as root, and that the daily build fails and no update arrives while it is broken. None of its scripts run in the build, and no file of it is setuid. It makes each update about 300 MB bigger, also one that changes only a document. Nothing says so when its volunteer stops making new versions |
| IntelliJ's terminal | It runs on the host, so that `podman` and `systemctl` work in it, decided on 2026-12-28. The owner accepts that any plugin can then run anything as the owner: its sandbox protects nothing |
| After a sign-out | herdr's terminals and agents go on, decided on 2026-12-28. Home Manager therefore turns on lingering, and the owner's units start with the laptop, before anybody signs in |
| Battery | It charges to 100%, decided on 2026-12-28. GNOME's own limit of 80% stays off |
| Ansible | Neovim has no tools for it, decided on 2026-12-28. Playbooks are plain YAML there |
| The old setup's REAPER icons | They stay out of this repo, because they belong to a paid pack. The owner copies them into REAPER's directory once, by hand |

### Exceptions to TODO.md's `fedora-init` rule

`TODO.md` says not to read, port from or model anything on `fedora-init`. The owner granted three exceptions. The first two have been used and are closed:

1. **Names only.** It was read once to list which apps, tools and host packages it installs. The result is the software manifest in [plan.md](plan.md).
2. **Symptoms list.** Hardware problems it had already diagnosed on this machine are recorded in [hardware.md](hardware.md) as test items, with no code or config.
3. **Apps and settings** (2026-12-28, for Phase 5). It may be read for which apps it installs and how it sets them up, so that Phase 5 can bring the same result here, built the way this repo builds things. Its method is not ported: no Ansible, no installers, no root changes from the user layer. Where the two repos disagree, this one's rules win. The exception ends with Phase 5.

The rule stands for everything else.

## Design decisions

Made during planning, where the owner asked for a recommendation or `TODO.md` leaves the how open. The owner may change any of them.

- **Host-level software:** only what must be on the host, and only from Fedora's own repositories: Nix and its daemon, Tailscale, snapper, GNOME extensions, fonts that Flatpak apps need, `jq` and `libnotify` if the base lacks them. A third-party repository is added only with the owner's say, because one broken vendor repo fails the daily build. No Docker Engine (Podman is in the base; `docker` becomes an alias). No libvirt/KVM (the Atomic base excludes qemu; VM tests run in CI).
- **Secrets:** sops-encrypted files in the repo hold only what a rebuild needs to reach the backup: restic password, Google OAuth client and token, alert URL. Personal secrets (SSH keys, tokens, browser logins) live in the home directory and return with the backup. Ciphertext in a public repo is harvestable forever, so the age key is post-quantum (age 1.4 or later).
- **Gate:** no pull requests, no staging branch. A push to `main` builds, tests, and only then signs and moves the `stable` tag. The laptop accepts nothing unsigned from this repo's registry.
- **The base is pinned through a mirror.** A daily bot commit copies the current Fedora base into this repo's registry and records its digest in `base.lock`, next to `flake.lock`. Every image then maps to one commit with pinned inputs, a push build never picks up a surprise base, and a bad base can be reverted like any commit.
- **The local check keeps nothing between runs.** Each check runs in its own image pinned by digest, with no cache volume and no locally built image, so every machine runs the same tools and there is nothing to clean up. The price is that Nix fetches its inputs on every run, well under a minute. The rules are shell and `yq`, so the repo gains no second scripting language.
- **Secrets are sops files in JSON, encrypted whole.** The check rejects any value in `secrets/` that sops did not encrypt, which rules out sops's partial encryption and its other file formats.
- **The keys are made by `just keys`, not typed by hand.** The owner asked for the key steps to be automated. The script prints no secret, keeps each key in a password manager note of its own, and records a key's public half only after the owner copies the note back and it matches. The price: it runs only on the Mac, because it hands the keys over through the Mac clipboard, and changing one secret later is still done by hand.
- **Drift is reported, never auto-removed,** and "anything the repo doesn't know about" is read as the classes listed under Drift report in the plan: software, units, settings. App data is state, covered by snapshots and backup. NixOS would make undeclared apps vanish; `TODO.md` says report. For Flatpaks, `uninstallUnmanaged = true` is the one-line change if the owner prefers convergence.
- **No automatic rollback on failed boot.** greenboot reboots the machine by itself and has open reliability bugs. Recovery is the GRUB menu, then `/usr/libexec/os/rollback`.
- **A rollback asks which system should start, and always sets a hold** (2026-12-28). `bootc rollback` only swaps the two installed systems, so called blindly it can choose the broken one, and without a hold the next update would bring the broken one back. The price: updates stay off until `release`, and the report says so for as long as they are.
- **What the host report calls a failure** (2026-12-28). A failure is something wrong, or a fact that could not be read. A new kind of SELinux denial, waiting firmware, a hold and an update that is ready are notices: they are shown and raise no alarm. The time limits are in `rootfs/usr/libexec/os/health`.
- **Snapshots are readable by root only** (2026-12-28), so bringing something back goes through `sudo`. Any program the owner runs could otherwise read what the owner has deleted.
- **Rollback never swaps the home directory.** State restore is a selective copy out of a read-only snapshot, with the live copy moved aside first, so documents and recent work cannot be discarded.
- **What the owner tries out stays** (2026-12-28). `just home-try` applies a checkout, and the hourly unit leaves it alone until a system with another environment starts. It would otherwise undo every try within the hour.
- **The default browser is declared where a choice in GNOME Settings still wins** (2026-12-28): in `~/.local/share/applications/mimeapps.list`, which comes after the file that Settings writes.
- **The wallpaper is a file in the repo** (2026-12-28), because Fedora 45's picture of the same name is a newer one. Its licence, CC BY-SA 3.0, allows that.
- **Defaults where hands-off and rollback depth trade:** Flatpaks auto-update unpinned, so going back to an old app version is best effort (Flathub prunes old builds); snapshots hourly, kept 24 hourly, 7 daily, 4 weekly; restic keeps 7 daily, 4 weekly, 12 monthly; two OS deployments locally plus one pinned known-good.

## Accepted limits

- **Cost.** About 9 to 13 working days to build, roughly 3 of them the owner's own hands on the laptop. Upkeep is an estimate, not a measurement: 1 to 3 hours a month for red CI runs, plus two release bumps a year. A host change takes a CI run (20 to 35 minutes) and a reboot.
- **The gate is not the hardware.** CI catches build, boot, SELinux and activation failures. It does not catch desktop-session bugs. For those the gain is a five-minute rollback, not prevention.
- **The GitHub account and the signing key become as powerful as root on the laptop.**
- The Fedora base is trusted over TLS only; upstream does not sign it.
- A public image that keeps Fedora branding is outside the letter of Fedora's Remix guidance. The README says it is a personal build, not provided by Fedora.
- "Only installs images it can verify" holds for this repo's registry namespace. The catch-all registry scope stays open because Podman and toolbox need it, so a hand-typed `bootc switch` to another registry would work. It shows up as drift.
- The policy must match by repository so that `stable` can move, which also lets an older image signed by this repo be replayed.
- The policy refuses every local image source as well: `podman save`, `podman load` and installing an image straight from local storage fail on the laptop. Pulling, running, building and pushing containers work as usual.
- The pipeline's VM is not the published image byte for byte, and it boots without Secure Boot. It boots a copy that differs by one file, an open policy, because the VM tool installs from local storage; and the VM tool cannot use Fedora's Secure Boot keys. The image's own policy is tested separately on every run. Secure Boot is on in the installer's rehearsal, which installs the published image, and is checked again on the device.
- "No SELinux denial" means none beyond what Fedora's own base causes by itself. On every boot Fedora's `tuned` runs `bootc`, whose probe for the right to set an unknown label is refused and logged; and in the pipeline's VM Fedora's bootloader updater reads a file that only `bootc install` leaves behind, from a domain Fedora ships as permissive. `rootfs/usr/share/os/known-denials` sets aside exactly those records, for the laptop's own report and for `tests/vm.sh`, which fails on any other. Nothing in the image is changed or relaxed for this: SELinux stays enforcing and the refused probe stays refused. Decided by the session that first ran the pipeline, 2026-12-26, and accepted by the owner at the Phase 3 go/no-go on 2026-12-28.
- A day's update can arrive a day late. The pipeline runs one build at a time with one waiting, and a push that arrives while the daily run is waiting takes its place, so that day's Fedora base and nixpkgs come with the next daily run. The ten-day age test still catches updates that stop arriving.
- The installer is Fedora's own, and it accepts any image until the kickstart has given it the image's policy and key. The proof that it has is the rehearsal, which sees both fixtures refused, and only an installer whose rehearsal passed reaches the stick.
- Each rehearsed installer differs from the one on the stick by one boot option, the serial console the rehearsal types through. The one that installs over Wi-Fi also starts its kickstart with a script of the rehearsal's own, `tests/access-point.sh`, which sets up the simulated network. The rest of the kickstart and every signed boot file are the same.
- Fedora's text installer has no Wi-Fi screen, so the kickstart joins Wi-Fi itself, before the installer reads the disk commands. It joins only a network that takes one password or none. The password is typed at the laptop, kept in memory and never saved, so the first start asks for the Wi-Fi again. The rehearsal joins a simulated radio; the laptop's own card and the owner's router are proven only on the laptop.
- A connection that drops while the image is being fetched ends the install with the disk already erased. The install is then started again from the stick.
- The install writes to every NVMe disk in the machine and to nothing else. A first install has no earlier deployment to go back to.
- The installer turns the laptop off when the install is done, so that the stick is never pulled out of a running installer. This is the one place where anything from this repo powers the machine down, and it happens only at the end of an install the owner started. The installed system still never restarts itself.
- `just stick` takes only the installer of the newest rehearsal, and only if it passed within the last week. The image changes daily, so an older installer was never tried with the image it would install; a rebuild therefore starts with a new rehearsal, about 20 minutes.
- The scripts for health, holds, rollback and restore are tried against stand-ins, and the real tools on a simulated host and in the two VMs. The two VMs of the pipeline do not run the rollback script. It went through a real restart under enforcing SELinux once, by hand, in a VM on the Mac (2026-12-28). With a signed image, and after a pick in the boot menu, it is first seen in Phase 6, on the laptop.
- Until two systems with Phase 4 are installed, a rollback can only reach one that ignores holds. The rollback then prints the commands that stop that system's updates. If the first image with Phase 4 does not start at all, the older system has no such script: pick it in the boot menu, then run `sudo systemctl disable --now os-update.timer` and `sudo bootc rollback`, and once the cause is fixed `sudo systemctl enable --now os-update.timer`.
- `/etc/fstab` and `/etc/crypttab` always differ from the image, because the installer writes them. The drift report names every mount that the installer does not make, but not a changed option of one that it does, nor a line added to `crypttab`.
- The pipeline's VM has no subvolume for home, so its snapshot test runs on a btrfs filesystem mounted there for the test. The installer's rehearsal has the laptop's own layout.
- A power cut while an update is being applied at shutdown leaves the old system running and no trace. The report then sees only that the system stays old.
- snapper never deletes a snapshot to make room, and a snapshot keeps the space of what the owner deletes. The report warns when the disk is 90% full.
- Anything that updates itself inside the home directory (a vendor installer, DAW extensions) sits outside every generation. It is covered by snapshots and not pinned, and the drift report does not list it yet. VS Code's extensions are of this kind.
- Every run of the pipeline fetches herdr, SWS and ReaPack from their makers' sites, as the image's build does with Claude Desktop. While one of them is away no update arrives, and the issue says so. `HOLD` does not help. If one stays away, it leaves `home/` until it is back.
- Going back to one of the first user environments, which have neither the secrets nor the lists that the drift report reads, makes the report name two failures until the hold ends.
- Google Drive is the only backup destination (risks under Backup in the plan). Firmware and the bootloader have no rollback.
- **Exit.** If a go/no-go fails: reinstall Workstation and run `fedora-init`, about a day. Its fresh-install path on today's Fedora is itself unproven.
