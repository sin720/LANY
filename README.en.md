<p align="center">
  <img src="docs/images/icon.png" width="128" alt="LANY icon">
</p>

<h1 align="center">LANY</h1>

<p align="center">
  See which AI tools are on your Mac, which ones you still use, and which have left only data behind. Then decide what stays.
</p>

<p align="center">
  macOS 14 or later · Apple silicon and Intel · English and Chinese interface · GPL-3.0
</p>

<p align="center">
  <a href="https://github.com/sin720/LANY/releases/latest/download/LANY.zip"><b>Download LANY</b></a> · <a href="#install">How to install</a>
</p>

<p align="center">
  <a href="README.md">中文</a> · English
</p>

![All Tools: sorted by size, with idle, leftover and discontinued tools marked](docs/images/en/overview.png)

AI tools are quick to install and easy to forget: a browser you tried once, a model you downloaded and never ran again, gigabytes of data from an app you already deleted. LANY puts them all in one list. It shows how much space each one takes, when you last used it and whether it starts on its own, and it can help you uninstall it cleanly.

- **Scanning is read-only.** LANY never goes online, never runs the tools it scans and never reads your chats.
- **Nothing changes unless you say so.** Only turning autostart off or on, cleaning up and putting things back change your system, and you start each of them. LANY also asks you to confirm before it turns autostart off or uninstalls anything.
- **You can change your mind.** Removed items go to the Trash and can be put back until you empty it. The exception is programs uninstalled with Homebrew or npm.

> The screenshots use sample data. They do not show how much space these tools really take.

## Contents

