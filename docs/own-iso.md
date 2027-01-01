# Your ISOs

[← WIMguardium](../README.md)

Put any number of `.iso` files in the `/iso` folder. Each one becomes an entry in the device's boot menu, next to the Windows 11 the container downloads (unless `DOWNLOAD_WINDOWS=false`). Remove an ISO and its entry goes. Two kinds work:

- **A Windows install ISO** (with `sources/install.wim`, `.esd` or `.swm`): Tiny11, AtlasOS, or one made with your own tools. Everything described here applies to it as to the downloaded files: the answer file, drivers, the enrollment package and the first-logon software stage.
- **A WinPE with a deployment of its own** (no install image), such as OSDCloud. The container serves its WinPE over the network and lets it run its own startup. It loads your [WinPE drivers](drivers.md) and the Intel storage drivers first, then runs the image's `startnet.cmd` as WinPE would. The image's own tool then decides what happens, so WIMguardium's answer file, first-logon software stage, enrollment package and firmware-installer block don't apply. (A WinPE with its own `winpeshl.ini` is served unchanged, without the extra drivers.)

Only Windows media can be an entry. Network boot runs on Microsoft's own signed boot manager, which starts Windows boot images and nothing else, so Linux or other tools ISOs can't be served. That is what keeps Secure Boot on without a shim or key enrollment.

## The boot menu

A device that network-boots shows Windows Boot Manager's menu, one entry per image:

```
Install Windows 11 26H2 (erases the disk)
Install tiny11 (erases the disk)
Start OSDCloud (its own deployment)
```

The downloaded Windows comes first, then your ISOs by file name. Pick one with the arrow keys and press Enter; **Esc** goes back to the firmware's boot menu. With a single image, the menu shows *Install Windows (erases this computer's disk)* as before.

| Variable | Default | Meaning |
|---|---|---|
| `DOWNLOAD_WINDOWS` | `true` | `true`: the container downloads the current Windows 11 and offers it in the menu. `false`: only your ISOs (the downloaded files are removed) |
| `PREFERRED_ISO` | `default` | The highlighted entry, and the one `AUTO_INSTALL=true` installs. `default`: the downloaded Windows. Otherwise an ISO's file name without `.iso`, in any case, e.g. `tiny11`. If it names no ISO in the menu, the first entry is used and the log says so |

Every entry starts from the same boot manager (`BOOT_MANAGER`), and each boots its own media's WinPE, so each image installs with the Windows Setup it was made with. A device downloads only the WinPE of the entry it picks. Each image has its own folder on the install share; the first-logon stage and your custom files are stored once and linked into each.

## Images with 2011 boot files

