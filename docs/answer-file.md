# The install and the answer file

[← WIMguardium](../README.md)

- **Schneegans answer files** (they build and run `pe.cmd`) run as designed: WinPE runs the answer file's own `pe.cmd`, which finds `install.wim` on the share, partitions the disk, applies Windows, adds the drivers and the `$OEM$` payload, and restarts into the new Windows.
- **Other answer files** run through Windows Setup, which installs from the share. (A network-booted WinPE makes Setup look for a Windows Deployment Services server; the container clears the boot information it reads that from, once the share is connected, so Setup runs as it does from a USB stick. Setup carries the drivers WinPE loaded into the new Windows; not yet confirmed on Intel VMD hardware.)
- **No answer file:** Windows Setup runs interactively, installing from the share.

The answer file is `autounattend.xml` in `/config/autoinstall/`, or generated from your [Schneegans link](#answer-file-from-a-schneegans-generator-link). It picks the Windows edition to install. It is served as a copy with two additions: the [software stage's](software.md) first-logon command and the [firmware-installer block](firmware-software.md). Your file is never changed. Your answer file usually holds a local admin password, so keep it in appdata and out of any repository.

## Answer file from a Schneegans generator link

If you build your `autounattend.xml` with Christoph Schneegans' [unattend generator](https://schneegans.de/windows/unattend-generator/), you don't have to copy the file over at all. Paste the generator link into `AUTOUNATTEND_URL`. That's the address the generator's *Bookmark selection* button gives you, and the link it writes into the file's first comment.

| Variable | Default | Meaning |
|---|---|---|
| `AUTOUNATTEND_URL` | *(empty)* | Your generator link. The container generates `/config/autoinstall/autounattend.xml` from it (replacing a hand-placed one). The link holds your local admin password, so it's never logged; mask it |

At each update check the container downloads the generator's output for your link (one request, about 66 KB) and compares it with the current file. **It only replaces the file when the output actually differs**, so an unchanged result changes nothing that is served. If the site can't be reached or returns something that isn't an answer file, the current file stays. The generator is actively maintained and tracks new Windows releases, so regenerating picks up its fixes for new Windows builds.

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

