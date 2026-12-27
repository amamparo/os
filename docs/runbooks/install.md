# Installing the laptop

This puts the signed image on the ThinkPad from a USB stick, in one go. It erases the laptop's disk. It is also how a rebuild starts.

The stick holds Fedora's own installer, with one file from this repo added: [installer/os.ks](../../installer/os.ks), which tells the installer what to do. The image itself is not on the stick. The installer fetches `ghcr.io/amamparo/os:stable` over the network and refuses it unless it carries this repo's signature.

GitHub builds the installer and rehearses it in a virtual machine: it installs the image as you will, boots the result and tests it, and checks that an unsigned image is refused. Only an installer that passed is kept, and `just stick` fetches that one.

The steps on the Mac and in the installer are what the rehearsal does. The steps that need the ThinkPad itself (its firmware menu, its boot menu, its first boot) come from Lenovo's and Fedora's documentation and have not yet been done on this laptop. Correct them here when one turns out wrong.

## What you need

- This Mac, with this repo.
- A USB stick of 2 GB or more. Everything on it is erased.
- A network cable from the ThinkPad to your router. The installer cannot use Wi-Fi.
- The passphrase you want for the laptop's disk. You type it at every start of the laptop. Use only letters, digits and signs that a US keyboard has, because the screen that asks for it knows no other layout.
- About an hour: 15 minutes for the stick, 30 to 40 minutes for the install, 10 minutes for the first start.

## 1. Make the stick, on the Mac

In a terminal, in this repo:

```sh
just stick
```

It fetches the installer, asks you to plug in the stick, names the stick it found, and waits for you to type `erase` before it writes anything. It then asks for your Mac password, writes the stick and reads it back. It ends with "The stick is ready". It changes nothing on the laptop.

## 2. Check the ThinkPad's firmware, once

This makes sure the laptop will start Fedora's installer with Secure Boot left on.

1. Start the ThinkPad and press F1 at the Lenovo logo. The firmware's settings open.
2. Go to Security, then Secure Boot. Secure Boot must say On. Leave it on.
3. If there is a line "Allow Microsoft 3rd Party UEFI CA", set it to On. Fedora's installer is signed with that key. If there is no such line, change nothing.
4. Press F10 to save and leave.

## 3. Start the installer

1. Turn the ThinkPad off. Plug in the charger, the network cable and the stick.
2. Turn it on and press F12 at the Lenovo logo, more than once if needed. A short list of devices appears.
3. Choose the USB stick and press Enter.
4. A black menu appears with "Test this media & install Fedora 45" marked. Press Enter, or wait a minute. It checks the stick, which takes a minute or two, and then starts the installer. The screen stays in plain text; that is how this installer looks.

Nothing on the laptop's disk has changed yet.

## 4. Give the disk its passphrase

The installer says "Please provide a default LUKS passphrase" and then "Passphrase:".

1. Type the passphrase and press Enter. Nothing shows as you type.
2. At "Passphrase (confirm):", type it again and press Enter.

If it says the passphrase is weak and asks whether to use it anyway, the choice is yours.

## 5. Start the install

A screen headed "Installation" lists Language settings, Time settings and Installation Destination, each with an `[x]`. Its last line offers "'b' to begin installation, 'q' to quit".

This is the last point where nothing has changed. `q` leaves the disk as it was.

Type `b` and press Enter. **This erases the laptop's disk.**

The installer now sets up the encrypted disk and fetches the image, which is about 3 GB. Expect 20 to 40 minutes, most of it under "Installing the software" with little on the screen.

When the install is done, the laptop turns itself off. That is the sign that it worked.

If it stops with an error instead, the screen stays on and says so. Nothing is lost that was not already erased. Take a photo of the screen and start a Claude Code session in this repo.

## 6. Start the laptop

1. Once the laptop is off, pull out the stick.
2. Press the power button.

## 7. The first start

1. The laptop asks for the disk passphrase. Type it and press Enter.
2. GNOME's welcome screens appear. Choose your language and keyboard, join your Wi-Fi, and set the time zone.
3. On "About You", the username must be `aaron`. Leave "Set up parental controls for this user" off: with it on, your account could not administer the laptop.
4. Choose your password and finish.

The laptop is now running the signed image, and from here it updates itself.

## Getting a new installer

`just stick` sends you here when GitHub's newest installer is more than a week old. The image changes every day, and an installer is only trusted with an image it was rehearsed with. This has GitHub build the installer again and rehearse it with today's image:

```sh
gh workflow run installer.yml --ref main && sleep 15 &&
  gh run watch "$(gh run list --workflow installer.yml --limit 1 --json databaseId --jq '.[0].databaseId')" --exit-status
```

It waits for the rehearsal, about 45 minutes, and shows its steps as they pass. If it ends with a green tick, run `just stick` again. If it fails, start a Claude Code session in this repo and tell it that the installer workflow failed.

## For a session changing the installer

- The installer accepts any image until the kickstart's `%pre` has written the image's own policy, registries.d entry and key. The rehearsal's two refusals are the proof that it has.
- The kickstart holds no passphrase and no account. The installer asks for the first, and GNOME's first-boot setup for the second.
- The installer writes only to an NVMe disk, and to every NVMe disk in the machine.
- A change to `installer/`, to the image's policy or key, to `tests/install.sh` or to `tests/vm.sh` is proven by a run of the `installer` workflow. `just stick` takes the installer of the newest run on `main`, and only if that run passed.
- A new signing key reaches the installer only once `stable` is signed with it. The push that changes the key starts a rehearsal against the old `stable`, which fails, and `just stick` then offers nothing. Run the workflow again after `stable` has moved.
