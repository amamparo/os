# Keys

One command, `just keys`, makes the two keys this repo needs and locks the backup settings into it. This page says what that command does, what you will see, and what to do when it stops. Rotation is added in Phase 3 of [the plan](../plan.md).

## What the keys are for

- **The secrets key** opens `secrets/`. The repo is public, so the few passwords the laptop needs are stored in it locked. This key unlocks them. Rebuilding the laptop needs it, and your password manager holds the only copy.
- **The image signing key** is how the laptop knows an OS image is yours. GitHub signs each image it builds with this key, and the laptop refuses an image without that signature. GitHub holds the working copy; your password manager holds a spare.

| Thing | The private part lives in | The public part lives in |
|---|---|---|
| Secrets key (an age key) | The password manager, in the note `os secrets key`. From Phase 5 also `~/.config/sops/age/keys.txt` on the laptop | `.sops.yaml` |
| Image signing key and its passphrase | The password manager, in the note `os image signing key`, and the GitHub Environment `signing` | `rootfs/usr/share/pki/containers/os.pub` |
| Backup settings: restic password, Google client and token, alert URL | `secrets/thinkpad.json`, locked to the secrets key | |

## Rules

- You run `just keys` yourself, in the Terminal app. An agent never runs it. Do not run it through Claude Code's `!` prefix either: it needs a real terminal to ask you its questions.
- No key, passphrase, token or URL goes into a chat, an issue or a commit message. The command never prints one, so there is nothing on screen to copy by mistake.

## Before you start

- You are on the Mac, with Docker Desktop running and your password manager open.
- Part 2 needs three things from the Phase 0 accounts: the Google client ID and client secret (Google Cloud console, your Desktop client) and the ping URL of your Healthchecks check. Without them, do part 1 now and part 2 another day.

## Run it

Open the Terminal app and type:

```sh
cd ~/git/os
just keys
```

It tells you what it is about to do and asks whether you have the three things for part 2. Answer `n` if you do not: it then does part 1 alone.

**Part 1, the keys, about 3 minutes.** For each of the two keys, the same thing happens:

1. The key is put on your clipboard. Nothing secret appears on screen.
2. You make a secure note in the password manager with the name the command gives, paste, and save. Press Enter.
3. You copy the note's text back out of the password manager and press Enter. The command compares it with the key. This is the proof that the password manager really holds it, and until it passes nothing is written anywhere.
4. The command empties the clipboard and records the public half of the key in the repo. For the signing key it also gives GitHub its copy.

If step 3 fails, you copied something else or the note lost part of the key. The command starts that key again from step 1.

**Part 2, the backup settings, about 3 minutes.**

1. Paste the three things, one at a time. Nothing shows as you paste; the command answers with how many characters it got.
2. Your browser opens on a Google sign-in page. Sign in and approve. Google may first warn that it has not verified the app: the app is your own, so choose Continue. The page then says the sign-in succeeded and you can close it.
3. The command checks the sign-in works, makes a password for the backups, and locks all of it into `secrets/thinkpad.json`. That backup password exists nowhere else: the secrets key is what recovers it.

When it ends it lists the files it made. They hold only public or locked values and need committing: `.sops.yaml`, `rootfs/usr/share/pki/containers/os.pub`, `secrets/thinkpad.json`.

## When it stops

Run `just keys` again. It skips whatever is finished and redoes whatever is not. A key that was made but never confirmed is thrown away and made afresh, which is why the command says to replace a note left by an earlier try.

It refuses to make a new secrets key while `secrets/thinkpad.json` exists and `.sops.yaml` does not, because that file could then never be opened. `git checkout .sops.yaml` brings the record back.

If your clipboard is kept by a history tool, delete the two entries from its history afterwards.

## Changing one secret later

This is by hand, since `just keys` only makes what is missing. `just keys-shell` opens a temporary shell that has the tools; its `/keys` folder is held in memory and is gone when you type `exit`. In that shell, paste the secrets key into memory, then set the value:

```sh
cat > /keys/age.txt
read -rsp 'New value: ' value; echo
printf '%s' "$value" | jq -Rs . | sops set --value-stdin secrets/thinkpad.json '["alert_url"]'
```

After the first command, paste the line from the `os secrets key` note that starts `AGE-SECRET-KEY`, press Enter, then Ctrl-D. The name in the last command is the secret to change.

## For whoever changes `keys.sh`

`just keys-rehearsal` runs `keys.sh` on a scratch copy of the repo with throwaway keys and stand-ins for GitHub, the clipboard, the browser and Google. It takes a few minutes and an agent may run it. It cannot try the real Google approval: the first real run of part 2 is the proof of that step, so correct this page if it turns out different.

## GitHub settings

Already done on 2026-12-26; nothing here is a step. These settings live outside the repo, so nothing reports it when they change. Read them back with:

```sh
gh api repos/amamparo/os --jq .security_and_analysis
gh api repos/amamparo/os/rulesets
gh api repos/amamparo/os/environments/signing/deployment-branch-policies
```

Secret scanning and push protection were already enabled on 2026-12-26: GitHub turns them on for a public repository.

`main` refuses force pushes and deletion, for the owner too. Created with:

```sh
gh api --method POST repos/amamparo/os/rulesets --input - <<'EOF'
{
  "name": "main",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [],
  "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
  "rules": [{"type": "deletion"}, {"type": "non_fast_forward"}]
}
EOF
```

The `signing` environment hands its secrets only to workflow runs on `main`. Created with:

```sh
gh api --method PUT repos/amamparo/os/environments/signing --input - <<'EOF'
{"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
EOF
gh api --method POST repos/amamparo/os/environments/signing/deployment-branch-policies \
  -f name=main -f type=branch
```