- [Install](#install)
- [Features](#features)
- [What each status means](#what-each-status-means)
- [Command line](#command-line)
- [Privacy and local records](#privacy-and-local-records)
- [Known limitations](#known-limitations)
- [Contributing](#contributing)
- [Credits and license](#credits-and-license)

## Install

**[Download LANY.zip](https://github.com/sin720/LANY/releases/latest/download/LANY.zip)** (latest version, for Apple silicon and Intel, requires macOS 14 or later)

1. Unzip it and drag LANY to your Applications folder.
2. Open LANY. macOS blocks it and says it could not verify that LANY is free of malware. Click Done, not Move to Trash.
3. Open System Settings › Privacy & Security, scroll down to Security, click Open Anyway in the line about LANY, then confirm.

macOS blocks LANY because the download is not notarized by Apple yet, not because the file is broken. You only need to do this once for each version you download. If you prefer Terminal, one command replaces steps 2 and 3:

```bash
xattr -dr com.apple.quarantine /Applications/LANY.app
```

To update, quit LANY, download it again, replace the copy in Applications and allow it once more. After an update, macOS may ask you again for permissions you already gave, such as App Management. All versions are on the [releases page](https://github.com/sin720/LANY/releases).

### Build it yourself

If you would rather not use the download, you can build LANY yourself. Install Xcode first, then run this in the project folder:

```bash
./scripts/install.sh
```

This builds LANY and puts it in your Applications folder. Run the same command to update, and quit LANY first.

An app built this way is only for your own Mac. If you send it to someone else, macOS will block it. To build without installing, run `./scripts/build-app.sh` and look in `dist/`.

A copy you build and a copy you download have different app identifiers, so macOS treats them as two apps with separate settings and permissions. Install one or the other.

LANY follows your Mac’s language. If Chinese (Simplified or Traditional) is your first language in System Settings, it opens in Simplified Chinese. Otherwise it opens in English. To switch, press ⌘, and choose a language at the top of the window. LANY remembers your choice.

**Font:** The interface uses OPPO Sans. It comes with the app, so there is nothing to install, and LANY does not add it to your system fonts.

## Features

### All your tools in one list

LANY scans when you open it. It finds apps, command-line tools and local models, and lists the status, last use, disk space, current memory and autostart items of each. Use the sidebar to filter by Idle, Leftovers, Running or type of tool, or search by name or use.

The rule library covers more than 50 tools for coding, chat, browsing, voice, images and video, translation, local models and automation. Apps that look like AI tools but are not in the library yet are listed separately under Not in Library.

### Suggestions

![Suggestions: grouped by reason, with the evidence for each](docs/images/en/advice.png)

Start here. Suggestions come in four groups, and each one shows the evidence behind it:

| Reason | Meaning |
|---|---|
| Discontinued | The maker shut it down or replaced it. A link to the source is included |
| Leftovers | The app or command is gone, but its data is still here |
| Not Used Lately | Not opened for longer than the limit you set, and not running |
| Old Versions | Old files left behind by updates. Removing them does not affect the version you use |

Choose Keep and LANY stops suggesting that tool unless something changes. Suggestions rely only on facts that can be checked, and nobody can pay for a recommendation. If it is unclear whether you still use a tool, LANY makes no suggestion.

### Compare similar tools

![Compare: tools with a similar use side by side](docs/images/en/compare.png)

See tools with a similar use side by side, with their last use, memory and disk space. Doing the same job is not a reason to uninstall something, so this page shows the facts and leaves the choice to you.

### Tool details

![Details: discontinued notice, usage and installation](docs/images/en/details.png)

Select a tool to see why it has its status, how it was installed, its version, what takes up space, any old versions and its autostart items. You can show each location in Finder. Folders shared by several tools are listed separately and are not counted in the size.

### Uninstall and clean up

![Uninstall preview: every path and its size](docs/images/en/uninstall.png)

Before anything happens, LANY lists every path and its size. Only the items you check are removed, and personal data is unchecked by default.

| Item | Default | What happens |
|---|---|---|
| Programs, command links, old versions, caches | Checked | Moved to the Trash |
| Programs installed with Homebrew or npm | Checked | Uninstalled with their own commands. **Can't be put back** |
| Background services and login items | Checked | Stopped and removed |
| Chats, sign-ins, settings, models | Unchecked | Moved to the Trash if you check them |
| Folders other tools still use | Locked | Left alone |
| Items that need administrator rights | Locked | You remove them yourself in Finder |

- You can't uninstall a tool while it is running. LANY asks it to quit normally and never forces it.
- Every file is checked again just before it is removed. If it changed after the preview, it is skipped.
- If the program itself can't be uninstalled, everything else is kept and any autostart that was turned off is turned back on.
- macOS may block you the first time you uninstall another developer's app. Allow LANY in System Settings › Privacy & Security › App Management.

### Cleanup log

![Cleanup Log: view items and put them back](docs/images/en/history.png)

Every cleanup is logged. Until you empty the Trash, you can put things back where they were. If something new is in that place, it is not overwritten. The disk space is only freed once you empty the Trash.

Programs uninstalled with Homebrew or npm skip the Trash, so they appear in the log without a Put Back button.

### Autostart

![Autostart: view items and turn them off](docs/images/en/autostart.png)

This page lists everything that opens at login or runs in the background. Turning an item off does not uninstall the app, and you can turn it back on at any time.

| Type | Turning it off | Turning it back on |
|---|---|---|
| Background service | Disabled and stopped with `launchctl`. Its configuration file is not changed | Enabled and loaded again |
| Traditional login item | Removed from the login items list, after saving what is needed to restore it | Added back to the list |
| Login item registered by the app itself | macOS does not let other apps turn it off, so LANY takes you to System Settings | Done in System Settings |
| System background service | Needs administrator rights, so LANY takes you to System Settings | Done in System Settings |

- Login items are not checked by default. When you turn this on, macOS asks for your permission.
- After each change, LANY reads the system state again. If the change did not take effect, it tells you so.
- Some apps add themselves back the next time you open them.

### Dark mode and Chinese

| Dark | 中文 |
|---|---|
| ![Dark mode](docs/images/en/dark.png) | ![Chinese interface](docs/images/advice.png) |

The main window is a stack of four pages: Tools, Suggestions, Autostart and Cleanup Log. A page that is not open shows only the top strip of its header. Click the strip to open it, or press ⌘1 to ⌘4.

Drag the edges of the header, sidebar and details pane to resize them.

### Settings

<img src="docs/images/en/settings.png" width="500" alt="Settings: language, colors, theme, idle limit, login items and permissions">

Change the language, the colors (light or dark) and the theme (the colors of the four page headers: Tonal, Muted or Bold), set how long a tool can go unused before it counts as idle (30, 60, 90 or 180 days), choose whether to check login items, and bring back suggestions for tools you chose to keep. Changes apply right away.

| Shortcut | Action |
|---|---|
| ⌘F | Search |
| ⌘R | Scan again |
| ⌘1 to ⌘4 | Go to Tools, Suggestions, Autostart or Cleanup Log |
| ⌃⌘S | Show or hide the sidebar on the Tools page |
| ⌘, | Open Settings |

## What each status means

| Status | Meaning |
|---|---|
| Active | System records show you opened it recently |
| Idle | It has a usage record but has not been opened for longer than your limit, is not running, and its data has not changed recently |
| Unknown | The system has no record, or the evidence conflicts |
| Leftover | The app or command was not found, but its data is still here |
| Shared | A model folder used by several tools |

When LANY can't tell, it says Unknown. It never guesses that a tool is idle.

## Command line

The command-line tool is called `keepsome`. It only shows information: it can't turn off autostart or uninstall anything. Output is in Chinese by default, so add `--lang en` for English.

```bash
swift build -c release
.build/release/keepsome scan --lang en                      # list all tools
.build/release/keepsome advise --lang en                    # suggestions and comparisons
.build/release/keepsome preview "ChatGPT Atlas" --lang en   # what uninstalling would remove, without doing it
```

| Option | Works with | What it does |
|---|---|---|
| `--idle-days 90` | `scan`, `advise` | Changes the idle limit. The default is 60 days |
| `--login-items` | `scan` | Also checks login items. macOS may ask for access to System Events |
| `--json` | `scan` | Prints JSON, with your home folder shown as `~` |
| `--lang en` | All commands | Shows English instead of Chinese |

## Privacy and local records

A scan only reads information about apps and files, such as names, versions, sizes and dates. Nothing is uploaded, and there is no analytics code.

To be able to put things back, LANY keeps two files in `~/Library/Application Support/KeepSome/`:

| File | Contents | If you delete it |
|---|---|---|
| `cleanup-history.json` | The cleanup log | You can't put things back from LANY, but they are still in the Trash |
| `autostart.json` | The state of autostart items before you turned them off | You can't restore login items from LANY, but you can add them again in System Settings |

LANY used to be called KeepSome (去留 in Chinese). The command-line tool, the code modules and this folder keep the old name, so existing settings, permissions and records still work.

## Known limitations

- macOS does not record when command-line tools are used, so tools that only have a command-line version show as Unknown.
- LANY does not read other apps' sandbox folders. Those apps may look smaller than they are and may leave data behind after you uninstall them.
- For command-line tools that run through Node or another interpreter, memory is not counted and LANY can't tell whether they are running. Quit them yourself before uninstalling.
- Tools installed with uv, pipx, bun, pnpm or Volta have to be uninstalled with those commands.
- An app on an external drive that is not connected may be mistaken for leftovers.
- Only traditional login items are found. Background items that some apps register through the newer macOS interface are not visible to LANY.

## Contributing

| Location | Contents |
|---|---|
| `Sources/KeepSomeCore` | Scanning, suggestions, autostart and cleanup |
| `Sources/KeepSomeApp` | The app's interface |
| `Sources/keepsome` | The command-line tool |
| `scripts` | Packaging, installation, release and icon scripts |

### Tests

```bash
swift test
```

Tests that touch the real system are skipped by default. The command below temporarily adds background services, login items and test files, and removes them when it finishes:

```bash
KEEPSOME_SYSTEM_TESTS=1 swift test --filter SystemTests
```

### Adding rules

Rules are in `Sources/KeepSomeCore/Resources/rules.json`. If a name contains Chinese, add `nameEn`. Notes about discontinued tools also need `noteEn`. Interface text is written in both languages with `L("中文", "English")`. Before you submit a change, run:

```bash
.build/release/keepsome rules check Sources/KeepSomeCore/Resources/rules.json
```

- Identifiers must come from public information or a real installation. Set `source` to a URL or `local-install`.
- If two tools share a folder, list it in `sharedWith` for both.
- Use `retirement` only when the maker has shut down, merged or replaced a tool, and always include a link to the source.

## Credits and license

LANY is licensed under [GPL-3.0](LICENSE).

The locations of old command-line tool versions, and the approach of skipping versions that are running and keeping newer ones that were downloaded early, are based on [Mole](https://github.com/tw93/Mole) (GPL-3.0). This project is not affiliated with Mole.

Most app identifiers and data folders come from public [Homebrew](https://formulae.brew.sh) data.

The interface typeface is OPPO Sans 4.0. It is copyrighted by Guangdong OPPO Mobile Telecommunications Corp., Ltd. and included with LANY under its license agreement. GPL-3.0 covers the code only, not the font file. The agreement and details are in [Assets/Fonts](Assets/Fonts/README.md).

Product names and icons belong to their respective owners. LANY is not affiliated with them.
