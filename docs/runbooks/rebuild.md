# Rebuilding the laptop from nothing

**First draft, written 2026-12-28.** Steps 1 to 3 can be done today. Step 4 describes what Phase 7 of [the plan](../plan.md) will build, and Phase 8 proves the whole page by wiping the laptop and following it.

## What you need

- A Mac with this repo, Docker Desktop and the GitHub CLI signed in, and a USB stick.
- Your password manager. The note `os secrets key` is the one thing that cannot be made again.
- The Google account whose Drive holds the backup.

If GitHub or this repo is gone as well, the laptop cannot be rebuilt from this page: the image is there.

## 1. Install the laptop

Follow [install.md](install.md) from its start to its end. The newest installer is probably more than a week old, so begin with its section "Getting a new installer", about 20 minutes. This erases the laptop's disk.

## 2. Let the apps and settings arrive

Nothing to do but wait. Soon after you sign in, the laptop applies the tools and settings that the repo declares, which takes about ten minutes the first time. The apps come after that, over the network. Then sign out and in again, so that every setting is in use.

## 3. Put the secrets key on the laptop

In a terminal, after you signed in again:

```sh
/usr/libexec/os/place-keys
```

It asks for the text of the note `os secrets key`. When it then offers to make new files for git, press Enter: yours come back with the backup, in the next step. [keys.md](keys.md), "On the laptop", says more.

## 4. Bring your files back (from Phase 7)

Restore the backup from Google Drive. [The plan](../plan.md) covers what it holds, and `restore.md` will have the steps. Do this before you start using the apps, so that their restored settings are not mixed with new ones.

## 5. Set up again by hand

None of these is in the repo or in the backup:

- Wi-Fi networks and their passwords
- Fingerprints
- Bluetooth pairings
- The Tailscale sign-in: `sudo tailscale up`
- Secure Boot in the firmware, which must be on

## 6. Check it

Run the check in [hardware.md](../hardware.md), "After the install".
