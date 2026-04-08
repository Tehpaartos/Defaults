#Requires -Version 5.1

<#
.SYNOPSIS
    Runs OOBE bypass, Windows defaults, and system hardening via a desktop GUI.

.DESCRIPTION
    Presents a GUI to select Language, TimeZone, and HardeningIntent, then runs:
      christitustech-bypassnro         - NRO bypass for local account creation in OOBE
      aaronparker-defaults             - aaronparker/defaults Windows baseline
      hotcakex-harden-windows-security - Harden System Security hardening

.EXAMPLE
    iex (irm defaults.tehpaartos.com)
#>

# ── Prerequisites ───────────────────────────────────────────────────────────────

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "`nERROR: This script requires administrator privileges" -ForegroundColor Red
    Write-Host "Please run PowerShell as Administrator and try again" -ForegroundColor Yellow
    exit 1
}

# Windows 11 is required; aaronparker/defaults targets Win11 and HSS is Win11-only.
if ([System.Environment]::OSVersion.Version.Build -lt 22000) {
    Write-Host "`nERROR: This script requires Windows 11 (build 22000 or later)" -ForegroundColor Red
    exit 1
}

# ── Functions ───────────────────────────────────────────────────────────────────

function Test-IsOobeComplete {
    # Calls the undocumented kernel32 OOBEComplete API to detect whether OOBE has
    # finished. Returns $true when the system is past OOBE, $false while inside it.
    # Reference: https://oofhours.com/2023/09/15/detecting-when-you-are-in-oobe/
    $TypeDef = @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace Api {
    public class Kernel32 {
        [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
        public static extern int OOBEComplete(ref int bIsOOBEComplete);
    }
}
"@
    Add-Type -TypeDefinition $TypeDef -Language "CSharp"
    $IsOOBEComplete = $false
    [Void][Api.Kernel32]::OOBEComplete([ref] $IsOOBEComplete)
    return [System.Boolean]$IsOOBEComplete
}

function Invoke-NroBypass {
    # Downloads and runs the ChrisTitusTech bypassnro script, which restarts OOBE
    # without the Microsoft account requirement. This function exits the script
    # immediately after running the bypass because the system will reboot/restart
    # OOBE and the current session is no longer relevant.
    Invoke-WebRequest -Uri "https://christitus.com/bypass" -OutFile "$env:TEMP\skip.cmd" -UseBasicParsing
    & "$env:TEMP\skip.cmd"
    exit 0
}

function Install-WindowsDefaults {
    param(
        [Parameter(Mandatory)] [string]$Language,
        [Parameter(Mandatory)] [string]$TimeZone
    )

    # Skip if already installed — detected via the uninstall registry key that
    # aaronparker/defaults writes during installation.
    $uninstallKey     = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{f38de27b-799e-4c30-8a01-bfdedc622944}"
    $installedVersion = Get-ItemProperty -Path $uninstallKey -Name "DisplayVersion" -ErrorAction "SilentlyContinue"
    if ($installedVersion) {
        Write-Output "Windows defaults already installed (version $($installedVersion.DisplayVersion)), skipping"
        return
    }

    Write-Output "Fetching latest release info from aaronparker/defaults"
    $ReleaseInfo = Invoke-RestMethod -Uri "https://api.github.com/repos/aaronparker/defaults/releases/latest" -UseBasicParsing -ErrorAction "Stop"

    # Find the first zip asset in the release — the installer is distributed as a
    # single zip archive containing Install-Defaults.ps1 and supporting files.
    $DownloadUrl = ($ReleaseInfo.assets | Where-Object { $_.name -like "*.zip" } | Select-Object -First 1).browser_download_url
    if (-not $DownloadUrl) { throw "No zip asset found in the latest release of aaronparker/defaults" }

    # Extract alongside the script file (or $PWD if running from a pipe/IEX context
    # where $PSScriptRoot is empty).
    $scriptRoot      = if ($PSScriptRoot) { $PSScriptRoot } else { $PWD.Path }
    $destinationPath = Join-Path $scriptRoot "defaults"
    $zipFile         = Join-Path $env:TEMP "defaults.zip"

    Write-Output "Downloading: $DownloadUrl"
    Invoke-WebRequest -Uri $DownloadUrl -OutFile $zipFile -UseBasicParsing -ErrorAction "Stop"

    Write-Output "Extracting to: $destinationPath"
    New-Item -Path $destinationPath -ItemType "Directory" -Force | Out-Null
    Expand-Archive -Path $zipFile -DestinationPath $destinationPath -Force -ErrorAction "Stop"
    Remove-Item -Path $zipFile -Force -ErrorAction "SilentlyContinue"

    $InstallScript = Get-ChildItem -Path $destinationPath -Filter "Install-Defaults.ps1" -Recurse -ErrorAction "SilentlyContinue" | Select-Object -First 1
    if (-not $InstallScript) { throw "Install-Defaults.ps1 not found in $destinationPath" }

    # Use Push/Pop-Location so the working directory is restored after the child
    # script runs. Without this, all subsequent code in this session runs from
    # inside the extracted zip directory.
    Set-ExecutionPolicy -Scope "Process" -ExecutionPolicy "Bypass" -Force
    Push-Location -Path $InstallScript.DirectoryName
    try {
        & $InstallScript.FullName -Language $Language -InstallLanguagePack -TimeZone $TimeZone
    } finally {
        Pop-Location
    }
    Write-Output "Windows defaults installation completed successfully"
}

function Remove-UnsafeAppPackages {
    # Removes all provisioned AppX packages whose PackageFamilyName is not in the
    # safe list or matched by a wildcard entry. Packages on the safe list represent
    # inbox apps considered useful to keep (productivity tools, codecs, Store
    # infrastructure). Everything else is treated as bloatware and removed.
    $safeList = @(
        "Microsoft.MicrosoftStickyNotes_8wekyb3d8bbwe",
        "Microsoft.Paint_8wekyb3d8bbwe",
        "Microsoft.ScreenSketch_8wekyb3d8bbwe",
        "Microsoft.Windows.Photos_8wekyb3d8bbwe",
        "Microsoft.WindowsAlarms_8wekyb3d8bbwe",
        "Microsoft.WindowsCalculator_8wekyb3d8bbwe",
        "Microsoft.WindowsNotepad_8wekyb3d8bbwe",
        "Microsoft.WindowsTerminal_8wekyb3d8bbwe",
        "Microsoft.ZuneMusic_8wekyb3d8bbwe",
        "Microsoft.CompanyPortal_8wekyb3d8bbwe",
        "Microsoft.MicrosoftEdge.Stable_8wekyb3d8bbwe",
        "Microsoft.Edge.GameAssist_8wekyb3d8bbwe",
        "Microsoft.OfficePushNotificationUtility_8wekyb3d8bbwe",
        "Microsoft.Office.ActionsServer_8wekyb3d8bbwe",
        "aimgr_8wekyb3d8bbwe",
        "Microsoft.WindowsStore_8wekyb3d8bbwe",
        "Microsoft.DesktopAppInstaller_8wekyb3d8bbwe",
        "Microsoft.ApplicationCompatibilityEnhancements_8wekyb3d8bbwe",
        "Microsoft.SecHealthUI_8wekyb3d8bbwe",
        "Microsoft.StorePurchaseApp_8wekyb3d8bbwe",
        "Microsoft.StartExperiencesApp_8wekyb3d8bbwe",
        "Microsoft.Wallet_8wekyb3d8bbwe",
        "MicrosoftWindows.CrossDevice_cw5n1h2txyewy",
        "MicrosoftWindows.Client.WebExperience_cw5n1h2txyewy",
        "Microsoft.WidgetsPlatformRuntime_8wekyb3d8bbwe",
        "MicrosoftCorporationII.WinAppRuntime.Singleton_8wekyb3d8bbwe",
        "Microsoft.Winget.Source_8wekyb3d8bbwe",
        "Microsoft.WindowsPackageManagerManifestCreator_8wekyb3d8bbwe",
        "Microsoft.OneDriveSync_8wekyb3d8bbwe",
        "Microsoft.MPEG2VideoExtension_8wekyb3d8bbwe",
        "Microsoft.AV1VideoExtension_8wekyb3d8bbwe",
        "Microsoft.AVCEncoderVideoExtension_8wekyb3d8bbwe",
        "Microsoft.HEIFImageExtension_8wekyb3d8bbwe",
        "Microsoft.HEVCVideoExtension_8wekyb3d8bbwe",
        "Microsoft.RawImageExtension_8wekyb3d8bbwe",
        "Microsoft.VP9VideoExtensions_8wekyb3d8bbwe",
        "Microsoft.WebMediaExtensions_8wekyb3d8bbwe",
        "Microsoft.WebpImageExtension_8wekyb3d8bbwe"
    )
    # Wildcard entries cover versioned package families that don't have a fixed name.
    $safeWildCards = @(
        "MicrosoftCorporationII.WinAppRuntime.Main*",
        "Microsoft.WinAppRuntime.DDLM*",
        "Microsoft.LanguageExperiencePack*",
        "Microsoft.Teams.SlimCoreVdi*"
    )

    Write-Output "Removing built-in apps not in safe list..."
    foreach ($pkg in (Get-AppxPackage -AllUsers)) {
        $name = $pkg.PackageFamilyName
        if ($safeList -contains $name) { continue }
        if ($safeWildCards | Where-Object { $name -like $_ }) { continue }
        try {
            Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction "SilentlyContinue"
            Write-Output "Removed: $($pkg.Name)"
        } catch { Write-Warning "Could not remove $($pkg.Name): $_" }
    }
    Write-Output "App cleanup completed"
}

function Set-SystemHardening {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Development', 'Gaming', 'School', 'Business', 'SpecializedAccessWorkstation', 'PrivilegedAccessWorkstation')]
        [string]$Intent
    )

    # Check whether the Store app is already installed. winget exits non-zero and
    # produces no matching output when the package is absent.
    $installed = winget list --id 9p7ggfl7dx57 --exact --source msstore --accept-source-agreements 2>$null
    if ($LASTEXITCODE -ne 0 -or -not ($installed | Select-String -SimpleMatch '9p7ggfl7dx57')) {
        Write-Output "Installing Harden System Security..."
        winget install --id 9p7ggfl7dx57 --exact --accept-package-agreements --accept-source-agreements --force --source msstore
    } else {
        Write-Output "Harden System Security already installed"
    }

    # winget install does not refresh PATH in the current session. Read the current
    # machine and user PATH values from the registry so HSS.exe is discoverable
    # without requiring a new shell.
    $env:PATH = [System.Environment]::GetEnvironmentVariable("PATH", "Machine") + ";" +
                [System.Environment]::GetEnvironmentVariable("PATH", "User")

    # Give the Store app a moment to finish registering after install before
    # invoking the CLI — the app may not be immediately executable after winget exits.
    Start-Sleep -Seconds 5

    Write-Output "Applying hardening intent: $Intent"
    HSS.exe --cli --intent=$Intent --op=Apply
}

