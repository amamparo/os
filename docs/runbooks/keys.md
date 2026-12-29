# Keys

One command, `just keys`, makes the two keys this repo needs and locks the backup settings into it. This page says what that command does, what you will see, and what to do when it stops. "On the laptop" puts the secrets key where the laptop needs it. "Replacing a key" says what to do when one is lost or has leaked.

## What the keys are for

- **The secrets key** opens `secrets/`. The repo is public, so the few passwords the laptop needs are stored in it locked. This key unlocks them. Rebuilding the laptop needs it, and your password manager holds the only copy.
- **The image signing key** is how the laptop knows an OS image is yours. GitHub signs each image it builds with this key, and the laptop refuses an image without that signature. GitHub holds the working copy; your password manager holds a spare.

| Thing | The private part lives in | The public part lives in |
|---|---|---|
| Secrets key (an age key) | The password manager, in the note `os secrets key`, and `~/.config/sops/age/keys.txt` on the laptop | `.sops.yaml` |
| Image signing key and its passphrase | The password manager, in the note `os image signing key`, and the GitHub Environment `signing` | `rootfs/usr/share/pki/containers/os.pub` |
| Backup settings: restic password, Google client and token, alert URL | `secrets/thinkpad.json`, locked to the secrets key | |

## Rules

- You run `just keys` yourself, in the Terminal app. An agent never runs it. Do not run it through Claude Code's `!` prefix either: it needs a real terminal to ask you its questions.
- No key, passphrase, token or URL goes into a chat, an issue or a commit message. The command never prints one, so there is nothing on screen to copy by mistake.

## Before you start

- You are on the Mac, with Docker Desktop running and your password manager open.
- Part 2 needs three things that you get from two websites. "Getting the three things" below has the steps, about 20 minutes. Without them, do part 1 now and part 2 another day.

## Getting the three things

Each one goes into your password manager as you get it, and none of them goes into a chat.

### The Google client ID and client secret

Your backups go to your Google Drive. Google lets a program into a Drive only when the program identifies itself as a registered app, so you register one of your own. The client ID is the app's public name, a long string ending in `.apps.googleusercontent.com`. The client secret is its password.

1. In your browser, sign in to the Google account whose Drive should hold the backups, then open <https://console.cloud.google.com/auth/overview/personal>. Only the account that creates the app can ever use it, so check the account picture in the top right corner first.
2. Choose the application type "Desktop app", leave "Use this client for an AI-powered agent" unticked, tick the Terms of Service box and click "Continue". Google creates a project called `personal-mode-app`.
3. A box titled "OAuth client created" shows the Client ID and the Client secret. Save both at once, as a login item called `os google drive client`: the Client ID as the username, the Client secret as the password. Google shows the secret only this once.
4. Open <https://console.cloud.google.com/apis/library/drive.googleapis.com>, check that the project named at the top is `personal-mode-app`, and click "Enable". Without this the app cannot talk to Drive at all. If the step is missed, `just keys` stops with a long error that contains a link starting `https://console.developers.google.com/apis/api/drive.googleapis.com`: open that link, click "Enable", wait two minutes and run `just keys` again.

Keep the item after `just keys` has run: it is your only readable copy of the secret.

### The Healthchecks ping URL

Healthchecks.io is a website that expects a regular call from your laptop. It emails you when a call reports a failure, or when the calls stop. The ping URL is the address the laptop calls. Anyone who holds it can fake those calls, so it is kept like a password.

1. Open <https://healthchecks.io/pricing/>, click "Sign Up" under the free "Hobbyist" plan, type your email address and click "Email Me a Link". Click the link in the email it sends. There is no password.
2. The new account already holds one check, "My First Check", and already emails alerts to your address. Click the check. Use "(edit…)" beside its name to call it `os thinkpad`. Use "Change Schedule…" to set Period to 1 day and Grace Time to 1 day: an email after two days of silence.
3. Under "How To Ping", copy the address that starts with `https://hc-ping.com/`. Save it as a secure note called `os healthchecks ping url`. Do not open the address in a browser: that counts as a call, and two days later Healthchecks would email you that the laptop went silent.
4. Click "Integrations" in the top menu, then "Test!" on the email row. A test email should arrive shortly. If none comes, alerts need another route: say so before going on.

These steps were read from Google's help pages, rclone's instructions and Healthchecks' source on 2026-12-26, and the owner used them that day before `just keys` completed. Correct this page where a site's wording differs.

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

## On the laptop

The laptop needs the secrets key once: after the first install, after a rebuild, and after the key was replaced. Until then its report says that the key is missing, and no alert leaves the laptop. In a terminal on the laptop:

```sh
/usr/libexec/os/place-keys
```

1. It asks for the key. Open the note `os secrets key` in the password manager, copy its text, paste it with Ctrl+Shift+V and press Enter. Nothing shows as you paste. The whole note will do: the command takes the line it needs.
2. It checks the key against the public half that locks `secrets/thinkpad.json`. A wrong or shortened key is refused, and nothing changes. The right one is saved so that only your account can read it, and the secrets are unlocked at once.
3. It then offers to make the three files that git needs and that a public repo cannot hold: your name and email address, an SSH key, and the list that says the key is yours. On a rebuild, press Enter instead, bring them back from the backup, and start the command again.
4. If it made an SSH key, it shows the public half and has you give it to GitHub twice, once to sign in with and once to check signatures with.

