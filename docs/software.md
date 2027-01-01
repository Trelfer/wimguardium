# Software at first logon

[← WIMguardium](../README.md)

A freshly installed Windows reaches the sign-in screen with only its inbox drivers and none of the runtimes or software your apps need. The first-logon software stage closes that gap during the build, in this order: **drivers**, then **runtimes**, then **your software**, then newer versions of everything [winget](https://learn.microsoft.com/en-us/windows/package-manager/winget/) knows. Everything is installed for all users. After the build's final restart, [update rounds](#update-rounds) bring Windows, drivers and firmware fully up to date.

The stage sets up a **baseline**: what every device needs before its first user signs in. Full post-install deployment (per-department apps, settings, ongoing updates) isn't this project's main job. The software folder can carry it, but your management tools do it better; see [Best practices](../README.md#best-practices).

## Drivers

Audio, cameras (and so Windows Hello), graphics, and sometimes touchpad or newer Wi-Fi otherwise arrive later, once Windows Update or your management tools catch up. The build starts from the manufacturer's full driver set, and the [update rounds](#update-rounds) build on it with the manufacturer's update tool and Windows Update.

| Variable | Default | Meaning |
|---|---|---|
| `DRIVER_TOOLS` | `false` | `true`: install the hardware makers' lightweight, independent driver tools for the hardware found — the model's **OEM driver pack**, the **business update CLI** where it supports the model (Dell Command Update, HP Image Assistant, Lenovo), a lean **board/vendor tool** where no business CLI applies, and the **chip makers' tools** (Intel Driver & Support Assistant, the NVIDIA display driver, AMD Software). `false`: none, so drivers come from Windows Update |
| `CONSUMER_APPS` | `false` | `true`: install the PC maker's **companion app** for the brand, for the user to run — see [Vendor companion apps](#vendor-companion-apps). Separate from, and composable with, `DRIVER_TOOLS` |

**During the build:**
1. **OEM driver pack**: every driver the manufacturer publishes for the model, in one download (Dell, HP, Lenovo, Microsoft Surface, Panasonic). Manufacturers publish packs mostly for their business models; for others the log says there is none, and the update rounds supply the drivers.
2. **Business tool**, decided by each vendor's own support check, installed now and run by the update rounds:

   | Make | Support check | Tool |
   |---|---|---|
   | Dell, Alienware | system SKU in Dell's update catalog | Dell Command Update (winget); usage data off |
   | HP | HP Image Assistant reference file for the board | HP Image Assistant |
   | Lenovo | per-model update catalog (consumer models have one too) | [LSUClient](https://github.com/jantari/LSUClient) installs Lenovo's updates, BIOS included. Think models also get Lenovo System Update (winget) for later updates |
3. **Board/vendor tool**, only where no business CLI supports the model: a lightweight, independent updater — **GIGABYTE @BIOS**, **MSI Live Update** (desktop boards), **ASUS DriverHub**, **Fujitsu DeskUpdate**, **Samsung Update**. Each comes from the maker's own signed download. They can't update unattended, so WIMguardium only installs them and the log flags that **manual review or triggering may be needed**. MSI Live Update is a desktop-only tool, so it's skipped on all-in-ones and laptops; MSI's own one-time driver component arrives separately through Windows Update on MSI hardware, which the update rounds install.
4. **Chip vendor tools** for the Intel, NVIDIA or AMD hardware present. They may replace an OEM driver with the chip maker's newer one. For **Intel** and **AMD** this is the maker's own tool (Intel Driver & Support Assistant; AMD Software, from AMD's current download). For **NVIDIA** it's the current **display driver**, installed silently and **driver-only** — no GeForce Experience, no NVIDIA App, no overlay — using [`ZenitH-AT/nvidia-update`](https://github.com/ZenitH-AT/nvidia-update) (MIT), a PowerShell script downloaded on the device, run once and deleted. It finds the right driver through NVIDIA's own lookup service and extracts it with 7-Zip; when 7-Zip isn't already present one is installed for the run and removed again afterwards. NVIDIA ships one driver on two release tracks — **Game Ready** (frequent, game-focused) and **Studio** (less frequent, validated against creative apps); at equal version they're the same driver, so WIMguardium installs the Game Ready track. If you want the Studio track, set `CONSUMER_APPS=true` for the **NVIDIA App**, which installs the driver instead (the gating below) and lets the user switch tracks.

   **When a companion app overlaps a driver tool.** With `CONSUMER_APPS=true`, a board/vendor or chip tool whose job the brand's companion app already covers is **skipped in its favour**, so the two don't both install: **ASUS DriverHub** gives way to **ASUS Armoury Crate**, **MSI Live Update** to **MSI Center**, and the **NVIDIA display driver** to the **NVIDIA App**. The business update CLIs (Dell/HP/Lenovo) are never skipped — they update unattended, which the companion apps don't.

**Where tools come from**, tried in this order for each tool:
1. **winget** (community repository; installed for all users). Editions without App Installer (Windows' package for winget), such as LTSC, get winget installed with [Microsoft's documented steps](https://learn.microsoft.com/windows/package-manager/winget/#install-winget-on-windows-sandbox) (the `Microsoft.WinGet.Client` module's `Repair-WinGetPackageManager`). If that fails too, every item goes straight to its other sources.
2. **Microsoft Store**:
   - Installer-based Store apps run their current installer from the Store's own manifest.
   - MSIX apps are downloaded straight from Microsoft's Store delivery service and **provisioned for all users**. The service's download links are signed and expire, so when one stops partway (a slow connection can outlive it), the stage asks the Store for fresh links and continues from where it stopped, up to 4 tries.
   - rg-adguard is the fallback for the download links.
3. A **vendor page** read at build time for the current download link (AMD).
4. A **fixed vendor link**, only as a last resort.
5. A **script from another project** — downloaded, run once, then deleted (the NVIDIA display driver, above).

Downloads outside winget and the Store are checked for a valid signature from the expected publisher before they run. The full list, with every package ID and match rule, is [`wimguardium-software.json`](../wimguardium/software/wimguardium-software.json); pull requests for more vendors are welcome.

### Vendor companion apps

`DRIVER_TOOLS` is about **drivers and firmware**. The PC and component makers also ship a **companion app** — Dell SupportAssist, Lenovo Vantage, HP Support Assistant, MyASUS, ASUS Armoury Crate, MSI Center, Razer Synapse, Acer Care Center, dynabook Support Utility, the NVIDIA App. That's a different thing: a user-facing hub for support, warranty, RGB and fan control, driver settings and the like. Set **`CONSUMER_APPS=true`** to install the one that matches the brand, for the user to run. It's separate from `DRIVER_TOOLS` and composes with it — you can have the lean driver tools, the companion app, both, or neither. Where a companion app covers the same job as a driver tool, the driver tool is skipped in its favour (see the gating note under step 4 above).

## Update rounds

From the build's final restart on, a startup task keeps updating the device until nothing is left. **Give a new device time at the sign-in screen, plugged in and online, before you hand it over.** Each round:

1. runs the **manufacturer's business tool**: drivers, BIOS and firmware;
2. installs **everything Microsoft Update offers**, one update at a time, searching again until nothing new turns up: security and quality updates, drivers, updates for other Microsoft products, and the **optional** ones (optional drivers and preview updates). Feature updates are left out, because the build already installs the current release;
3. **restarts** if something needs it, or if an update failed for the first time, and starts the next round.

- **It never restarts on someone.** It restarts only while nobody is signed in, after waiting up to 30 minutes for Windows Installer or Intune to finish an install. If someone is signed in, it continues the next time the device is turned on or restarted.
- **It always ends**: when nothing is left, when the same updates fail twice in a row, or after 6 rounds. It then starts the Microsoft Store's app updates, lists any device still without a working driver, and removes itself. Windows Update carries on as usual from there.
- **BitLocker** is paused until the next start before BIOS and firmware updates, so a device that's already encrypted doesn't ask for its recovery key.
- **Your policies apply.** Updates that Intune or Group Policy defers aren't offered.
- **Log:** `C:\ProgramData\Build\Updates.log`, with the result of every update.

## Windows license

Setup can install Windows Pro on a device that was sold with Windows Home, but the license in its firmware only covers Home. The device then runs unlicensed, and Windows takes a while to say so.

The build checks right away and asks Microsoft to activate. If Windows still isn't activated, the build log says so (`NOT ACTIVATED`), including when the firmware's license is for Home, and **Windows' own "Activation needed" notification is shown at every sign-in** — the same notice Windows raises on its own, with a button to the activation settings. Windows normally shows it only hours after a device first goes unactivated and then just once; the build re-triggers Windows' activation check at each sign-in so the notice appears promptly and keeps appearing. The device also re-checks at every startup, and the notice stops for good once Windows is activated.

## Runtimes

The foundation most software expects, so its installers don't stop to fetch prerequisites or fail without them.

| Variable | Default | Meaning |
|---|---|---|
| `RUNTIMES` | `true` | `true`: install the runtimes their makers still support. `false`: no runtimes |

| | installed with `RUNTIMES=true` |
|---|---|
| Visual C++ | 2015 and later (x64, x86; ARM64 on ARM devices) |
| .NET | every release Microsoft still supports (today 10 and 11): Desktop Runtime x64 and x86, ASP.NET Core Runtime |
| .NET Framework | 3.5 (includes 2.0 and 3.0; 4.8.1 is built into Windows 11) |
| Java | Eclipse Temurin JRE for every LTS release Adoptium ships (today 8, 11, 17, 21, 25) |

- **Supported only.** WIMguardium installs the versions their makers still support — not out-of-support runtimes (old Visual C++ years, retired .NET releases, DirectX 9). A modern Windows 11 fleet rarely needs those; where a specific legacy app does, deliver that prerequisite from your management layer (NinjaOne, Intune or similar) to the machines that need it, rather than to every build.
- **Never stale.** The .NET releases come from Microsoft's own release catalog and the Java releases from Adoptium's, both read at build time, so a new .NET or Java LTS is picked up without a container update.
- **Sources.** winget first. The fallbacks are Microsoft's version-agnostic links (Visual C++), Microsoft's .NET catalog links (SHA-512 checked; also the only source for the x86 Desktop Runtime) and Adoptium's latest-installer link (Java). .NET Framework 3.5 is a Windows feature whose files come from Windows Update.
- **Java on the PATH.** Each Temurin JRE installs side by side; the log shows which `java` the PATH finds.
- **Keep them patched.** The JREs and .NET need ongoing updates; the update rounds and your management layer carry that on.

## Your software

`/config/software` is where you add anything the stage doesn't cover. On first start the container creates `software.txt` there with commented examples. It installs nothing until you uncomment or add a line (a `#` at the start of a line or after a space begins a comment):

```
winget:7zip.7zip                               # winget package: the current version every build
winget:Vendor.App | /S                         # ...with your own installer switches
store:9WZDNCRFJ3PZ                             # Microsoft Store product ID (Company Portal)
https://example.com/download/latest/agent.msi  # download link (must carry a valid signature)
https://example.com/download/latest/setup.exe | /S
LineOfBusinessApp.msi | PROPERTY=value         # a file in this folder: sets its order and switches
VendorAgent.ps1                                # a script in this folder (see below)
office:Configuration.xml                       # Microsoft 365 Apps / Office (see below)
```

- **Dropped installers.** Any `.msi`, `.exe`, `.msix` or `.appx` in the folder installs too, after the listed lines, in name order (prefix names with `01-`, `02-` to set it). A `.mst` with the same name as an `.msi` is applied to it.
- **Scripts.** A `.ps1`, `.bat` or `.cmd` in the folder runs the same way, as written, so a vendor's install script can be saved unchanged (PowerShell runs it with `-ExecutionPolicy Bypass`). Arguments go after `|`. Exit code 0 counts as success.
- **Silent switches.** MSI installs silently by itself. For an EXE, the switches are detected from the installer technology: WiX Burn, Inno Setup, NSIS, InstallShield and Advanced Installer. Give them after `|` for anything else; unrecognised EXEs are skipped with a note in the log. Squirrel installers install for one user only, so they're skipped.
- **Safety.** Every installer gets 30 minutes. One that waits on a hidden prompt is stopped so the build carries on. Downloads must carry a valid digital signature. Files you drop in the folder install even if unsigned, with a warning in the log, and scripts run as they are.
- **Prefer winget and links over files.** They fetch the current version at build time, while a dropped file is frozen at whatever you put there. The folder is served from the install share, so large installers are fine.
- **Microsoft 365 Apps / Office.** Put a configuration file in the folder: one exported from Microsoft's [Office Customization Tool](https://config.office.com/deploymentsettings), or any file whose root element is `<Configuration>`. It installs with the dropped files (name order), or name it in the list as `office:<file>.xml` to choose when. At first logon the stage downloads the current [Office Deployment Tool](https://learn.microsoft.com/en-us/microsoft-365-apps/deploy/overview-office-deployment-tool) from Microsoft's Office CDN, checks that Microsoft signed it, and runs `setup.exe /configure` with your file, unchanged. What the file can set (source, channel, apps, languages) is in Microsoft's [configuration options](https://learn.microsoft.com/en-us/microsoft-365-apps/deploy/office-deployment-tool-configuration-options). Allow up to 2 hours. When setup fails, the build log shows its exit code and its own logs are kept in `C:\ProgramData\Build\Office`. The container log warns when a file would show Office setup's window (set the installation display to **Off**), doesn't accept the license terms for users, or installs from a path devices must reach.
- **Ninite** isn't supported directly. The free version is licensed for home use only and waits for a click when it finishes. A Ninite Pro installer works as a dropped file with `| /silent .`, and nearly everything Ninite offers is also on winget.

## How the stage works

- **Where it runs.** The container serves `wimguardium-software.ps1`, its catalog and your software folder with the install (they land in `C:\Windows\Setup\Scripts` and `C:\Windows\Setup\Software`). It also inserts a call to the script as the **first** of the served answer file's FirstLogon commands. So it finishes before your own first-logon steps, such as the final restart. Your file is never changed.
- **Then the hand-off.** The stage's last step applies your [provisioning packages](provisioning.md), so the tools they hand over to take over from a finished baseline.
- **Requirements.** An answer file with FirstLogon commands. Schneegans files have them, and with auto-logon they run unattended. Without them the stage doesn't run.
- **Never fails a build, never restarts mid-way.** Every step logs and moves on. Without internet only the installers in your software folder run; the update rounds follow once there is a connection.
- **winget upgrades leave Microsoft 365 Apps alone.** Office updates itself, and winget's package would reinstall it without your configuration file.
- **Time.** Installing the OSD module takes about 3 minutes, and a driver pack about 5–20. `RUNTIMES=true` installs the supported Visual C++, .NET, .NET Framework 3.5 and Java LTS runtimes; .NET Framework 3.5 alone takes about 15 minutes.
- **Always the latest.** Nothing is pinned: every build downloads the current release of each tool, runtime and app on the device.

**Tested so far** (in a VM, every setting on): the firmware install block, the update rounds (an optional preview update, the restarts, and the clean-up at the end), the license check and its sign-in notice (Windows' own activation notification, re-triggered at sign-in), winget upgrades, the unknown-make path, a winget install for all users (Intel Driver & Support Assistant) and a Store app provisioned for all users (Samsung Update), every supported runtime (Visual C++ 2015+, .NET 10 and 11 including 32-bit and ASP.NET Core, .NET Framework 3.5, Java 8 to 25), and each kind of software-list entry (winget, Store, a signed MSI link, a dropped NSIS EXE, an Office configuration file). The driver packs, the Dell, HP and Lenovo paths, the other board/vendor and chip tools (including the NVIDIA display driver, which needs NVIDIA hardware to confirm it installs driver-only), and the vendor-page download (AMD) still need real hardware; this section will say so as each one is confirmed.

Log: `C:\ProgramData\Build\Software.log` on the built device (each MSI also writes a `msi-<name>.log` there, a driver pack `DriverPack.log`, and the NVIDIA driver tool `Nvidia.log`). Progress also shows in the console window during the auto-logon.