# ── GUI ────────────────────────────────────────────────────────────────────────

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Only the three consumer-friendly intents are exposed in the GUI.
# Development / SpecializedAccessWorkstation / PrivilegedAccessWorkstation are
# accepted by Set-SystemHardening but intentionally omitted here.
$intentDescriptions = [ordered]@{
    'Gaming'   = "Tuned for performance and compatibility with games. Keeps essential protections while avoiding settings that can impact gameplay."
    'School'   = "Suitable for students, keeps compatibility with learning apps, avoids heavy enterprise controls."
    'Business' = "Everyday corporate device with strong protections for work data and accounts. Balanced for productivity with sensible access, logging, and update behavior."
}

# Detect OOBE and calculate layout offsets. In OOBE the bypass group is shown at
# the top, pushing the rest of the controls down by $bypassOffset pixels.
$inOobe       = -not (Test-IsOobeComplete)
$bypassOffset = if ($inOobe) { 118 } else { 0 }

$form = New-Object System.Windows.Forms.Form
$form.Text            = "Windows Defaults Setup"

# Layout measurements — all in pixels, calculated top-to-bottom.
$defaultsTop         = 10 + $bypassOffset
$defaultsGroupHeight = if (-not $inOobe) { 168 } else { 152 }   # shorter without cleanup checkbox
$hardenTop           = $defaultsTop + $defaultsGroupHeight + 8
$hardenHeight        = if (-not $inOobe) { 260 } else { 0 }
$cttTop              = $hardenTop + $hardenHeight
$cttHeight           = if (-not $inOobe) { 110 } else { 0 }
$btnTop              = $cttTop + $cttHeight
$formHeight          = $btnTop + 80