It is safe to run again: it leaves alone whatever is there, and it shows the SSH key's public half once more, in case you stopped before GitHub had it. If the key on the laptop no longer fits the secrets, it asks for the new one and keeps the old one beside it, as `keys.txt.before-` and the time. Delete that file once the laptop's report is quiet.

If your clipboard is kept by a history tool, delete the key from its history afterwards.

## Changing one secret later

This is by hand, since `just keys` only makes what is missing. `just keys-shell` opens a temporary shell that has the tools; its `/keys` folder is held in memory and is gone when you type `exit`. In that shell, paste the secrets key into memory, then set the value:

```sh
cat > /keys/age.txt
read -rsp 'New value: ' value; echo
printf '%s' "$value" | jq -Rs . | sops set --value-stdin secrets/thinkpad.json '["alert_url"]'
```

After the first command, paste the line from the `os secrets key` note that starts `AGE-SECRET-KEY`, press Enter, then Ctrl-D. The name in the last command is the secret to change.

## Replacing a key

Do not delete a key's file and run `just keys` again to replace a key that is in use. It makes a new key, and the laptop or the backup still depends on the old one. Start a Claude Code session in this repo, say which key and whether it was lost or has leaked, and let it follow the part below. No replacement has been done yet, and no script guides one: the session writes that script, with its rehearsal, before the owner touches a key.

### The image signing key

The laptop accepts only images signed by a key it already holds. The new key therefore reaches the laptop inside an image that the old key signed, and only then does GitHub start signing with it. In the wrong order, the laptop refuses every later image, and the way back is a new install from the stick.

1. **Trust both.** Make the new pair. Its private half goes to the password manager, not yet to GitHub. Commit its public half beside `os.pub`, and in `policy.json` replace `keyPath` with `keyPaths`, listing both files in the one entry. Two separate entries would mean that an image needs both signatures. The installer carries its own copy of the policy and keys, so `installer/os.ks` and the rule that lists its files change in the same commit. GitHub still signs with the old key.
2. **Wait for the laptop.** The owner restarts into that image. `sudo bootc status` must name it as the booted one, and `/usr/share/pki/containers` must hold both keys.
3. **Sign with the new one.** Give GitHub the new key and passphrase as `SIGNING_KEY` and `SIGNING_PASSPHRASE` in the `signing` environment. Run the pipeline. The laptop takes that image, and the owner restarts into it.
4. **Drop the old one.** Commit the policy with the new key alone. From here the laptop refuses every image from before step 3, so going back that far by tag is no longer possible. Run the `installer` workflow once `stable` has moved, because the older installer trusts the old key.

If the key leaked, take the same steps in the same order, without days between them. Whoever holds the key also needs write access to the package on GitHub to reach the laptop, so check that access first.

If only the password manager's copy is lost, GitHub can still sign, and the same steps apply. If GitHub's copy is lost too, restore it from the password manager. If both are gone, the laptop has to be installed again.

`keyPaths` was tried with Fedora 45's skopeo 1.25.1 on 2026-12-28: with both keys listed it accepted `stable` and refused `test-foreign-key`, and with two entries it refused `stable`.

### The secrets key

A new key protects only what is locked from then on. Every older version of `secrets/thinkpad.json` stays public in the git history, and the old key opens it. If the key leaked, each value in the file has to be replaced as well.

**Before the first backup exists (Phase 7)** nothing depends on the old values:

1. In the Google account's list of connected apps, remove the backup app's access. On Healthchecks, make a new check and delete the old one, which gives a new ping URL. If the key leaked, also give the Google client a new secret.
2. Delete `.sops.yaml` and `secrets/thinkpad.json` together, and run `just keys`. It makes a new key and asks for the three things again.
3. Commit both files. Once the laptop has started the image with them, run `/usr/libexec/os/place-keys` on it.

**Once a backup exists,** `just keys` must not make the file afresh: it would invent a new restic password, which does not open the backup.

1. While the laptop still works, it holds the key and the restic password. Add a new password to the backup there (`restic key add`), check that it opens the backup, and only then remove the old one (`restic key remove`).
2. Lock the file to the new key with the new values, and commit it.
3. Put the new key on the laptop with `/usr/libexec/os/place-keys`, once the laptop has the image with the newly locked file, and check that a backup runs.

If the key and the laptop are both gone, the backup cannot be opened by anyone. That is why the password manager's copy matters.

## For whoever changes `keys.sh`

`just keys-rehearsal` runs `keys.sh` on a scratch copy of the repo with throwaway keys and stand-ins for GitHub, the clipboard, the browser and Google. It takes a few minutes and an agent may run it. It cannot try the real Google approval: the owner's run on 2026-12-26 is the proof of that step.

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
