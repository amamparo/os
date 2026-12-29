# Hardware: checklist and known symptoms

Machine: ThinkPad T14 (Intel). This file holds what only the real device can answer. The checklist was to run twice, first on stock Fedora Silverblue 45 before anything was built. The owner skipped that trial ([decisions.md](decisions.md)), so it runs once, on the finished image (Phase 5 in [plan.md](plan.md)). Results go in the tables here.

The repo is public: paste no serial numbers, MAC addresses or account names.

## After the install (Phase 3)

The owner restarts the laptop once after the first start, and then types this in a terminal, from their own account:

```sh
curl -fsSL https://raw.githubusercontent.com/amamparo/os/main/tests/vm.sh | sudo sh -s laptop
```

That is [tests/vm.sh](../tests/vm.sh), the test the installer's rehearsal puts its VM through, in its mode for the laptop. It runs the same checks, as the owner's own account, and it adds, stops and installs nothing. It runs as root what `main` holds, which is what the laptop already trusts for its image.

It names each check as it ends, and finishes with `ok   laptop: all ... checks passed` or with `FAIL laptop`. After a check that failed it shows what it found. If no last line starts with one of those, the check did not run or did not finish: a mistyped address ends with an error from `curl` and nothing else. Near the end the screen can stand still for a minute or two.

`/run/os-laptop-check.txt` keeps the whole report until the laptop is next turned off. It names the account and the saved Wi-Fi networks, so it is not for the repo or for anywhere public.

The restart matters. The check reads what SELinux denied since the laptop last started, and GNOME's first-boot setup makes the account with `useradd` in a domain that Fedora's policy lets write to systemd's `io.systemd.NamespaceResource` socket and not read it. That leaves five denials, all from Fedora's own base, in the start that made the account and in no later one. The rehearsal never shows them, because its test account is made by root directly.

This is the device half of Phase 3's go or no-go: Nix builds in its sandbox for a user under enforcing SELinux, with no denial beyond the ones Fedora's base causes by itself ([decisions.md](decisions.md), Accepted limits). It also shows what fails on this device and in no VM. What is the same on every machine that runs the image, such as where `/opt` and `/usr/local` point and the versions of bootc, systemd and flatpak, is in the rehearsal's log.

## The host report (Phase 4)

The same command is the device half of Phase 4. Run it only after the laptop has restarted into an image that has `/usr/libexec/os/health`: on an older one the new checks fail because there is nothing to check. If the first such image does not start, [decisions.md](decisions.md), "Accepted limits", has the commands for the older system.

It asks for a report with nothing wrong and nothing unknown to the repo. The first run, on 2026-12-28, passed 31 of 32 parts. The last one named the two copies of Fedora's firewall zone that this laptop's installer had left in `/etc/firewalld/zones` before the kickstart was told not to, and the file in which `fedora-third-party` keeps a refusal. The copies hid later changes to Fedora's own zone, and the owner deleted both that day. The file is in `known-drift` since, and after a restart into that image the check passed as a whole. Anything that shows up later needs its cause found first. If the cause is Fedora's own service or the owner's normal use, it becomes a line in `rootfs/usr/share/os/known-drift`.

## The workload (Phase 5)

1. **Close REAPER and run the command of Phase 3 again.** It now also checks the user environment, herdr, Claude Desktop, VS Code, REAPER, Neovim and the default browser.
2. **Work through the checklist** below and fill in the result column.
3. **Decide the failures.** Every item that fails gets a home chosen by the owner: a package in the image, a vendor build in the home directory, or dropped.

The five Flatpak IDs the workload needs existed on Flathub on 2026-12-26: `fm.reaper.Reaper`, `com.valvesoftware.Steam`, `com.brave.Browser`, `com.visualstudio.code`, `com.jetbrains.IntelliJ-IDEA-Ultimate`.

## Checklist