$form.Size            = New-Object System.Drawing.Size(480, $formHeight)
$form.StartPosition   = "CenterScreen"
$form.FormBorderStyle = "FixedDialog"
$form.MaximizeBox     = $false

# Helper: create a plain Label. Pass $w and $h to fix the size (required when text
# wraps); omit both to let AutoSize handle it.
function New-Label($text, $x, $y, $w = 0, $gray = $false, $h = 0) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text     = $text
    $l.Location = New-Object System.Drawing.Point($x, $y)
    if ($w -gt 0) {
        $l.AutoSize = $false
        $l.Size     = New-Object System.Drawing.Size($w, $(if ($h -gt 0) { $h } else { 20 }))
    } else {
        $l.AutoSize = $true
    }
    if ($gray) { $l.ForeColor = [System.Drawing.Color]::DimGray }
    return $l
}

# Helper: create a LinkLabel that opens $url in the default browser when clicked.
# GetNewClosure() is required to capture the correct $url value per-call; without
# it, all handlers would share the last value assigned to $url in the loop.
function New-Link($text, $x, $y, $url) {
    $l = New-Object System.Windows.Forms.LinkLabel
    $l.Text     = $text
    $l.Location = New-Object System.Drawing.Point($x, $y)
    $l.AutoSize = $true
    $l.Add_LinkClicked({ Start-Process $url }.GetNewClosure())
    return $l
}

