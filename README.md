<p align="center">
  <img src="assets/Drive-Icons-Setter.png" alt="Drive Icons Setter icon" width="128">
</p>

# Drive Icons Setter

Put your own icons (and names) on your drives in File Explorer.

![Version](https://img.shields.io/badge/version-v1.02-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Drive-Icons-Setter)

## ✨ Features

Drive Icons Setter is a PowerShell/WPF tool that puts your own icon on any drive in File Explorer (This PC, the side panel and Open/Save boxes).

- **Every drive in one list**, with its icon, name, type and free space, plus letters you've set up for drives that aren't plugged in.
- **Any picture becomes a proper icon**: PNG, JPG, BMP, GIF or TIFF, fitted into a square without stretching, see-through parts kept, saved in every size Windows uses (16 to 256 pixels). Or use an .ico file.
- **Pick a Windows icon**: browse the drive, disc and device icons that come with Windows, or the icons in any program or icon library.
- **Name in File Explorer**: show Photos instead of New Volume, without renaming the drive itself.
- **Everyone on this PC or just me**: Windows' usual all-users place (asks for admin once per change), or just for you with no admin at all. Icons you set up before, by hand or with another program, are shown with where they come from.
- **Letters for USB drives**: set up an icon for a letter before the drive is plugged in.
- **Use Windows' own icon** puts a drive back as it was. **Restart Explorer** if an old icon sticks.
- **Light or dark**: Light, Dark or the same as Windows.

## 🖼️ Screenshots

![Drive Icons Setter, light look](docs/screenshots/main-window.png)

![Drive Icons Setter, dark look](docs/screenshots/dark.png)

![Picking a Windows icon](docs/screenshots/pick-icon.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- Admin rights only if you set icons for everyone on the PC (Windows asks each time).

## 📦 Installation

1. Download `Drive-Icons-Setter-v1.02.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Drive Icons Setter.cmd** in the unzipped folder. It makes a **Drive Icons Setter** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Drive Icons Setter.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Drive Icons Setter v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Drive Icons Setter.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Drive Icons Setter (the shortcut, the Start menu, or **Drive Icons Setter.cmd**).
2. Pick a drive on the left.
3. Press **Choose a picture or icon file...** or **Pick a Windows icon...** File Explorer windows you open now show the new icon.
4. Type a name under **Name in File Explorer** and press **Save name** (empty it and save to go back to the drive's own name).
5. **Use Windows' own icon** takes your icon off again. **F5** looks for drives again; **F1** opens Help.

## ⚙️ Configuration

At the bottom of the window: **Icons are for** (**Everyone on this PC**, Windows' usual way, which asks for admin once per change, or **Just me**, which needs no admin) and **Look**.

**Where settings live:** `%APPDATA%\Drive Icons Setter\` holds `settings.json` (the look and who icons are for), the `Icons` folder for Just me icons, and a log. Everyone on this PC icons are kept in `%ProgramData%\Drive Icons Setter\Icons`, where every account can read them. Nothing is ever kept inside the repo or the `Builds\` folder.

**Where Windows reads them:** `HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\DriveIcons\<letter>` (everyone) and `HKEY_CURRENT_USER\Software\Classes\Applications\Explorer.exe\Drives\<letter>` (just me), each with `DefaultIcon` and `DefaultLabel`. Icons go with the drive letter, so any drive that gets that letter shows the icon. Nothing is sent anywhere.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
