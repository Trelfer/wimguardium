# The install and the answer file

[← WIMguardium](../README.md)

- **Schneegans answer files** (they build and run `pe.cmd`) run as designed: WinPE runs the answer file's own `pe.cmd`, which finds `install.wim` on the share, partitions the disk, applies Windows, adds the drivers and the `$OEM$` payload, and restarts into the new Windows.
- **Other answer files** run through Windows Setup, which installs from the share. (A network-booted WinPE makes Setup look for a Windows Deployment Services server; the container clears the boot information it reads that from, once the share is connected, so Setup runs as it does from a USB stick. Setup carries the drivers WinPE loaded into the new Windows; not yet confirmed on Intel VMD hardware.)
- **No answer file:** Windows Setup runs interactively, installing from the share.

The answer file is `autounattend.xml` in `/config/autoinstall/`, kept current by the [Schneegans generator](#schneegans-answer-files-kept-current), or made with [Winhance's generator](#answer-files-from-winhance-kept-current) from a Winhance answer file or configuration. It picks the Windows edition to install. It is served as a copy with two additions: the [software stage's](software.md) first-logon command and the [firmware-installer block](firmware-software.md). Your file is never changed. Your answer file usually holds a local admin password, so keep it in appdata and out of any repository.

## Schneegans answer files, kept current

Put the `autounattend.xml` from Christoph Schneegans' [unattend generator](https://schneegans.de/windows/unattend-generator/) in `/config/autoinstall/` and leave its first comment in place: that comment is your generator link, the same one its *Bookmark selection* button gives you, and it holds your selections. At each update check the generator rebuilds the file from your selections, so its fixes and improvements for new Windows releases come through without you downloading the file again.

With [`AUTO_UPDATE=false`](../README.md#updates) your file is served exactly as it is.

- **Your file is never changed.** The rebuild is kept in `/config/schneegans` and served in its place; your file stays the fallback. If the site can't be reached, or returns something that isn't an answer file, the last rebuild is served, or your file when there is none yet.
- **One request per check** (about 66 KB). The served file changes only when the generator's output does.
- **To change a setting,** open your link (or import the file) in the generator, change it there and put the new file in the folder. Edits made to the file by hand are replaced by the rebuild; to serve a hand-edited file as it is, remove its first comment.
- **A file whose first comment isn't its generator link** is served as it is, and the log says it isn't kept current.
- **The link holds your local admin password,** as the file does. The container never logs it, and keeps the rebuild readable only by its own user.

## Answer files from Winhance, kept current

[Winhance](https://github.com/memstechtips/Winhance) builds answer files in its Builder mode. Either of these in `/config/autoinstall/` is made into the served answer file with Winhance's own generator, the one Winhance runs for `--generate-autounattend`:

- **An answer file Winhance made,** such as your own or [UnattendedWinstall's](https://github.com/memstechtips/UnattendedWinstall) (made with Winhance's recommended settings). Winhance keeps the settings it made the file from inside it, with the pictures it sets. At each update check the container makes the file again from them with Winhance's latest release, so its fixes and improvements for new Windows releases come through without you downloading the file again. The rebuild is kept in `/config/winhance` and served in its place. **Your file is never changed** and stays the fallback: it is served as it is with [`AUTO_UPDATE=false`](../README.md#updates), and while there is no working rebuild of it.
- **A configuration file (`.winhance`)** saved from Winhance: the container makes `autounattend.xml` from it in the folder, replacing only an `autounattend.xml` that Winhance made. If one from anywhere else is in the folder, it stays and the log says so; remove it to use the configuration. Use one `.winhance` file; it is used before an answer file.

- **Winhance isn't part of WIMguardium.** While either is present, the container downloads the source of Winhance's latest release from GitHub and builds the generator with the current .NET 11 SDK, Microsoft's newest release (checked against Microsoft's SHA-512, kept in `/config/dotnet` and updated to each new .NET 11 release at the update checks). The SDK takes about 630 MB and the generator about 80 MB in `/config/winhance`; a build takes a few minutes. Then the container runs the generator. Only the small program that runs the generator, and stand-ins for the parts of Winhance that work only on Windows, are WIMguardium's ([`wimguardium/winhance`](../wimguardium/winhance)).
- **Always current.** At each update check the container looks for a newer Winhance release and builds it. The answer file is made again when the release or your file changes, and is otherwise left as it is. With `AUTO_UPDATE=false` the current build and SDK stay, and a changed `.winhance` configuration is still made into a new answer file.
- **Fail-safe.** If a release can't be downloaded or doesn't build, or its generator fails on your file, the last working build stays in use and the log says why. The same happens if a release changes a part of Winhance that a stand-in replaces (the folder permissions its scripts set): that release isn't used until WIMguardium is updated for it.
- **With neither in the folder,** `/config/winhance` and `/config/dotnet` are removed. An answer file made from a `.winhance` file stays, and is then kept current as an answer file Winhance made.

Two things differ from running Winhance on a PC:
- **Settings are kept even when the PC making the file lacks them.** On a PC, Winhance leaves out scheduled-task and power settings that PC doesn't have. The answer file is for a fresh install, so the container keeps them all. The script Winhance writes checks each one on the new PC and skips any it doesn't have.
- **From a `.winhance` file, your own pictures aren't carried.** A wallpaper or lock-screen picture from your own files isn't part of the configuration, so the answer file doesn't set it; an answer file Winhance made carries its pictures, and they come through. Windows' own pictures work as they do in Winhance.

Tested: UnattendedWinstall 4.0.0's file (made with Winhance 26.12.09) was made again with Winhance 26.12.20 with the same settings and wallpaper, and served with the software stage's first-logon command.

Winhance is by Marco du Plessis ([memstechtips](https://github.com/memstechtips)), under the [PolyForm Shield 1.0.0](https://github.com/memstechtips/Winhance/blob/main/LICENSE) license.

## Settings we recommend in your answer file

WIMguardium serves your answer file with two additions of its own; everything else is yours. A few generator options pair well with the build:

- **Firmware app installs (WPBT) — already handled, leave it to us.** WIMguardium blocks the firmware's auto-installed software **before the first boot**, offline, on every build (see [Software installs from firmware](firmware-software.md)). You don't need the generator's *Disable Windows Platform Binary Table* option; selecting it as well does no harm.
- **Worth turning on in the generator:**
  - *Disable app suggestions / Content Delivery Manager* — stops the suggested and auto-installed consumer apps. It's consumed at first sign-in, so it belongs in the answer file, not pre-boot.
  - *Prevent the download of device-specific apps* — stops Windows fetching the companion app some devices advertise (the same idea as WPBT, delivered over the network instead).
- **Leave off:** *Exclude drivers from Windows Update.* WIMguardium's [update rounds](software.md#update-rounds) rely on Windows Update for drivers, so excluding them drops a main source of coverage — especially on boards with no vendor tool.

### A clean, zero-pin Start menu

Windows re-pins its defaults (Edge, Store, Office…) at each user's first sign-in. To ship an empty **Pinned** area, set the *Configure Start pins* policy to an empty list. The value takes the JSON itself, **not** a path to a `.json` file:

| | |
|---|---|
| Key | `HKLM\SOFTWARE\Policies\Microsoft\Windows\Explorer` |
| Value | `ConfigureStartPins` (REG_SZ) |
| Data | `{"pinnedList":[],"applyOnce":true}` |

`applyOnce` stamps the empty layout once at first sign-in and then leaves whatever the user pins alone; drop it (or set it `false`) to re-clear at every sign-in. Needs Windows 11 24H2 or newer. Add it through the generator's registry-tweaks or first-logon-script options. *(Lab-verified: the empty list removes the Pinned row entirely; the content form above works, a path to a file does not.)*