# ── GroupBox: OOBE Bypass (only shown when in OOBE) ────────────────────────────

$chkBypass = $null
if ($inOobe) {
    $grpBypass = New-Object System.Windows.Forms.GroupBox
    $grpBypass.Text     = "OOBE Bypass"
    $grpBypass.Location = New-Object System.Drawing.Point(10, 10)
    $grpBypass.Size     = New-Object System.Drawing.Size(444, 108)

    $grpBypass.Controls.Add((New-Link "github.com/ChrisTitusTech/bypassnro" 10 18 "https://github.com/ChrisTitusTech/bypassnro"))

    $lblBypassDesc = New-Label "Skips the entire OOBE process including Microsoft account requirement and all setup questions. Language, region, and keyboard layout selection is preserved." 10 38 420 $true 40
    $grpBypass.Controls.Add($lblBypassDesc)

    $chkBypass = New-Object System.Windows.Forms.CheckBox
    $chkBypass.Text     = "Run OOBE bypass"
    $chkBypass.Location = New-Object System.Drawing.Point(10, 82)
    $chkBypass.AutoSize = $true
    $chkBypass.Checked  = $false
    $grpBypass.Controls.Add($chkBypass)

    $form.Controls.Add($grpBypass)
}

# ── GroupBox: Windows Defaults ──────────────────────────────────────────────────

