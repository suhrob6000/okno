# Okno

Windows 11, Ubuntu and Debian on your Apple silicon Mac: in a window or full screen, with Windows apps side by side with your Mac apps.
Free and open source.

[Русский](README.md) · **English**

![Windows apps next to Mac apps in Coherence](docs/images/coherence.png)

## Installation

1. Download the DMG from [Releases](../../releases) and drag Okno to Applications.
2. Open Okno. macOS says it can't verify the app: click Done.
3. Open System Settings → Privacy & Security, scroll down and click Open Anyway.
   Okno isn't notarized by Apple: that requires a paid developer signature.
4. Click Install a System, choose Windows 11, Ubuntu or Debian, and click Download and Install.

![Choosing a system and language for a new machine](docs/images/create-en.png)

**Windows.** Okno downloads about 4.5 GB from Microsoft's servers, builds the installation image and starts Windows Setup. After you first sign in, it installs the drivers and restarts Windows once. You can choose the edition and set a password in advance; by default, Windows creates a local account with no password; you can add a Microsoft account later in Windows Settings. You need your own Windows licence.

**Ubuntu and Debian.** Okno downloads a current image (about 4 GB and 0.8 GB) and starts the regular installer. Afterwards, run this once in a Linux terminal:

```sh
sudo mount -L OKNO /mnt && sudo sh /mnt/setup.sh
```

Your Mac folders then appear in `~/Mac`, and the shared clipboard starts working.

**Other systems.** You can use your own ARM64 ISO image that boots with UEFI. You can try Android this way too, but it has no official ready-made image for virtual machines, and we haven't tested it in Okno.

Okno resumes interrupted downloads where they stopped and verifies the publisher's checksum.

### Requirements

- A Mac with Apple silicon (M1 or later) and macOS 14 or later. So far tested only on macOS 27, on a Mac mini M4.
- 8 GB of memory, preferably 16.
- About 50 GB of disk space for Windows, about 25 GB for Linux.

## Features

| | Windows 11 | Ubuntu, Debian |
| --- | --- | --- |
| Download from the publisher | yes | yes |
| 3D on the Mac's GPU | Direct3D 11; on macOS 26 also Vulkan and OpenGL 3.3 | OpenGL |
| Mac folders | drive Z: | `~/Mac` |
| Shared clipboard | text, formatted tables, images, files | text, images |
| Snapshots, backups, port forwarding | yes | yes |
| Coherence, printing, notifications, automatic pause | yes | no |

- **Coherence.** Every Windows app gets its own Mac window, and the Start menu moves to the Dock. Windows can sit on any of your Mac’s displays and maximize within the one they are on.
- **Keyboard shortcuts** from any app: ⌃⌥⌘W shows or hides Windows, ⌃⌥⌘P pauses it, ⌃⌥⌘1–3 open your pinned apps. Change them in Okno’s settings (⌘,).
- **Windows documents in Mac apps.** A spreadsheet from Windows opens in, say, Excel on the Mac, and when you press ⌘S your changes go back to the original file. If that file has changed in the meantime, Okno saves your changes next to it. You choose which app opens spreadsheets, documents, PDFs and links in the machine's settings.
- **Feels native.** Windows follows the light or dark appearance and the keyboard language of your Mac.
- **Everything included.** The Windows drivers and folder sharing are built in. You don't need Homebrew.
- **Import** existing Windows machines from Parallels, VMware, VirtualBox and Hyper-V. The original disk is only read.
- **Windows on your network** as a separate computer, if you need it.
- **Control centre** in the menu bar: load, frames, agent, folders, and quick access to Windows apps.

  <img src="docs/images/center.png" width="340" alt="Okno control centre in the menu bar">

- **Programs first.** The main window lists Windows programs even while Windows is off: one click turns it on and opens the one you need.
- **Backups** to an external disk or a network folder, on a schedule and without stopping Windows. A restored machine appears next to the current one.
- **Start with your Mac.** Windows turns on by itself and opens the programs you chose, without the desktop.
- **macOS commands.** Open a program, pause, take a snapshot or back up from Shortcuts, Spotlight and Siri.
- **Pinch to zoom** on the trackpad in programs where Ctrl with the mouse wheel zooms.
- **Resource profiles.** The automatic one adjusts cores and memory for the next start based on load and on how much memory the Mac has free. If the Mac runs low on memory, Okno offers to pause Windows or shut it down.
- **After a crash.** If the engine fails, Okno saves a log and restarts the machine once on its own.
- **Clean system.** Right after installing Windows, Okno takes a snapshot you can return to.
- **Diagnostic report** for bug reports, without names, folders or passwords.
- **Tools** for the Mac: screen captures and other small helpers, in the spirit of Toolbox.
- **Updates from within Okno.** The app checks GitHub releases once a day; you can turn this off. It installs a new version only when you agree and your machines are shut down.
- **Two languages.** The interface is in Russian if your macOS is, and in English otherwise.

![The Ubuntu desktop in an Okno window](docs/images/ubuntu.png)

## Good to know

- The app is young. Keep copies of important data.
- Known issue: with 3D on, an Explorer window very rarely opens without its address bar and buttons. Open it again.
- The 3D driver for Windows is experimental. If the picture breaks, turn off "3D acceleration with Metal" in the machine's settings.
- Vulkan and OpenGL in Windows are not complete: there is no OpenGL 4 and no geometry shaders. Tested with FreeCAD, PrusaSlicer, Godot and a few games. [Details](docs/graphics.md) (in Russian).
- Apps for regular PCs (x64) run through the emulator built into Windows. Games with anti-cheat and apps with their own x64 drivers won't start. Some recent 32-bit apps crash in the emulator itself: use the 64-bit version.
- In Coherence, the covered part of a window is refreshed about every 10 seconds, so Mission Control may lag slightly.
- Multiple displays have only been tested on one screen split into two imaginary halves. If something looks wrong, turn off Coherence on all displays in the machine's settings.
- Some Windows 11 24H2 images lack the Print to PDF driver. In that case Mac Printer appears after a Windows update.
- After you update Okno, macOS may ask about folder and microphone access again: the app has no permanent developer signature.
- Versions up to and including 0.7.3 can't update themselves. Replace Okno in Applications by hand; your machines and settings are kept.

## Building from source

You need Xcode and tools from Homebrew: `brew install meson ninja llvm libclc spirv-tools spirv-llvm-translator`. The script downloads the engine from the official [UTM](https://github.com/utmapp/UTM) and [viogpu-wddm](https://github.com/utmapp/viogpu-wddm) releases and builds Samba, wimlib, `render-server` and OpenGL for Windows (Mesa) from source. Checksums are verified. The first build takes 15–30 minutes, not counting downloads.

```sh
sh build.sh        # Okno.app next to the script
sh make-dmg.sh     # the installer, in dist/
OKNO_ENGINE3D="$PWD/Engine/3d" swift test
sh check-strings.sh   # finds untranslated strings
```

`Sources/Okno` is the app. `Sources/OknoCore` starts QEMU and holds the protocols, the Windows agent and the Linux script (`Guest`). `Engine` has the launcher and the network helper, `drivers` the virtio-win drivers, and `Localization` the translations. Source strings are in Russian and serve as the keys.

## Licence

Okno's code is under the [MIT licence](LICENSE). Builds include QEMU and other programs under their own licences: [THIRD-PARTY.md](THIRD-PARTY.md).
Okno isn't affiliated with Microsoft, Canonical, Debian, Parallels or UTM. Thanks to the UTM team: without their work on 3D, this app wouldn't exist.
