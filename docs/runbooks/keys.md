# Keys

How the two keys and the secrets file are created, and the GitHub settings that guard them. Rotation is added in Phase 3 of [the plan](../plan.md).

| Thing | The private part lives in | The public part lives in |
|---|---|---|
| age key, which decrypts `secrets/` | The owner's password manager. From Phase 5 also `~/.config/sops/age/keys.txt` on the laptop | `.sops.yaml` |
| Image signing key and its passphrase | The password manager and the GitHub Environment `signing` | `rootfs/usr/share/pki/containers/os.pub` |
| Mechanism secrets: restic password, Google client and token, alert URL | `secrets/thinkpad.json`, encrypted to the age key | |

## Rules

- The owner types these commands in their own terminal. An agent never runs them. Do not run them through Claude Code's `!` prefix either: it copies the output into the session transcript.
- No key, passphrase, token or URL from this page goes into a chat, an issue or a commit message.
- Private files are written only to `/keys` inside the shell that `just keys-shell` opens. `/keys` is held in memory and is gone when that shell exits, so there is no local copy to delete afterwards.

The commands below were run on 2026-12-26 with throwaway keys and dummy values. The Google approval in step 3 could not be tried without the real client: correct this page if a step turns out wrong.

## Before you start

- Steps 1 and 2 need nothing but the password manager.
- Step 2 needs the `signing` environment to exist: see "GitHub settings" at the end.
- Steps 3 and 4 need the Google Desktop client and the Healthchecks ping URL from Phase 0. They need no private key, so they can be done in a later shell. Do 3 and 4 in one sitting: step 4 uses the values step 3 leaves in the shell.

Open the shell from the repo. The first start downloads about 85 MB.

```sh
just keys-shell
```

The repo is the working directory inside it.

## 1. The age key

```sh
age-keygen -o /keys/age.txt
cat /keys/age.txt
```

Copy all three lines into the password manager. Then record the public half:

```sh
printf 'creation_rules:\n  - path_regex: ^secrets/\n    age: %s\n' "$(age-keygen -y /keys/age.txt)" > .sops.yaml
```

The recipient starts with `age1pq1` and is about 2,000 characters long. That is the post-quantum format, not a mistake.

## 2. The image signing key

Generate a passphrase in the password manager first. skopeo asks for it.

```sh
skopeo generate-sigstore-key --output-prefix /keys/os
cat /keys/os.private
mkdir -p rootfs/usr/share/pki/containers
cp /keys/os.pub rootfs/usr/share/pki/containers/os.pub
```

Copy the whole of `os.private` into the password manager, next to the passphrase. Leave it on the clipboard, then in a second terminal on the host, in the repo:

```sh
pbpaste | gh secret set SIGNING_KEY --env signing
gh secret set SIGNING_PASSPHRASE --env signing
gh secret list --env signing
```

The second command asks for the passphrase. The third shows names and dates only. On Linux, `wl-paste` takes the place of `pbpaste`.

## 3. Authorize Google Drive

```sh
read -rsp 'Google client ID: ' client_id; echo
read -rsp 'Google client secret: ' client_secret; echo
socat TCP-LISTEN:53683,fork,reuseaddr TCP:127.0.0.1:53682 &
rclone config create gdrive drive scope=drive.file \
  client_id="$client_id" client_secret="$client_secret" \
  --config /keys/rclone.conf > /dev/null
```

rclone complains that it cannot open a browser and prints a link starting with `http://127.0.0.1:53682/auth`. Open it in the browser on this machine, sign in and approve. rclone listens only inside the container, which is why `socat` relays the browser's answer to it.

Then check the token and keep all of it:

```sh
rclone lsd gdrive: --config /keys/rclone.conf
google_token=$(rclone config dump --config /keys/rclone.conf | jq -r .gdrive.token)
```

No output and no error from `rclone lsd` means the token works: under the `drive.file` scope rclone sees only what it created, which is nothing yet.

## 4. Encrypt the secrets

```sh
read -rsp 'Healthchecks ping URL: ' alert_url; echo
restic_password=$(head -c 32 /dev/urandom | base64 -w0)
mkdir -p secrets
jq -n --arg restic_password "$restic_password" --arg google_client_id "$client_id" \
  --arg google_client_secret "$client_secret" --arg google_token "$google_token" \
  --arg alert_url "$alert_url" '$ARGS.named' |
  sops encrypt --filename-override secrets/thinkpad.json /dev/stdin > secrets/thinkpad.json
```

If `/keys/age.txt` is still there from step 1, confirm what went in. This prints the length of each value, not the value:

```sh
sops decrypt secrets/thinkpad.json | jq 'map_values(length)'
```

Every length is above zero and `google_token` is in the hundreds. The restic password exists nowhere else: the age key is what recovers it.

## 5. Leave and check

```sh
exit
just check
git status --short
```

`just check` is green, and the new files are `.sops.yaml`, `rootfs/usr/share/pki/containers/os.pub` and `secrets/thinkpad.json`. Nothing else is new.

Then close the terminal window that showed the keys, and copy something harmless: the private keys are still in its scrollback and on the clipboard.

## Changing one secret later

Open `just keys-shell`, paste the age key back into memory, and set the value:

```sh
cat > /keys/age.txt
read -rsp 'New value: ' value; echo
printf '%s' "$value" | jq -Rs . | sops set --value-stdin secrets/thinkpad.json '["alert_url"]'
```

End the paste for `cat` with Ctrl-D on a line of its own.

## GitHub settings

These live outside the repo, so nothing reports it when they change. Read them back with:

```sh
gh api repos/amamparo/os --jq .security_and_analysis
gh api repos/amamparo/os/rulesets
gh api repos/amamparo/os/environments/signing/deployment-branch-policies
```

Secret scanning and push protection were already enabled on 2026-12-26: GitHub turns them on for a public repository.

`main` refuses force pushes and deletion, for the owner too. Created on 2026-12-26 with:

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

The `signing` environment hands its secrets only to workflow runs on `main`. Created on 2026-12-26 with:

```sh
gh api --method PUT repos/amamparo/os/environments/signing --input - <<'EOF'
{"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
EOF
gh api --method POST repos/amamparo/os/environments/signing/deployment-branch-policies \
  -f name=main -f type=branch
```