$grpDefaults = New-Object System.Windows.Forms.GroupBox
$grpDefaults.Text     = "Windows Defaults"
$grpDefaults.Location = New-Object System.Drawing.Point(10, $defaultsTop)
$grpDefaults.Size     = New-Object System.Drawing.Size(444, $defaultsGroupHeight)

$grpDefaults.Controls.Add((New-Link "github.com/aaronparker/defaults" 10 18 "https://github.com/aaronparker/defaults"))

$lblDefaultsDesc = New-Label "Applies Windows 11 baseline defaults — profile settings, app removal, and OS configuration. Can be run during OOBE or on an already-provisioned system." 10 38 420 $true 40
$grpDefaults.Controls.Add($lblDefaultsDesc)

$grpDefaults.Controls.Add((New-Label "Language" 10 86))
$cboLanguage = New-Object System.Windows.Forms.ComboBox
$cboLanguage.Location      = New-Object System.Drawing.Point(10, 104)
$cboLanguage.Size          = New-Object System.Drawing.Size(200, 24)
$cboLanguage.DropDownStyle = "DropDown"   # editable — allows typing a custom locale tag
@('en-AU','en-GB','en-US','en-NZ','en-CA','fr-FR','de-DE','es-ES','it-IT','nl-NL') |
    ForEach-Object { $cboLanguage.Items.Add($_) | Out-Null }
$cboLanguage.SelectedIndex = 0
$grpDefaults.Controls.Add($cboLanguage)

$grpDefaults.Controls.Add((New-Label "Time Zone" 225 86))
$cboTimeZone = New-Object System.Windows.Forms.ComboBox
$cboTimeZone.Location      = New-Object System.Drawing.Point(225, 104)
$cboTimeZone.Size          = New-Object System.Drawing.Size(205, 24)
$cboTimeZone.DropDownStyle = "DropDownList"
# Build a display-name → IANA id map so the combo shows friendly names but the
# script passes the correct timezone ID to the installer.
$timeZoneMap = [ordered]@{}
[System.TimeZoneInfo]::GetSystemTimeZones() | ForEach-Object {
    $timeZoneMap[$_.DisplayName] = $_.Id
    $cboTimeZone.Items.Add($_.DisplayName) | Out-Null
}
$cboTimeZone.SelectedItem = [System.TimeZoneInfo]::Local.DisplayName
$grpDefaults.Controls.Add($cboTimeZone)

# Cleanup checkbox and its tooltip are only meaningful post-OOBE; during OOBE the
# provisioned app list hasn't been finalised so removal could strip needed packages.
$chkCleanup = $null
if (-not $inOobe) {
    $chkCleanup          = New-Object System.Windows.Forms.CheckBox
    $chkCleanup.Text     = 'Run app cleanup - removes built-in apps not in the safe list'
    $chkCleanup.Location = New-Object System.Drawing.Point(10, 136)
    $chkCleanup.Size     = New-Object System.Drawing.Size(390, 20)
    $chkCleanup.Checked  = $false
    $grpDefaults.Controls.Add($chkCleanup)

    # "?" badge — hovering shows the full safe-list breakdown via a ToolTip.
    $lblCleanupHelp            = New-Object System.Windows.Forms.Label
    $lblCleanupHelp.Text       = "?"
    $lblCleanupHelp.Location   = New-Object System.Drawing.Point(404, 136)
    $lblCleanupHelp.Size       = New-Object System.Drawing.Size(18, 18)
    $lblCleanupHelp.TextAlign  = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblCleanupHelp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $lblCleanupHelp.ForeColor  = [System.Drawing.Color]::DimGray
    $lblCleanupHelp.Font       = New-Object System.Drawing.Font("Segoe UI", 8.5, [System.Drawing.FontStyle]::Bold)
    $grpDefaults.Controls.Add($lblCleanupHelp)

    $cleanupTip = New-Object System.Windows.Forms.ToolTip
    $cleanupTip.AutoPopDelay = 30000
    $cleanupTip.InitialDelay = 300
    $cleanupTip.ReshowDelay  = 300
    $cleanupTip.ShowAlways   = $true
    $cleanupTipText = ("Apps kept after cleanup:", "",
        "Desktop",
        "  Sticky Notes, Paint, Snipping Tool",
        "  Photos, Clock, Calculator, Notepad",
        "  Terminal, Media Player", "",
        "System and Store",
        "  Microsoft Store, Winget, Edge, OneDrive",
        "  Company Portal, Start Experience, Wallet",
        "  Widgets Platform, WinApp Runtime",
        "  Cross Device, Web Experience", "",
        "Codecs",
        "  MPEG2, AV1, AVC, HEIF, HEVC",
        "  Raw Image, VP9, WebMedia, WebP", "",
        "Wildcard matches",
        "  WinAppRuntime.Main*, DDLM.*",
        "  LanguageExperiencePack*",
        "  Teams.SlimCoreVdi*", "",
        "All other built-in apps are removed.") -join "`n"
    $cleanupTip.SetToolTip($lblCleanupHelp, $cleanupTipText)
}