Microsoft is retiring the Secure Boot certificates from 2011 ([KB5025885](https://support.microsoft.com/topic/kb5025885-how-to-manage-the-windows-boot-manager-revocations-for-secure-boot-changes-associated-with-cve-2023-24932-41a975df-beb2-40c1-99a3-b3ff139f832d)). Current Windows 11 media carries boot files signed for both the 2011 and the 2023 certificates; older media (Windows 10, early Windows 11 releases, a WinPE made with an older ADK) carries only the 2011 ones. The container reads the signatures of each image's boot files. An image with only 2011 boot files:

- **is served,** marked *2011 boot files* in the menu and in the log, which recommends rebuilding it from current Windows 11 media (for a WinPE such as OSDCloud's, with a current ADK);
- **boots under either boot manager.** The device's Secure Boot checks only the boot manager; the boot manager then checks WinPE's loader, and it accepts the 2011-signed one. Tested in a VM with Secure Boot on: a Windows 10 22H2 WinPE started under the 2023 boot manager on firmware trusting only the 2023 certificates, and on firmware with the 2011 certificate revoked, and picked from the menu next to Windows 11, it installed from its own share.

Network boot itself is the same for every entry: proxy DHCP, Microsoft's signed boot managers with the [Secure Boot fallback](boot-managers.md), and the [menu or unattended](../README.md#environment-variables) start.

## How an ISO is imported

The ISO folder is an import source. At start and at each update check, before anything is served, the container imports every ISO in it into `/config/iso-images/`. It copies out only what WIMguardium serves: the boot files, the install image, and the ISO's own answer file and `$OEM$` files if it has them. Devices are served from that import. The ISO itself is never changed and stays the source of its import.

- **The fastest install image.** The image's format is read from its header inside the ISO before anything is copied. An image in Windows' high-ratio LZMS format (an `install.esd`, or one exported with DISM's `/Compress:recovery`, as Tiny11 does) is repacked to LZX, the format of Microsoft's own `install.wim`. It holds the same Windows images, and every device unpacks it much faster over the network. A split image (`install.swm`, `install2.swm`, …) is joined into one `install.wim` the same way. Any other image is copied as it is. Repacking takes a few minutes of the server's CPU, once per ISO, and about twice the image's size in free space while it runs.
- **A record of every ISO.** `/config/iso-images/imports.json` lists each ISO with its SHA-256, whether it was imported or failed (and why), and what was done to its install image. An ISO is checked again only when its name, size or time changes. A renamed or copied ISO with the same content uses the existing import.
- **The folder stays in step.** A new or changed ISO is imported. A removed ISO's import is deleted. An ISO that failed to import (unreadable, not 64-bit UEFI media, not enough free space) is left out of the menu and tried again at the next check.
- **Disk space.** An import takes about the ISO's size, a little more when its image was repacked, since LZX is less compact than LZMS. The install share links to it rather than holding a second copy.
- **One edition, whatever its name.** An install image with a single edition (LTSC, a UUP dump build, your own capture) often names it differently from what the answer file picks: Schneegans' files ask for "Windows 11 Pro", a UUP dump build calls it "Windows 11 Professional", LTSC "Windows 11 IoT Enterprise LTSC 2024". When the answer file names an edition the image doesn't have, the served copy installs the image's only edition (index 1), and the log says so. Your answer file itself isn't changed. An image with several editions is installed as the answer file says.
- **A WinPE that starts Setup directly.** WinPE runs the network install from its usual startup (`winpeshl.exe`). Some modified media set WinPE's startup to `X:\sources\setup.exe` instead (Tiny11 Core does), and that Setup, network-booted, looks for a WDS server and stops with a *WdsClient* error. The served WinPE copy starts the usual way, and the log says so. The ISO itself isn't changed.

## The ISO's own answer file

A modified Windows ISO can carry an `autounattend.xml` of its own (Microsoft's ISOs have none). Which answer file a device gets:

- **A project's stock answer file is recognised.** [Tiny11](https://github.com/ntdevlabs/tiny11builder)'s builder copies the `autounattend.xml` from its repository unchanged into every ISO it makes. That file only answers Windows Setup's own questions (skip the product key, hide the online-account screens, install image 1 compressed); Tiny11's changes are in the image itself. The container compares the ISO's file with every version of that file in Tiny11's repository, by SHA-256, and when they match and you have an answer file, **yours is used**. Tiny11's image keeps all its changes. The list of versions is refreshed at each update check while an ISO carries an answer file; if GitHub can't be reached, the last list is used.
- **Any other answer file inside the ISO** (a modified Tiny11 file, AtlasOS and the like) is how its project installs it, so by default (`PREFER_ISO_ANSWER_FILE=true`) the ISO's file is used and yours is not. Set `PREFER_ISO_ANSWER_FILE=false` to use yours. Either way, the ISO's `$OEM$` files go with its own answer file only.
- **No answer file of yours:** the ISO's own file is used.

Whichever file is served gets the first-logon software stage added to it as its first first-logon command, so drivers, runtimes and your software install on every build. The log names the file used, for example `answer file: yours, autounattend.xml; the one inside tiny11.iso is Tiny11's stock file`.

Tested in a VM with Secure Boot on: a Tiny11 ISO made with Tiny11's builder installed with Tiny11's own answer file, and with a Schneegans answer file, which ran unattended on Tiny11's image. The first-logon software stage ran on both.

Also tested: an [AtlasOS](https://atlasos.net/) ISO made with Atlas Manager 0.6.2 (Windows 11 Pro). It installed with Atlas's own answer file, which asks for the product key, edition, disk, region and keyboard, and copies Atlas's files from the ISO's `$OEM$` folder. The software stage ran first; Atlas's own first-logon step then signed out, the account was asked to set a password, and Atlas Manager opened at the next sign-in, ready to install Atlas.

Also tested, each installed unattended with a Schneegans answer file and the software stage run to the end:
- **Windows 11 IoT Enterprise LTSC 2024** (Microsoft's evaluation ISO). It has one edition and no App Installer, so the stage installed winget first.
- **A UUP dump build** (26100.1, Pro), made with UUP dump's Linux converter. Its one edition is named "Windows 11 Professional".
- **Tiny11 Core** (from Tiny11's `tiny11Coremaker.ps1`), which starts Setup directly in its WinPE. Core removes Windows' servicing, so .NET Framework 3.5 can't be turned on, and Intel Driver & Support Assistant's installer waits until the stage stops it at 45 minutes.
- **A sysprepped image of your own** (Windows 11 Pro 26H2 with apps, generalized with `sysprep /generalize /oobe`, captured with `DISM /Capture-Image` under its own name, on Microsoft's boot files in an ISO whose 14 GB `install.wim` needs ISO 9660 level 3). The image's accounts stay as you captured them.

## Example: OSDCloud

[OSDCloud](https://www.osdcloud.com) (David Segura / Recast Software) builds a WinPE that downloads Windows from Microsoft and deploys it with the OEM's driver pack, Autopilot settings and more. You don't need it to use WIMguardium, but if you deploy with OSDCloud, WIMguardium can network-boot it with Secure Boot on:

1. Build an OSDCloud ISO as [OSDCloud's setup guide](https://www.osdcloud.com/osdcloud-v1/osdcloud/setup) describes.
2. Put `OSDCloud.iso` (from the workspace folder) in `/iso`. The menu gets *Start OSDCloud (its own deployment)*, and the log shows `OSDCloud.iso (its own OSDCloud deployment)`.
3. Network-boot a device and pick that entry (or set `PREFERRED_ISO=OSDCloud`): OSDCloud starts as it does from a USB stick.

Tested in a VM with Secure Boot on (2011 and 2023 certificates), last on 2026-12-31: an OSDCloud 26.12.14.1 zero-touch ISO network-booted from the boot menu, downloaded Windows 11 26H2 Pro from Microsoft, applied it, and the device started Windows setup (OOBE) from its own disk. A boot ISO from [OSDCloudBoot](https://www.powershellgallery.com/packages/OSDCloudBoot) 26.12.29.1 (the newer builder for OSDCloud's WinPE, Windows ADK base) network-booted to OSDCloud's deployment window the same way.

Good to know:
- **Only the WinPE is served.** Content kept *beside* WinPE on OSDCloud media (`OSDCloud\OS`, `OSDCloud\DriverPacks` and the like on a USB stick) isn't reachable over the network, so WinPE needs internet access and downloads Windows and driver packs from their sources. Settings that `Edit-OSDCloudWinPE` puts *inside* WinPE (the workspace's `Config` folder, e.g. Autopilot profiles) work as usual.
- **Network drivers.** OSDCloud's WinPE comes from the Windows ADK, which has fewer network drivers than the Windows Setup WinPE that WIMguardium normally serves. If OSDCloud keeps saying *"IP address not yet assigned by DHCP"*, WinPE has no driver for the network adapter. Add it to OSDCloud's WinPE (`Edit-OSDCloudWinPE -CloudDriver *` adds the common vendor network and storage packs) or to WIMguardium's [WinPE drivers](drivers.md#extra-winpe-drivers): WIMguardium loads those before OSDCloud starts.
- **A download that fails to apply.** OSDCloud downloads Windows in one stream and doesn't check it against Microsoft's hash. If `Expand-WindowsImage` stops with `0x8007025D` (or PowerShell closes while applying), the file was damaged on the way, which some proxies and filtering firewalls do to large downloads; run OSDCloud again, or from a network that doesn't alter downloads. (WIMguardium's own Windows download is checked against Microsoft's hash and fetched again when damaged.)
- **OSDCloud does the deployment:** it wipes and partitions the disk, applies Windows, adds drivers, and handles Autopilot, provisioning packages and OOBE its own way. WIMguardium's answer file, software stage, enrollment package and firmware-installer block aren't used.
- **Zero-touch:** `AUTO_INSTALL=true` with an OSDCloud image that starts without asking (e.g. `Edit-OSDCloudWinPE -StartOSDCloud '-ZTI'`) erases the disk of any device that network-boots. It is off by default; see [Before turning on AUTO_INSTALL](../README.md#before-turning-on-auto_install).

