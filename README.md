# Windows Defaults

A single PowerShell script (`defaults.ps1`) that presents a GUI to configure a fresh Windows 11 installation — setting sensible defaults and applying system hardening.

## What it does

The script detects whether it is running during OOBE (Out-of-Box Experience) or on an already-provisioned system and adjusts behavior accordingly. It orchestrates four third-party tools:

| Tool | Purpose | When |
|---|---|---|
| [ChrisTitusTech/bypassnro](https://github.com/ChrisTitusTech/bypassnro) | Skip the OOBE Microsoft account requirement | OOBE only |
| [aaronparker/defaults](https://github.com/aaronparker/defaults) | Apply Windows baseline defaults (profile, apps, OS config) | Always |
| [HotCakeX/Harden-Windows-Security](https://github.com/HotCakeX/Harden-Windows-Security) | Apply intent-based system hardening via the Microsoft Store app | After OOBE only |
| [ChrisTitusTech/winutil](https://github.com/ChrisTitusTech/winutil) | Tweaks, debloating, and optimizations — opens in a separate window | After OOBE only |

## Requirements

- Windows 11 (build 22000 or later)
- PowerShell 5.1 or later
- Run as **Administrator**

## Usage

```powershell
.\defaults.ps1
```

A GUI will open. Configure the sections you want, then click **Run**.

## GUI sections

### OOBE Bypass *(only visible during OOBE)*

Runs `christitustech/bypassnro` to skip the OOBE entirely — Microsoft account requirement, Cortana setup, and all other prompts. Language, region, and keyboard layout selections made before the bypass are preserved.

### Windows Defaults

Downloads and runs the latest release of [aaronparker/defaults](https://github.com/aaronparker/defaults).

- **Language** — locale tag passed to the installer (e.g. `en-AU`, `en-US`)
- **Time Zone** — system time zone, pre-populated with your current zone

If the package is already installed (detected via its uninstall registry key) this step is skipped.

### Hardening Intent *(only visible after OOBE)*

Installs [Harden Windows Security](https://apps.microsoft.com/detail/9p7ggfl7dx57) from the Microsoft Store (if not already present) and applies the selected intent profile.

| Intent | Description |
|---|---|
| Gaming | Performance-focused; keeps essential protections without impacting gameplay |
| School | Compatible with learning apps; avoids heavy enterprise controls |
| Business | Strong protections for work data and accounts; balanced for productivity |

### Windows Utility *(only visible after OOBE)*

Launches [Chris Titus Tech's Windows Utility](https://github.com/ChrisTitusTech/winutil) in a **separate PowerShell window**, so tweaks can be applied while the language pack installs in the background.

```powershell
irm "https://christitus.com/win" | iex
```

This section is hidden during OOBE since the utility requires a fully provisioned Windows environment to function correctly.