$form.Controls.Add($grpDefaults)

# ── GroupBox: Hardening Intent (post-OOBE only) ─────────────────────────────────

# Hardening is hidden in OOBE because HSS requires a fully provisioned system and
# the Store app cannot be installed from within OOBE.
$cboIntent = $null
if (-not $inOobe) {
    $grpHarden = New-Object System.Windows.Forms.GroupBox
    $grpHarden.Text     = "Hardening Intent"
    $grpHarden.Location = New-Object System.Drawing.Point(10, $hardenTop)
    $grpHarden.Size     = New-Object System.Drawing.Size(444, 252)

    $grpHarden.Controls.Add((New-Link "github.com/HotCakeX/Harden-Windows-Security" 10 18 "https://github.com/HotCakeX/Harden-Windows-Security/"))

    # RichTextBox used instead of a plain Label so bold/normal formatting can be
    # mixed per-entry without requiring multiple controls.
    $rtbDescs = New-Object System.Windows.Forms.RichTextBox
    $rtbDescs.Location    = New-Object System.Drawing.Point(10, 38)
    $rtbDescs.Size        = New-Object System.Drawing.Size(420, 170)
    $rtbDescs.ReadOnly    = $true
    $rtbDescs.BackColor   = $form.BackColor
    $rtbDescs.BorderStyle = "None"
    $rtbDescs.ScrollBars  = "Vertical"

    $fontBold   = New-Object System.Drawing.Font("Segoe UI", 8.5, [System.Drawing.FontStyle]::Bold)
    $fontNormal = New-Object System.Drawing.Font("Segoe UI", 8.5)

    # Render each intent as a bold title followed by a gray description paragraph.
    # camelCase keys are split on capital letters to produce "Gaming", "School", etc.
    $first = $true
    foreach ($entry in $intentDescriptions.GetEnumerator()) {
        $friendlyName = ($entry.Key -creplace '(?<!^)([A-Z])', ' $1')
        if (-not $first) { $rtbDescs.AppendText("`n") }
        $first = $false
        $rtbDescs.SelectionFont  = $fontBold
        $rtbDescs.SelectionColor = [System.Drawing.Color]::Black
        $rtbDescs.AppendText("$friendlyName`n")
        $rtbDescs.SelectionFont  = $fontNormal
        $rtbDescs.SelectionColor = [System.Drawing.Color]::DimGray
        $rtbDescs.AppendText("$($entry.Value)`n")
    }
    $rtbDescs.SelectionStart = 0
    $rtbDescs.ScrollToCaret()
    $grpHarden.Controls.Add($rtbDescs)

    $cboIntent = New-Object System.Windows.Forms.ComboBox
    $cboIntent.Location      = New-Object System.Drawing.Point(10, 216)
    $cboIntent.Size          = New-Object System.Drawing.Size(420, 24)
    $cboIntent.DropDownStyle = "DropDownList"
    $intentDescriptions.Keys | ForEach-Object { $cboIntent.Items.Add($_) | Out-Null }
    $cboIntent.SelectedItem = "Gaming"
    $grpHarden.Controls.Add($cboIntent)
    $form.Controls.Add($grpHarden)
}

