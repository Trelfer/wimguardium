<p align="center"><img src="brand/svg/WIMguardium-title.svg" width="720" alt="WIMguardium"></p>

A containerized approach to deploying Windows 11 over the network that prioritizes automation and security. It uses Microsoft's own signed boot files, making it a first-party Secure Boot solution that needs no changes to out-of-the-box firmware settings.\*

**Where it came from.** WIMguardium started as a simple iVentoy wrapper with bolted-on QoL features for unattended Windows installs. However, network installs of Windows don't need a third-party boot loader: Microsoft's own boot manager can do the job when it's staged properly. As the scope grew, and the focus shifted to compatibility and security, it became clear that a dedicated solution was warranted. So the project grew into its own install server. The name is a nod to the levitation charm and to Windows Imaging (`.wim`) files, which it lifts onto devices over the network.

<sub>\* Network boot (PXE) itself must be on. It is out of the box on many business models, but that varies by model, even within one brand. Where it's off, turn it on in the firmware setup: **Enable UEFI Network Stack** (Dell), **Network (PXE) Boot** (HP), **IPv4 Network Stack** (Lenovo), or **Network Stack** on most consumer motherboards.</sub>

## Overview

1. A device network-boots (UEFI). The container answers as **proxy DHCP**: your existing DHCP server still hands out the address, and the container only adds "boot `wdsmgfw.efi` from me". It hands out no addresses.
2. The device downloads Microsoft's **WDS network boot program**, which starts **Microsoft's Windows boot manager**, both over TFTP and just as a Windows Deployment Services server boots devices. Its firmware checks each signature against its own Secure Boot keys, exactly as it does for Windows on its disk.
3. The boot manager loads **WinPE** (the Windows Setup environment) over TFTP, along with the drivers WinPE needs: 16 blocks per acknowledgement instead of one, several times faster. See [Faster WinPE download](docs/boot-managers.md#faster-winpe-download).
4. WinPE connects to the container's **SMB share** and installs Windows from its `install.wim`, with your answer file, drivers and first-logon payload.

This is the network boot Microsoft documents in [Configure a PXE server to load Windows PE](https://learn.microsoft.com/en-us/windows/deployment/configure-a-pxe-server-to-load-windows-pe): WIMguardium is the PXE responder, TFTP server and file share from that page, set up and kept current for you. All of it comes from stock Windows 11 files that the container downloads from Microsoft, or from an ISO you supply. Microsoft's files are never changed.

**Devices: 64-bit PCs (x64) that boot in UEFI mode.** That covers Intel and AMD PCs. ARM64 PCs (such as Snapdragon laptops) and legacy BIOS boot aren't supported: the container serves x64 Windows only, and its network boot answers x64 UEFI devices only.

**Stretch goal: ARM64 alongside x64, from the same container.** Microsoft's ARM64 Windows 11 media has the same signed network-boot programs (the 2011- and 2023-signed boot manager and WDS program) as x64. A device reports its architecture when it network-boots, so one container can send each device down its own path: its own boot files, WinPE, install image and first-logon software. No second instance or setting would be needed.

## Features

- **First-party Secure Boot.** Devices boot only Microsoft-signed files: no shim and no key enrollment. Both the 2023- and the 2011-signed boot managers are served, and a device that refuses one gets the other automatically. See [Boot managers](docs/boot-managers.md).
- **Always current.** The container downloads the current Windows 11 release from Microsoft, with every edition of the consumer or the business (Enterprise) media, so your answer file picks the edition. Windows, the Intel drivers, the answer file and the enrollment token are checked at each start (or daily) and renewed when there's something newer, or kept as they are with `AUTO_UPDATE=false`. See [Windows 11](docs/windows-media.md) and [Updates](#updates).
- **Bring your own files.** Use any `autounattend.xml`, and add any number of Windows ISOs (Tiny11, AtlasOS, your own) or WinPEs that run their own deployment (OSDCloud): each is an entry in the boot menu next to the downloaded Windows. See [The install](docs/answer-file.md) and [Your ISOs](docs/own-iso.md).
- **Storage drivers for WinPE.** The current Intel RST/VMD drivers come straight from Intel, so WinPE sees NVMe disks on modern Intel machines. Add your own WinPE drivers (e.g. for a dock's network adapter) and files for the new Windows. See [Drivers for WinPE and custom files](docs/drivers.md).
- **Provisioning packages.** Drop in your own packages, such as an RMM's onboarding package, or let the container keep a bulk-enrollment package that joins each device to Entra ID and Intune, renewed automatically. Each is applied once the baseline is in place, then deleted from the device. See [Provisioning packages](docs/provisioning.md) and [Entra enrollment package](docs/enrollment-package.md).
- **A baseline at first logon, then a hand-off.** The manufacturer's driver pack, runtimes and your own baseline software, including Microsoft 365 Apps, are installed during the build for all users. Then the device updates itself at the sign-in screen, restarting as needed, until Windows, drivers and firmware are current. From there, your management tools take over. See [Software at first logon](docs/software.md) and [Best practices](#best-practices).
- **No vendor software from the firmware.** Programs that the firmware pushes into Windows (WPBT) are blocked. See [Software installs from firmware](docs/firmware-software.md).

## Supported integrations

- **[Schneegans unattend generator](https://schneegans.de/windows/unattend-generator/).** Put the generator's `autounattend.xml` in the answer-file folder: at each update check the generator rebuilds it from your selections, so its fixes for new Windows releases come through without downloading it again. See [Schneegans answer files, kept current](docs/answer-file.md#schneegans-answer-files-kept-current).
- **[Winhance](https://github.com/memstechtips/Winhance).** Put an answer file Winhance made (yours, or [UnattendedWinstall's](https://github.com/memstechtips/UnattendedWinstall)), or your Winhance configuration (`.winhance`), in the answer-file folder: the container makes the answer file with Winhance's own generator, built from its latest release, from the settings it carries, and keeps it current. See [Answer files from Winhance](docs/answer-file.md#answer-files-from-winhance-kept-current).
- **[OSDCloud](https://github.com/OSDeploy/OSD).** Network-boot an OSDCloud ISO with Secure Boot on, and it deploys as it would from a USB stick. See [Example: OSDCloud](docs/own-iso.md#example-osdcloud).
- **[ImmyBot](https://www.immy.bot).** Put its provisioning package in the provisioning folder and each device hands itself to ImmyBot after the build: the recommended route for multi-tenant. See [ImmyBot](docs/immybot.md).
- **[Office Customization Tool](https://config.office.com/deploymentsettings).** Put its configuration file in the software folder and Microsoft 365 Apps installs during the build. See [Your software](docs/software.md#your-software).

## Install

The container needs **its own IP address on the network the devices boot on**, outside your DHCP server's pool: a Docker [macvlan](https://docs.docker.com/engine/network/drivers/macvlan/) or [ipvlan](https://docs.docker.com/engine/network/drivers/ipvlan/) network (here `buildnet`) with a fixed IP. Proxy DHCP answers broadcasts, so the container must be on the same network segment as the devices. Host networking won't do, because the container runs its own SMB server on port 445.

```
docker run -d --name wimguardium --restart unless-stopped \
  --network buildnet --ip 192.0.2.250 \
  --cap-drop=ALL --cap-add=NET_BIND_SERVICE --cap-add=SETUID --cap-add=SETGID \
  --cap-add=CHOWN --cap-add=KILL --security-opt=no-new-privileges \
  --read-only --tmpfs /run --tmpfs /tmp \
  --tmpfs /var/lib/samba --tmpfs /var/cache/samba --tmpfs /var/log/samba \
  -e PUID=1000 -e PGID=1000 \
  -v /path/to/wimguardium/config:/config \
  -v /path/to/wimguardium/iso:/iso:ro \
  ghcr.io/trelfer/wimguardium:latest
```

The first start downloads Windows from Microsoft (about 6 GB, in the background) and then serves it. The log ends with `network boot (proxy DHCP + TFTP) running`. Network-boot devices once, from the firmware's one-time boot menu (F12 or similar), and keep the disk first in the boot order.

### Environment variables

Everything is set with environment variables (`-e NAME=value`); there is no web UI.

| Variable | Default | What it does | Details |
|---|---|---|---|
| `PUID` | `99` | User ID that owns the files in `/config`. `0` (root) and the container's own service IDs are refused | |
| `PGID` | `100` | Group ID for the same files | |
| `SERVER_IP` | *(empty)* | The address the container serves from. Empty: its own address. Set it only if the container has several | |
| `AUTO_INSTALL` | `false` | **`false` (default, recommended):** the device shows the menu, *Install Windows (erases this computer's disk)*, and installs only after someone at it presses Enter (**Esc** goes back to the firmware's boot menu). **`true`:** for experienced setups only. The install starts by itself and ⚠️ **erases the disk of any device that network-boots** on that network. Turn it on only with an isolated build VLAN or switch port that only build machines can reach, and a deployment you've tested end to end with `false` | [Before turning on AUTO_INSTALL](#before-turning-on-auto_install) |
| `AUTO_UPDATE` | `true` | `true`: at each check, bring everything in use up to date (Windows, the Intel drivers, your Schneegans answer file, your Winhance generator). `false`: keep what is there, and build only what is missing or made from your files that changed | [Updates](#updates) |
| `AUTO_UPDATE_SCHEDULE` | *(empty)* | Empty: check for updates at each container start. `HHMM` (e.g. `0030`): also daily at that local time, for containers that stay up for weeks | [Updates](#updates) |
| `PXE_LOG` | `summary` | `summary`: one line per step of each network boot. `full`: also every proxy DHCP answer and TFTP transfer | [Troubleshooting](#troubleshooting) |
| `BOOT_MANAGER` | `2023` | Which signed boot manager devices get: `2023` (recommended) or `2011` | [Boot managers](docs/boot-managers.md) |
| `FALLBACK_BOOT_MACS` | *(empty)* | MAC addresses (comma or space separated) of devices that get the other boot manager | [Boot managers](docs/boot-managers.md) |
| `AUTO_FALLBACK` | `false` | `true`: a device whose Secure Boot refuses the boot manager gets the other one from its next network boot | [Boot managers](docs/boot-managers.md) |
| `FALLBACK_EXPIRY_DAYS` | `30` | Devices added automatically leave the fallback list after this many days | [Boot managers](docs/boot-managers.md) |
| `DOWNLOAD_WINDOWS` | `true` | `true`: download the current Windows 11 from Microsoft and offer it in the boot menu. `false`: offer only your ISOs | [Your ISOs](docs/own-iso.md#the-boot-menu) |
| `PREFERRED_ISO` | `default` | With several images in the menu: the highlighted entry, and the one `AUTO_INSTALL=true` installs. `default`: the downloaded Windows; otherwise an ISO's file name without `.iso` (e.g. `tiny11`) | [Your ISOs](docs/own-iso.md#the-boot-menu) |
| `WINDOWS_MEDIA` | `consumer` | `consumer` (Home, Pro, Education and variants) or `enterprise` (Enterprise, Pro, Education and variants): which Microsoft media to download | [Windows 11](docs/windows-media.md) |
| `WINDOWS_LANG` | `en-us` | Media language | [Windows 11](docs/windows-media.md) |
| `PREFER_ISO_ANSWER_FILE` | `true` | Only for [an ISO of yours](docs/own-iso.md) that carries an answer file of its own. `true`: install with it, as its project intends. `false`: use yours. A project's unchanged stock file that only answers Windows Setup's questions (Tiny11's) is recognised, and yours is used over it either way | [The ISO's own answer file](docs/own-iso.md#the-isos-own-answer-file) |
| `PROVISIONING_PACKAGE` | `false` | `true`: keep a current bulk-enrollment package (`entra-enrollment.ppkg`) in the provisioning folder that joins each device to Entra ID and Intune. One organization only | [Entra enrollment package](docs/enrollment-package.md) |
| `DRIVER_TOOLS` | `false` | `true`: install the hardware makers' lightweight, independent driver tools for the hardware found — OEM driver packs, the Dell/HP/Lenovo business update CLIs, a lean board/vendor tool where none applies, and the Intel/NVIDIA/AMD chip tools. `false`: none; drivers come from Windows Update, which always runs | [Software: drivers](docs/software.md#drivers) |
| `CONSUMER_APPS` | `false` | `true`: also install the PC maker's **companion app** for the brand (Dell SupportAssist, Lenovo Vantage, HP Support Assistant, ASUS Armoury Crate, MSI Center, the NVIDIA App…), for the user to run. Separate from, and composable with, the driver tools; where a companion app covers the same job as a driver tool, the driver tool is skipped in its favour | [Software: drivers](docs/software.md#drivers) |
| `RUNTIMES` | `true` | `true`: install the runtimes their makers still support (Visual C++ 2015+, every supported .NET, .NET Framework 3.5, Java LTS). `false`: no runtimes | [Software: runtimes](docs/software.md#runtimes) |

### Volumes

| Container path | Contents |
|---|---|
| `/config` | Everything the container keeps; allow about 25 GB. On start its files are given to `PUID:PGID` |
| `/config/autoinstall` | Your answer file (`autounattend.xml`), or your Winhance configuration (`.winhance`). See [the answer file](docs/answer-file.md) |
| `/config/schneegans` | The Schneegans generator's current rebuild of your answer file, served in its place (secret). See [Schneegans answer files](docs/answer-file.md#schneegans-answer-files-kept-current) |
| `/config/software` | Your software: `software.txt` and installer files for the first-logon stage. See [your software](docs/software.md#your-software) |
| `/config/provisioning` | Provisioning packages applied at the end of the build: yours, plus `entra-enrollment.ppkg` when `PROVISIONING_PACKAGE=true`. See [provisioning packages](docs/provisioning.md) |
| `/config/iso-images` | Your ISOs, imported: what is served from each, with a fast install image, and the record `imports.json`. See [how an ISO is imported](docs/own-iso.md#how-an-iso-is-imported) |
| `/config/injection` | `intel/`: the Intel storage drivers the container downloads. `custom/`: your own WinPE drivers and `$OEM$` files. See [drivers](docs/drivers.md) |
| `/config/entra` | The enrollment package's stored sign-in (secret) |
| `/config/boot-fallback` | Devices given the fallback boot manager automatically |
| `/config/boot-direct` | Devices given the boot manager without the WDS start, after it stalled on them. See [Faster WinPE download](docs/boot-managers.md#faster-winpe-download) |
| `/config/windows` | The Windows files the container downloads (`boot.wim`, `install.wim`, boot files) |
| `/config/serve` | What is served (rebuilt as needed): `tftp/`, the `share/`, and the service settings |
| `/iso` | Optional, read-only is fine: your ISOs, each an entry in the boot menu. See [your ISOs](docs/own-iso.md) |

### Ports

On the container's own IP: 67, 4011 and 69/udp (proxy DHCP, TFTP) and 445/tcp (SMB).

### Updates

The running container checks at start, or daily with `AUTO_UPDATE_SCHEDULE`, and replaces something only when a newer one exists. Your next builds get it as soon as it's fetched. A check covers each feature you use:

| Feature | In use while | Kept up to date from |
|---|---|---|
| Windows | `DOWNLOAD_WINDOWS=true` (the default) | Microsoft's Windows Update catalog |
| Intel drivers | Always | Intel's downloads |
| Schneegans answer file | One is in `/config/autoinstall` | The Schneegans generator, from your selections |
| Winhance | A `.winhance` file, or an answer file Winhance made, is in `/config/autoinstall` | Winhance's releases and the .NET SDK |
| ISO imports | ISOs in `/iso` | Your ISOs; the list of Tiny11's stock answer files |

Each check ends with one log line saying, for each feature, whether it was current, changed, built or failed. `AUTO_UPDATE=false` turns updates off for all of them at once: what is there is kept (the log says `kept`), and only what is missing, or made from files of yours that changed, is built. A new ISO, a changed Winhance configuration or a new answer file is still used. The enrollment package's token is renewed either way, so enrollment keeps working. The container's own tools (Samba, dnsmasq and the other Ubuntu packages) are part of the image. It is rebuilt weekly on the newest Ubuntu LTS with their latest security fixes, and published to `ghcr.io` only after its tests pass: the proxy DHCP answers, the TFTP downloads and the log's account of a network boot.

Each published image is also tagged with its date and commit, for example `ghcr.io/trelfer/wimguardium:2026.12.18-436ce84` ([all tags](https://github.com/Trelfer/wimguardium/pkgs/container/wimguardium)). If a new image misbehaves, run the previous tag in place of `latest` until a fixed one is out, and [open an issue](https://github.com/Trelfer/wimguardium/issues) naming both tags.

## Best practices

- **A baseline, then your management tools.** WIMguardium is meant to establish your baseline: what every device needs before its first user signs in, such as your RMM or security agent, installed once from the [software folder](docs/software.md#your-software). Apps that differ by department, customer or user, and keeping everything patched, belong in your management tools:
  - **One organization: Entra and Intune.** Turn on the [Entra enrollment package](docs/enrollment-package.md) so each device joins Entra ID and Intune during the build, then let Intune's dynamic groups (by department, location or device type) target apps, policies, Wi-Fi, BitLocker and your RMM agent.
  - **Several organizations: ImmyBot.** Leave the enrollment package off (it belongs to one tenant) and put your ImmyBot provisioning package in the [provisioning folder](docs/provisioning.md). ImmyBot takes over from the baseline with each customer's own deployments, including joining each customer's Entra tenant. See [ImmyBot](docs/immybot.md).
- **Prefer winget, Store IDs and links over files.** They install the current release at every build; a dropped file stays at the version you put there. Use files only for what has no public source, such as line-of-business apps.
- **Deploy each thing from one place.** If Intune, ImmyBot or your RMM already deploys Microsoft 365 Apps or the manufacturer's driver tools, leave them out of the build (`DRIVER_TOOLS=false` for driver tools).
- **Set the primary user once a device is handed out.** Bulk-enrolled devices start without one, so Intune treats them as shared. In Intune, [change the primary user](https://learn.microsoft.com/en-us/intune/device-management/inventory-and-status/find-primary-user) to the person who uses the device. That turns on Company Portal self-service and user-targeted assignments, and makes that person the device's owner in Entra in place of the `package_` account. Leave truly shared devices without one.
- **Clean up old package accounts.** With the enrollment package on, each 90-day token leaves a `package_<id>` account in Entra. A scheduled runbook can delete the expired ones; devices already joined aren't affected. See [Clean up old package accounts](docs/enrollment-package.md#clean-up-old-package-accounts).
- **Keep the container on a build network.** Any device that can network-boot from it can read the share (see [Security](#security)).
- **Leave `AUTO_INSTALL` off.** With the default, `false`, nothing installs unless someone at the device chooses it, which is the recommended way to run WIMguardium. See below for when `true` is appropriate.

### Before turning on AUTO_INSTALL

`AUTO_INSTALL=true` makes the build fully zero-touch: a device that network-boots installs Windows straight away, erasing its disk, with nobody confirming. It's off by default because that is a real risk on any network where other devices can network-boot. It exists for experienced setups. Turn it on only when all of these hold:

1. **An isolated build network.** A dedicated VLAN or switch port that only machines meant to be rebuilt can reach. Nothing else on it may network-boot: not users' PCs, not servers, not a device that falls back to network boot when its disk fails.
2. **A tested deployment.** You've built devices end to end with `AUTO_INSTALL=false` and checked the result: the right disk is chosen, the answer file, drivers, software and enrollment work.
3. **The right image.** With several images in the menu, `AUTO_INSTALL=true` installs `PREFERRED_ISO` (default: the downloaded Windows) on every device. Set it deliberately.
4. **Network boot isn't first in the build machines' boot order.** Devices boot from the network once, from the firmware's one-time boot menu, so a rebuilt device restarts into Windows and not into another install.

## Security

- The share is **read-only**, for one user (`pxe`) with a random password generated on first start (`/config/.smb-password`). WinPE carries that password, so **any device that can network-boot from the container can read the share**: the answer file (with your local admin password), your software folder and your provisioning packages (an enrollment token, or an RMM's install key). Devices delete each package once it's applied. That's the same exposure as any network install server. Keep the container on a build network, and remember the enrollment token's 90-day life.
- The share answers only the container's own subnet (the one proxy DHCP reaches), speaks SMB 3 only and requires signing; no guest or anonymous access.
- Nothing is served beyond the install: no web UI, no other shares.
- **Unattended installs are off by default.** With `AUTO_INSTALL=true` any device that network-boots on the container's network has its disk erased without anyone confirming. That's a known and accepted risk of the setting, which is why the default is `false` and enabling it is a deliberate choice. See [Before turning on AUTO_INSTALL](#before-turning-on-auto_install).
- **Capabilities.** Drop all and add back `NET_BIND_SERVICE` (the ports above), and `SETUID`, `SETGID`, `CHOWN` and `KILL` so the container can run its parts as their own users and stop them. That's less than Docker gives an ordinary container. Not privileged; `no-new-privileges` is set, and the root filesystem is read-only (in-memory folders hold the little that changes at run time). The proxy DHCP answers come from a small responder of this project's own (`wimguardium-proxydhcp`) on plain UDP sockets, so it needs no network-administration rights (`NET_ADMIN`, `NET_RAW`); dnsmasq only does TFTP.
- **Least privilege inside the container.** Only a small supervisor and Samba (which switches to the share's user per connection) run as root. Everything that downloads, unpacks or writes `/config` runs as `PUID:PGID`, and so does the log watcher. The proxy DHCP responder and dnsmasq bind their ports and then run as `nobody`.

## Troubleshooting

- **The device doesn't network-boot.** Is the container on the same network segment? With `PXE_LOG=full` the log shows every proxy DHCP answer and TFTP transfer; no `[proxydhcp]` line at all means the device's broadcasts don't reach the container. Only 64-bit UEFI devices are answered; others are logged once (*not a 64-bit UEFI device (legacy BIOS)*).
- **"Access Denied" or the device skips network boot:** see [Boot managers and Secure Boot certificates](docs/boot-managers.md).
- **"Could not reach the install share"** in WinPE: WinPE has no driver for the network adapter (common with USB and dock adapters). See [Extra WinPE drivers](docs/drivers.md#extra-winpe-drivers).
- **The install itself:** `X:\Windows\Panther` in WinPE; on the built device, `C:\Windows\Panther\setupact.log` and the logs in `C:\ProgramData\Build`.

## Credits

Built on [dnsmasq](https://thekelleys.org.uk/dnsmasq/doc.html) (TFTP), [Samba](https://www.samba.org), [wimlib](https://wimlib.net), [hivex](https://libguestfs.org/hivex.3.html) and [osslsigncode](https://github.com/mtrojnar/osslsigncode), all as unmodified Ubuntu packages.

The first-logon stage uses these projects at build time (none of their code is in this repository or the image; credit for the work goes to them):
- [OSD PowerShell module](https://github.com/OSDeploy/OSD) (the engine behind OSDCloud), David Segura / Recast Software and contributors, GPL-3.0: Dell and HP support checks, HP Image Assistant, OEM driver packs.
- [LSUClient](https://github.com/jantari/LSUClient), jantari, MIT: Lenovo updates.
- [Get-MSStoreInstaller](https://www.powershellgallery.com/packages/Get-MSStoreInstaller), MIT: Microsoft Store download links.
- [OEMScout](https://github.com/consigcody94/OEMScout), consigcody94, MIT: the approach for the vendor support checks.

A Winhance configuration or answer file is made into the served answer file through [Winhance](https://github.com/memstechtips/Winhance), Marco du Plessis, [PolyForm Shield 1.0.0](https://github.com/memstechtips/Winhance/blob/main/LICENSE): the container downloads its release source and builds its generator when you use one. None of Winhance is in this repository or the image.

The logo ([brand files and guide](brand/)): feather icon made by [Lorc](https://lorcblog.blogspot.com), [game-icons.net](https://game-icons.net/1x1/lorc/feather.html), [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/), modified; shield from [Lucide](https://lucide.dev), ISC, modified; letters from [Noto Sans](https://notofonts.github.io), SIL Open Font License 1.1.

## License

MIT (see [LICENSE](LICENSE)) for this project's own scripts. dnsmasq, Samba, wimlib and the other tools in the image are unmodified Ubuntu packages under their own licenses.
