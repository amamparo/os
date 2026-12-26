# Hardware: device trial and known symptoms

Machine: ThinkPad T14 (Intel). This file holds what only the real device can answer. The checklist is run twice: on stock Fedora Silverblue 45 before anything is built (Phase 1 in [plan.md](plan.md)), and again on the finished image (Phase 5). Results go in the tables here.

The repo is public: paste no serial numbers, MAC addresses or account names.

## Phase 1 trial on stock Silverblue

The owner types these on the laptop. Nothing from this repo is installed yet. The commands below were written from documentation on 2026-12-26 and have not been run on this device: correct them here when one is wrong.

1. **Install** Fedora Silverblue 45 from the ISO: automatic btrfs layout, encryption on, hostname `thinkpad`, user `aaron`. This wipes the disk.

2. **Record the facts.** Read-only; nothing is flashed or changed.

   ```sh
   findmnt /var/home
   sudo btrfs subvolume list /
   lsblk -f
   cat /proc/cmdline
   getenforce
   mokutil --sb-state
   mokutil --db --short
   sudo bootc status
   systemctl is-enabled bootc-fetch-apply-updates.timer
   ls -ld /opt /usr/local
   rpm -q bootc systemd flatpak
   sudo ausearch -m AVC,USER_AVC,SELINUX_ERR -ts boot
   ls -Z /sysroot/.bootc-aleph.json
   systemctl status mcelog --no-pager
   ```

   `systemctl is-enabled`, `ls -ld` and `rpm -q` settle points the research could only read from a neighbouring image (see "Open questions" in [research-2026-12.md](research-2026-12.md)). The last three show what stock Fedora is denied by SELinux, and what fails, on this device before anything from this repo is installed. Expected: a few denials for `chcon` from `tuned_t`, "No such file or directory", and mcelog running.

3. **Install the trial apps** in user scope. They are throwaways, removed again in Phase 3.

   ```sh
   flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
   flatpak install --user flathub \
     fm.reaper.Reaper com.valvesoftware.Steam com.brave.Browser \
     com.visualstudio.code com.jetbrains.IntelliJ-IDEA-Ultimate
   ```

   All five IDs existed on Flathub on 2026-12-26. Use the IntelliJ edition you normally run.

4. **Work through the checklist** and fill in the "Stock" column.

5. **Decide the failures.** Every item that fails gets a home chosen by the owner: a package in the image, a vendor build in the home directory, or dropped. Ghostty's home is decided here too: it is on neither Flathub nor Fedora 45, so the choice is a third-party (COPR) repository in the image build or the stock terminal.

Stop if a must-have has no acceptable home. Otherwise the laptop stays on stock Silverblue until Phase 3.

## Checklist

| # | Item | How to check | Stock (Phase 1) | Finished image (Phase 5) |
|---|---|---|---|---|
| 1 | REAPER on the audio interface at 128 frames, 48 kHz, 30 minutes, no xruns | Play a real project; watch the `ERR` column of `pw-top` | | |
| 2 | The plugins and extensions the owner needs load in REAPER | Open a project that uses them | | |
| 3 | The audio interface shows the expected inputs and outputs | `wpctl status` | | |
| 4 | One Steam game runs on the GPU | Launch it; check the frame rate overlay | | |
| 5 | Game controller, if used | Steam controller settings | | |
| 6 | IntelliJ builds a real project and reaches the host shell and Podman | Build, then `podman ps` from its terminal | | |
| 7 | VS Code does the same | As above | | |
| 8 | Hardware video decode in Brave | `brave://gpu`, "Video Decode" line, while a video plays | | |
| 9 | Webcam | A video call test page | | |
| 10 | Fingerprint enrol and unlock | Settings, Users | | |
| 11 | Fingerprint still works after suspend and resume | Suspend, wake, unlock with a finger | | |
| 12 | Suspend and resume, lid closed and open | Close the lid for a minute | | |
| 13 | Battery drain over an idle hour | `upower -i "$(upower -e \| grep -m1 BAT)"` before and after | | |
| 14 | Power profiles and charge limit | Settings, Power | | |
| 15 | Built-in panel at 1680x1050, variable refresh, 100% scale | Settings, Displays | | |
| 16 | External display, if used | Plug it in | | |

## Known symptoms

Seen on this machine under the owner's previous setup, recorded on 2026-12-26. They are test items: a fix is written from scratch, and only if the symptom reproduces on the new base. No code or config is carried over.

| Symptom | What fixed it before | Here |
|---|---|---|
| Fingerprint reader dead after resume | Stopping the fingerprint service before sleep | Checklist item 11. If it reproduces, a small unit in the image |
| Audio interface (Quad Cortex) shows up as 7.1 surround | Pinning its Pro Audio profile | Checklist item 3. If it reproduces, a WirePlumber rule in Home Manager |
| Low-latency audio | 128 frames at 48 kHz with a locked quantum ran without xruns | Checklist item 1. PipeWire settings in Home Manager, re-verified from the Flatpak DAW |
| Blur my Shell below v75 stalls login on GNOME 51 | A version floor | Held back: Fedora 45 packaged v73 on 2026-12-26. Added when Fedora ships v75 or later, with an image assertion on the version |
| Hardware video decode on this Intel generation | The RPM Fusion Intel driver and full ffmpeg | Checklist item 8, in the Brave Flatpak first. The driver goes in the image only if decode fails |
| Battery life | TLP in place of the stock power daemon | Checklist item 13 on stock first. Added only if clearly worse |
| Built-in panel mode | Set per session | Checklist item 15. A declared monitor configuration in Home Manager |
| Fingerprint unlocking the login keyring | Tried and retired on GNOME 51 | Not attempted: password at login, fingerprint for the lock screen and sudo |

## Recorded facts

Filled in from step 2 of the trial.

| Fact | Value |
|---|---|
| Home is its own btrfs subvolume, mounted at `/var/home` | |
| Root is LUKS-encrypted (`rd.luks.*` on the kernel command line) | |
| SELinux mode | |
| Secure Boot state | |
| Stock `bootc-fetch-apply-updates.timer` state | |
| `/opt` and `/usr/local` are links into `/var` | |
| Versions of bootc, systemd, flatpak | |

## Decisions from the trial

Filled in from step 5: one line per failed item, with the home the owner chose.
