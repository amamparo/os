# Moving to a new Fedora release

Fedora makes a release about twice a year. From Phase 6a of [the plan](../plan.md) a scheduled action does this by itself. Until then, a Claude Code session does it, and this page is for that session. It has not been done yet: correct it from the first real one.

## When

Fedora and nixpkgs move as a pair, so that both carry the same GNOME. Wait until the nixpkgs and Home Manager release that matches the new Fedora exists. The old Fedora release is supported for about a month after the second release that follows it, so there is time. `SUPPORT_END` in the laptop's `/usr/lib/os-release` is the date.

`TODO.md` names the Fedora and GNOME release, and only the owner edits it.

## What changes, in one commit

| File | What |
|---|---|
| `Containerfile` | The number in `ARG BASE` |
| `flake.nix`, `flake.lock` | The nixpkgs and Home Manager branches, then `nix flake update` |
| `installer/build.sh` | The builder image and its digest, the ISO's name, checksum and address, and the `F45` that `ksvalidator` is given |
| `tests/images` | The `flake` image, if the new Fedora ships another version of Nix |

`base.lock` is not edited: the pipeline sees the new number, copies that base and commits the file itself, even while `HOLD` is there.

Check the ISO's checksum against Fedora's signed checksum file.

## What is likely to break

- The image build stops if Fedora's own `policy.json` gained a rule that ours lacks. Copy the rule into ours.
- `tests/vm.sh` sets aside exact SELinux records from Fedora's base. A new release can word them differently or add others. A new one needs its cause found before it is set aside.
- The installer's dialogue, which `tests/install.sh` types answers to, and what the installer leaves behind, which `installer/os.ks` cleans up.
- GNOME extensions that do not support the new GNOME yet.

## Steps

1. Run `just build` and `just check` with the change.
2. On the laptop, pin the running system, so that it stays in the boot menu however many images follow: `sudo ostree admin pin booted`. `ostree admin status` then shows it as pinned. Show the owner the command and wait for a yes.
3. With the owner's go-ahead, push to `main`. There is no side road yet: if the push passes the whole gate, `stable` moves to the new release.
4. The push also starts the installer's rehearsal, which installs `stable` as it is at that moment, and so probably the old release. Run the `installer` workflow again once `stable` has moved.
5. The owner restarts the laptop when it suits, and runs the check in [hardware.md](../hardware.md), "After the install". Then go through the hardware checklist there: sound, suspend, the fingerprint reader and the monitors are what no virtual machine can show.

## Going back

Choose the pinned system in the boot menu, or run `sudo bootc rollback` and restart. Both are boot-changing, so the owner says yes first. Going back does not undo what newer apps have done to their own settings.

The laptop goes on following `stable`, so the next update would bring the new release again. Revert the commit and push, so that `stable` returns to the old release.

When the new release has proven itself, unpin the old system: `sudo ostree admin pin --unpin <its position>`.