# ── GroupBox: Chris Titus Tech Windows Utility (post-OOBE only) ─────────────────

# winutil requires a fully provisioned Windows environment (WinGet, Store, etc.)
# and is therefore hidden during OOBE.
$chkCtt = $null
if (-not $inOobe) {
    $grpCtt = New-Object System.Windows.Forms.GroupBox
    $grpCtt.Text     = "Windows Utility"
    $grpCtt.Location = New-Object System.Drawing.Point(10, $cttTop)
    $grpCtt.Size     = New-Object System.Drawing.Size(444, 100)

    $grpCtt.Controls.Add((New-Link "github.com/ChrisTitusTech/winutil" 10 18 "https://github.com/ChrisTitusTech/winutil"))

    $lblCttDesc = New-Label "Chris Titus Tech's Windows Utility for tweaks, debloating, and optimizations. Launches in a separate window alongside the rest of setup." 10 36 420 $true 34
    $grpCtt.Controls.Add($lblCttDesc)

    $chkCtt = New-Object System.Windows.Forms.CheckBox
    $chkCtt.Text     = "Launch Windows Utility (opens in a separate window)"
    $chkCtt.Location = New-Object System.Drawing.Point(10, 72)
    $chkCtt.Size     = New-Object System.Drawing.Size(420, 20)
    $chkCtt.Checked  = $false
    $grpCtt.Controls.Add($chkCtt)

    $form.Controls.Add($grpCtt)
}

# ── Run button ──────────────────────────────────────────────────────────────────

$btnRun = New-Object System.Windows.Forms.Button
$btnRun.Text     = "Run"
$btnRun.Size     = New-Object System.Drawing.Size(100, 32)
$btnRun.Location = New-Object System.Drawing.Point(354, $btnTop)
$btnRun.Add_Click({
    $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.Close()
})
$form.AcceptButton = $btnRun   # Enter key triggers Run
$form.Controls.Add($btnRun)

$result = $form.ShowDialog()

if ($result -ne [System.Windows.Forms.DialogResult]::OK) {
    Write-Host "Cancelled." -ForegroundColor Yellow
    exit 0
}

# Resolve the selected timezone display name back to its IANA/Windows id.
$Language = $cboLanguage.Text
$TimeZone = $timeZoneMap[$cboTimeZone.SelectedItem]

# ── Execute ────────────────────────────────────────────────────────────────────

# Always apply Windows defaults first — this is the baseline for everything else.
Install-WindowsDefaults -Language $Language -TimeZone $TimeZone

# Optional: remove inbox bloatware not on the safe list.
if ($chkCleanup -and $chkCleanup.Checked) { Remove-UnsafeAppPackages }

# Hardening always runs post-OOBE (no opt-out by design — intent selection is
# required, but the user controls how aggressive it is via the combo).
if ($cboIntent) { Set-SystemHardening -Intent $cboIntent.SelectedItem }

# NRO bypass runs last in OOBE and immediately exits — the system will restart
# OOBE without the Microsoft account requirement. Baseline defaults are already
# applied at this point so they survive the bypass restart.
if ($chkBypass -and $chkBypass.Checked) { Invoke-NroBypass }

# winutil is launched in a new window so it can run in parallel while the language
# pack install (triggered by Install-WindowsDefaults) continues in the background.
if ($chkCtt -and $chkCtt.Checked) {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm 'https://christitus.com/win' | iex`""
}