| # | Item | How to check | Finished image (Phase 5) |
|---|---|---|---|
| 1 | REAPER on the audio interface at 128 frames, 48 kHz, 30 minutes, no xruns | Play a real project; watch the `ERR` column of `pw-top` | |
| 2 | The plugins and extensions the owner needs load in REAPER | Open a project that uses them | |
| 3 | The audio interface shows the expected inputs and outputs | `wpctl status` | |
| 4 | One Steam game runs on the GPU | Launch it; check the frame rate overlay | |
| 5 | Game controller, if used | Steam controller settings | |
| 6 | IntelliJ builds a real project and reaches the host shell and Podman | Build, then `podman ps` from its terminal | |
| 7 | VS Code does the same | As above | |
| 8 | Hardware video decode in Brave | `brave://gpu`, "Video Decode" line, while a video plays | |
| 9 | Webcam | A video call test page | |
| 10 | Fingerprint enrol and unlock | Settings, Users | |
| 11 | Fingerprint still works after suspend and resume | Suspend, wake, unlock with a finger | |
| 12 | Suspend and resume, lid closed and open | Close the lid for a minute | |
| 13 | Battery drain over an idle hour | `upower -i "$(upower -e \| grep -m1 BAT)"` before and after | |
| 14 | Power profiles and charge limit | Settings, Power | |
| 15 | Built-in panel at 1680x1050, variable refresh, 100% scale | Settings, Displays | |
| 16 | External display, if used | Plug it in | |
| 17 | The five GNOME extensions run | `gnome-extensions list --enabled --details` shows each as active; Super+Alt+arrows snap a window | |

## Known symptoms

Seen on this machine under the owner's previous setup, recorded on 2026-12-26. They are test items: a fix is written from scratch, and only if the symptom reproduces on the new base. No code or config is carried over.

| Symptom | What fixed it before | Here |
|---|---|---|
| Fingerprint reader dead after resume | Stopping the fingerprint service before sleep | Checklist item 11. If it reproduces, a small unit in the image |
| Audio interface (Quad Cortex) shows up as 7.1 surround | Pinning its Pro Audio profile | Checklist item 3. If it reproduces, a WirePlumber rule in Home Manager |
| Low-latency audio | 128 frames at 48 kHz with a locked quantum ran without xruns | Checklist item 1. PipeWire settings in Home Manager, re-verified from the Flatpak DAW |
| Blur my Shell below v75 stalls login on GNOME 51 | A version floor | In the image since Fedora 45 packaged v78. The build fails on one below v75 |
| Hardware video decode on this Intel generation | The RPM Fusion Intel driver and full ffmpeg | Checklist item 8, in the Brave Flatpak first. The driver goes in the image only if decode fails |
| Battery life | TLP in place of the stock power daemon | Checklist item 13. Added only if clearly worse than the owner's old setup |
| Built-in panel mode | Set per session | Checklist item 15. A declared monitor configuration in Home Manager |
| Fingerprint unlocking the login keyring | Tried and retired on GNOME 51 | Not attempted: password at login, fingerprint for the lock screen and sudo |

## Recorded facts

From the check under "After the install", run on 2026-12-28. It passed after a restart; the run before it failed only on the `useradd` denials described there.

| Fact | Value |
|---|---|
| Home is its own btrfs subvolume, mounted at `/var/home` | Yes |
| Root is LUKS-encrypted (`rd.luks.*` on the kernel command line) | Yes, LUKS2 |
| SELinux mode | Enforcing, with no denial beyond Fedora's own |
| Secure Boot state | On (it was off in the firmware before the install) |
| Stock `bootc-fetch-apply-updates.timer` state | Disabled |
| `/opt` and `/usr/local` are links into `/var` | Yes, read in the rehearsal's VM |
| Versions of bootc, systemd, flatpak | 1.17.1, 262.2, 1.18.6, read in the rehearsal's VM on 2026-12-27 |

## Decisions from the checklist

One line per failed item, with the home the owner chose.
