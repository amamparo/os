# Installing the laptop

This puts the signed image on the ThinkPad from a USB stick, in one go. It erases the laptop's disk. It is also how a rebuild starts.

The stick holds Fedora's own installer, with one file from this repo added: [installer/os.ks](../../installer/os.ks), which tells the installer what to do. The image itself is not on the stick. The installer fetches `ghcr.io/amamparo/os:stable` over the network and refuses it unless it carries this repo's signature.

GitHub builds the installer and rehearses it in a virtual machine: it joins a simulated Wi-Fi network and installs the image as you will, boots the result and tests it, and checks that an unsigned image is refused. Only an installer that passed is kept, and `just stick` fetches that one.

The steps on the Mac and in the installer are what the rehearsal does. The steps that need the ThinkPad itself (its firmware menu, its boot menu, its own Wi-Fi card and your router, its first boot) come from Lenovo's and Fedora's documentation. All of them were followed on this laptop on 2026-12-27 and worked as written, except that Secure Boot was off in the firmware. Correct them here when one turns out wrong.

## What you need

- This Mac, with this repo.
- A USB stick of 2 GB or more. Everything on it is erased. If it is bigger than 130 GB, `just stick` first has you type its size, in case it is a drive that holds your files.
- The name and password of your Wi-Fi network. The installer can join a network that takes one password, such as a home network or a phone's hotspot. It cannot join one that also wants a username, one that opens a sign-in page, or one that hides its name. Through a phone's hotspot the install uses about 3 GB of mobile data. With a network cable plugged in, it needs no Wi-Fi at all.
- The passphrase you want for the laptop's disk. You type it at every start of the laptop. Use only letters, digits and signs that a US keyboard has, because the screen that asks for it knows no other layout.
- About an hour: 15 minutes for the stick, 10 to 30 minutes for the install, 10 minutes for the first start.

## 1. Make the stick, on the Mac

In a terminal, in this repo:

```sh
just stick
```

It fetches the installer and asks you to plug in the stick. The stick must be the only USB disk plugged in, so unplug any other first. It names the stick it found, shows what the stick holds, and waits for you to type `erase` before it writes anything. It then asks for your Mac password, writes the stick and reads it back. It ends with "The stick is ready". It changes nothing on the laptop.

## 2. Check the ThinkPad's firmware, once

This makes sure the laptop will start Fedora's installer with Secure Boot left on.

1. Start the ThinkPad and press F1 at the Lenovo logo. The firmware's settings open.
2. Go to Security, then Secure Boot. Secure Boot must say On. If it says Off, set it to On.
3. If there is a line "Allow Microsoft 3rd Party UEFI CA", set it to On. Fedora's installer is signed with that key. If there is no such line, change nothing.
4. Press F10 to save and leave.

## 3. Start the installer

1. Turn the ThinkPad off. Plug in the charger and the stick.
2. Turn it on and press F12 at the Lenovo logo, more than once if needed. A short list of devices appears.
3. Choose the USB stick and press Enter.
4. A black menu appears with "Test this media & install Fedora 45" marked. Press Enter, or wait a minute. It checks the stick, which takes a minute or two, and then starts the installer. The screen stays in plain text; that is how this installer looks.

Nothing on the laptop's disk has changed yet.

## 4. Join your Wi-Fi

The installer first says "Checking that the image can be fetched.", which can take up to a minute. If it can, as with a network cable, it says "The image can be fetched." and the rest of this step does not appear.

Otherwise it says "The image cannot be fetched yet", looks for Wi-Fi networks for up to half a minute, and lists the ones it found, each with a number. A space in a network's name is shown with a backslash before it, so "Home 5G" reads `Home\ 5G`. That is only how the list writes it.

1. At "Try 1. Network number, or Enter to look again:", type the number of your network and press Enter. If your network is not in the list, press Enter alone and the installer looks again. The number after "Try" goes up by one each time round.
2. At "Try 1. Password (nothing shows as you type):", type the Wi-Fi password and press Enter.

Within a minute it says "Joined.", checks again, says "The image can be fetched." and goes on.

If it says "That did not work", the password was wrong or the network gave the laptop no address. A line that starts with "Error:" can come just before it. It shows the list again, and you can try as often as you like.

If it says "Joined." and then "The image cannot be fetched yet", the Wi-Fi worked and the internet behind it did not. Join your phone's hotspot instead. If that ends the same way, stop and start a Claude Code session in this repo.

The installer goes no further until it can fetch the image, so nothing on the disk changes meanwhile. If your network never shows or never works, turn on your phone's hotspot and join that one. To give up, hold the power button until the laptop turns off.

The installer forgets the password when the laptop turns off. The first start asks for your Wi-Fi again.

## 5. Give the disk its passphrase

The installer says "Please provide a default LUKS passphrase" and then "Passphrase:".

1. Type the passphrase and press Enter. Nothing shows as you type.
2. At "Passphrase (confirm):", type it again and press Enter.

If it says the passphrase is weak and asks whether to use it anyway, the choice is yours.

## 6. Start the install

A screen headed "Installation" lists Language settings, Time settings and Installation Destination, each with an `[x]`. Its last line offers "'b' to begin installation, 'q' to quit".

This is the last point where nothing has changed. `q` leaves the disk as it was.

Type `b` and press Enter. **This erases the laptop's disk.**

The installer now sets up the encrypted disk and fetches the image, which is about 3 GB. The rehearsal on GitHub takes 5 minutes for this; on a home connection expect 10 to 30, most of it under "Installing the software" with little on the screen.

When the install is done, the laptop turns itself off. That is the sign that it worked.

If it stops with an error instead, the screen stays on and says so. Nothing is lost that was not already erased. Take a photo of the screen. If it says "The following error occurred while installing the payload", the image did not arrive whole, and a Wi-Fi connection that dropped is the likely cause: hold the power button until the laptop turns off, move it closer to the router, and start again from step 3. If that happens twice, or the error says anything else, start a Claude Code session in this repo.

## 7. Start the laptop

1. Once the laptop is off, pull out the stick.
2. Press the power button.

## 8. The first start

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

It waits for the rehearsal, about 20 minutes, and shows its steps as they pass. If it ends with a green tick, run `just stick` again. If it fails, start a Claude Code session in this repo and tell it that the installer workflow failed.

## For a session changing the installer

- The installer accepts any image until the kickstart's `%pre` has written the image's own policy, registries.d entry and key. The rehearsal's two refusals are the proof that it has.
- The kickstart holds no passphrase and no account. The installer asks for the first, and GNOME's first-boot setup for the second.
- The installer writes only to an NVMe disk, and to every NVMe disk in the machine.
- [installer/network.sh](../../installer/network.sh) runs before the installer reads the kickstart's disk commands, and ends only once the registry answers. It speaks only to the terminal, and it never saves the Wi-Fi profile: the installer copies a `%pre` script's output, and every saved NetworkManager profile with its password, to the installed system.
- The `network` check rehearses that script's dialogue against stand-ins. The workflow rehearses a real join: [tests/access-point.sh](../../tests/access-point.sh) gives one rehearsal ISO, and never the stick, a simulated radio and a network to join.
- A change to `installer/`, to the image's policy or key, to `tests/install.sh`, to `tests/access-point.sh` or to `tests/vm.sh` is proven by a run of the `installer` workflow. `just stick` takes the installer of the newest run on `main`, and only if that run passed.
- A new signing key reaches the installer only once `stable` is signed with it. The push that changes the key starts a rehearsal against the old `stable`, which fails, and `just stick` then offers nothing. Run the workflow again after `stable` has moved.
