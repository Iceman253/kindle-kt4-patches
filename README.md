# kindle-kt4-patches

Patches for a **jailbroken Kindle 10th generation (2019, "KT4")** on **firmware 5.18.1.1.1**: a cleaner home
screen, usage metrics off, a dark mode fix, an optional privacy patch for the Java framework, and a Kindle-style
home screen plugin for KOReader. One installer script runs on the Kindle and asks about each feature.

> [!IMPORTANT]
> **This project is entirely AI-written.** All code, patches, the installer and this README were written by
> Claude (Anthropic's AI). It has been thoroughly tested on the maintainer's own Kindle: a Kindle 10th
> generation (2019, KT4) on firmware 5.18.1.1.1. It has not been tested on any other model or firmware. See
> [What was tested](#what-was-tested).

> [!NOTE]
> **The home-screen patches build on [KPP_Patch](https://github.com/KindleModding/KPP_Patch)** by Sighery and
> notmarek (KindleModding, MIT license). Its four patches remove the "register your Kindle" pop-up, the store
> button, the "collection not synced" pop-up and the Home page ads, and they are applied unchanged in every
> home-screen variant. Its fork of [hbctool](https://github.com/Sighery/hbctool) (originally by bongtrop) reads and
> writes the home app's Hermes bytecode. The additions here (Library start, hidden bottom bar, wider search bar)
> are written on top of their work. Thank you!

> [!WARNING]
> **The Kindle has to be jailbroken**, with a root shell (kterm, or SSH such as USBNetLite).
> The installer only runs on firmware 5.18.1.1.1. It refuses to change any file that isn't the exact stock
> 5.18.1.1.1 file, and it backs up every file before changing it. Still, this changes system files: use it at
> your own risk.

## Install with the app (no terminal needed)

The **KT4 Patches** app lists every change as a Yes / No switch with an explanation, and has a **Build** button.

1. Download `kt4-patches-app-1.1.5.zip` from [Releases](../../releases).
2. Unzip it onto the Kindle's USB storage (the folder that has `documents` in it). That adds
   `documents/KT4 Patches.sh` and the folder `documents/kt4patches`.
3. On the Kindle, open the Library and tap **KT4 Patches**. (Your jailbreak runs `.sh` items in the Library as
   root; the Universal Hotfix sets this up.)
4. Each page starts at what is installed now. Your choice is the **white** button with a check mark, in light and
   dark mode. Tap the other one to change it. Then tap **Build**. The Build page always has a Build button: with nothing
   changed, **Build anyway** re-applies your current settings with the latest version.
   The first page has a quick choice: **Pick the recommended settings** on a stock Kindle, or **Undo everything
   (back to stock)** once something from KT4 Patches is installed. The button turns white when picked; tap it
   again to go back. It shows what will change,
   then:
   1. gets the latest installer from this repository's latest release (over Wi-Fi; without Wi-Fi it uses the copy
      inside the app),
   2. saves the full backup (below), and stops without changing anything if there isn't room for it,
   3. applies your choices, showing the log as it goes,
   4. restarts the Kindle if one of the changes needs it.

How the app works: the Library item runs as root. It starts a tiny local server (busybox `tcpsvd`, listening on
`127.0.0.1` only) and makes a random secret for that session that only the app's own folder holds. The app page
asks that server for the current settings and sends it the Yes/No answers. The server accepts nothing else: no
free-form commands, every value is checked against a fixed list, and it stops after 2 hours. The work itself is the
same installer as below, run with `--apply`.

## Install from a terminal

1. Download `kt4-patches-1.1.5.sh` from [Releases](../../releases).
2. Copy it to the Kindle's USB storage, next to the `documents` folder (that is `/mnt/us` on the Kindle).
3. Open a root shell on the Kindle (kterm, or SSH) and run:
   ```sh
   sh /mnt/us/kt4-patches-1.1.5.sh
   ```
4. Answer the questions. Press Enter to take the answer in capitals.

Other ways to run it:

| Command | What it does |
|---|---|
| `sh kt4-patches-1.1.5.sh --status` | Shows what is installed. Changes nothing. |
| `sh kt4-patches-1.1.5.sh --defaults` | No questions; takes the recommended answers. |
| `sh kt4-patches-1.1.5.sh --remove-all` | Puts every file it changed back to stock. |
| `sh kt4-patches-1.1.5.sh --state` | The current settings as `key=value` lines (used by the app). |
| `sh kt4-patches-1.1.5.sh --apply KEY=y\|n ...` | No questions; the given answers (used by the app). Keys: `home bar library store metrics framework trim goodreads audible dark koplugin konight koboot kofix nobackup`, and for the ⋮ menu (`y` = hide the item): `menu_lists menu_goodreads menu_kids menu_browser menu_household menu_settings menu_legal menu_collection`. A key left out gets the same answer as pressing Enter at that question: for something not installed yet that is usually the recommended answer, not "leave as it is". To keep a setting, give its current value (`--state` lists them); the app always sends every key. `kofix` is `y` unless given as `n`. |

Before it changes anything, the script saves every file it may touch to
`/mnt/us/kt4-patches-backups/before-DATE.tar.gz` (the last 5 are kept). If the USB storage doesn't have enough
free space, it warns you and asks whether to continue without that backup.

Run the script again at any time to change your answers. Features you turn off are put back to stock. A log goes
to `kt4-patches.log` on the USB storage, and the stock files are kept in `/var/local/kt4-patches/backup`.

## What it asks

| Question | Default | What it changes |
|---|---|---|
| **Patch the home screen?** No ads, no "register your Kindle" or "collection not synced" pop-ups. | Yes | The home app (`KPPMainApp.js.hbc`). |
| … Hide the bottom Home/Library bar? | Yes | The Library gets the full height. Without the bar there is no way back from the Home page, so this also makes the Kindle open the Library (the next question is skipped). |
| … Open the Library instead of the Home page? | Yes | Only asked if you keep the bottom bar. The Library opens at start and with the Home button. |
| … Remove the store button? | Yes | The "Search Kindle" bar widens into its space. |
| … Hide items from the ⋮ menu? | No (all shown) | One question per item of the menu behind the ⋮ button at the top right of Home and the Library: Your Lists, Goodreads, Amazon Kids, Web Browser, Household Sharing, Settings, Legal, Create a Collection. Only the menu entry goes; the feature itself isn't changed. In the app this is its own page, with a checkbox per item (ticked = shown). See [The ⋮ menu](#the--menu). |
| **Turn off usage metrics?** | Yes | Stops the metrics/diagnostics daemons (fastmetrics, logmgr, acedropboxd, minervad, minervaproxy, minerva_service), blocks their servers in `/etc/hosts`, and patches `libmetrics.so` so the ~30 programs that use it skip building reports. A small stand-in answers for minervad; without it `cmd` crashes after every Wi-Fi reconnect. |
| **Allow Goodreads?** | Yes | No = block `kca.amazon.com`, the server the Goodreads features use (Want to Read shelf, ratings). |
| **Allow Audible?** | Yes | No = block Audible's own servers and CDN in `/etc/hosts`. With the framework patch, its offer pages on Amazon's shared servers are also blocked by URL; a hostname block there would also stop book downloads. |
| **Dark mode?** | Your current setting | Yes = dark mode (white text on black) on, and kept on after a restart. This model has no "night" screen waveforms, so Yes also installs the fix that makes dark mode use the normal ones (`liblab126IGL.so`). No = light mode, and that library goes back to stock. If the fix was just installed, dark mode comes on after the restart. |
| **Patch the Java framework?** (advanced) | No | Adds a few classes to the framework (`kaf.jar`, loaded through a bind mount; the file on the root filesystem is untouched). Its metrics calls do nothing, and the `X-ADP-LTO` (time-zone) header is sent as 0. Also adds an optional block list and request log. If the framework fails to start twice in a row with it, the stock framework is used automatically. |
| … Also turn off 6 framework services? | No | Prime Reading/Read Now offers, upsell, cloud messaging, software version reporting, UI test bridge. Skip this if you use Kindle Unlimited or Prime Reading. |
| **KOReader Kindle-style home screen?** (only if KOReader is installed) | No | Installs `kindlehome.koplugin`: a cover grid with a scroll bar and a search bar for the current folder. It can be switched back to KOReader's classic view from its menu. |
| **KOReader: follow its own Night mode?** (only with KOReader) | Yes | Installs the KOReader user patch `2-kt4p-nightmode.lua`. On this model, KOReader's Night mode and the Kindle's dark mode use the same hardware switch, so KOReader could come up dark (or light) just because of the Kindle's setting. With the patch, KOReader always starts in its own Night mode choice and hands the Kindle back its own dark/light mode when it closes. |
| **Start straight into KOReader?** (only with KOReader) | No | Yes = the Kindle boots directly into KOReader: Amazon's Java framework is skipped at boot (the firmware's own `DONT_START_FRAMEWORK` switch). Exiting KOReader opens the stock interface, and the next restart goes to KOReader again. Holding the power button in KOReader shows a Power dialog (Restart / Screen off), and a small stand-in lets the power button and sleep work without the framework. **Because none of Amazon's interface is loaded, getting to it (exiting KOReader) is slow: about a minute, as it starts from scratch.** If KOReader is missing or crashes 3 times in a row, the stock interface starts. No = the stock Kindle interface. It won't install over another KOReader autostart (such as the KOReader-on-boot extension). |

Before the Goodreads and Audible questions, the installer shows what is already stripped from their connections,
based on your other answers. With usage metrics off, no usage reports are built or sent. With the framework patch,
the framework's own metrics calls do nothing and the time-zone header goes out as 0. Allowing Goodreads or Audible
opens only their own connections, which sign in with your Amazon account as they need to. It doesn't open a way in
for other Amazon traffic.

The questions come in this order: home screen, metrics, framework, Goodreads/Audible, dark mode, KOReader (plugin,
Night mode, start-up).

Some changes take effect after a restart; the script offers to restart at the end.

### Always installed with KOReader: two fixes

These aren't questions. When KOReader is installed, every run installs two KOReader user patches. Only
`--remove-all` (or **Undo everything** in the app, which sends `kofix=n`) takes them out again:

- `1-kt4p-koreader-sh.lua`: started from KUAL over the stock interface, KOReader's `koreader.sh` freezes the window
  manager. On this firmware the home app needs it, hangs, and the Kindle shows "Application Error". The patch changes
  `koreader.sh` to freeze the home app instead, and hides Amazon's screensaver while KOReader runs. The installer
  applies it right away, and KOReader re-applies it after every KOReader update, which replaces `koreader.sh`.
  Removing it puts the original `koreader.sh` text back.
- `2-kt4p-privacy.lua`: KOReader's SSH server always runs key-only. The "Login without password (DANGEROUS)"
  switch is forced off and removed from its menu. If the Screen lock PIN plugin is installed, its weekly update check
  is turned off; you can still check from its menu. To use KOReader's SSH, put your public key in
  `koreader/settings/SSH/authorized_keys`.

### Automatic repair: web-app functions

This one isn't a question, and on a stock Kindle it does nothing. Some tools that blank Amazon host names also rename
the Kindle web-app namespace names `http://kindle.amazon.com/apis` and `http://kindle.amazon.com/ns/...` to
`kindle.xx.invalid`, inside the web-app engine (`mesquite` and three of its libraries) and in the apps' manifests.
The engine then gives every web app that uses the normal names (KindleForge, the KT4 Patches app, ...) none of its
`kindle.*` functions. KindleForge shows "JS Not Working!".

If the installer finds these renamed names, it puts them back. It changes only `kindle.xx.invalid/apis` and
`kindle.xx.invalid/ns/`, which keeps the files the same size. It then switches the renamed manifests in
`/var/local/mesquite` to match. These names are identifiers that nothing ever connects to, so no traffic changes.
The originals go to `/var/local/kt4-patches/backup/webapp`. `--status` shows the result on its "Web-app functions"
line.

### Framework patch: block list and request log

- `/var/local/kt4-patches/framework/kafnet.block`: URL substrings the framework may not open, one per line.
- `touch /var/local/kt4-patches/framework/kafnet.debug`: from then on every framework request is written to
  `kafnet.log` in the same folder. **The log contains sign-in tokens**: never share it, and delete it and
  `kafnet.debug` when you are done.
- To switch the patch off by hand: `touch /var/local/kt4-patches/framework/disabled`, then restart.

### The ⋮ menu

The ⋮ menu's items come from Amazon's native code; the home app gives each one a tap handler before showing them.
The home-screen patch changes that step so it can also drop items, by their internal id (`customYourLists`,
`goodreads`, `freetime` = Amazon Kids, `browser`, `settings`, `legal`,
`com.amazon.library.actions.create_collection`). Household Sharing's id (`familySharing`) isn't stored in the home
app, so it is recognised as the only menu id that is 13 characters long and starts with "f" (true on 5.18.1.1.1).
Every home-screen layout ships with this filter and all items shown. Hiding or showing an item writes one or two
bytes at a position listed in `home/menu.map`, so any combination works without a separate build. The menu only
needs "Patch the home screen" on Yes. Hiding Settings doesn't lock you out: All Settings is also in the pull-down at
the top of the screen.

## What was tested

All on the maintainer's Kindle 10th generation (2019, KT4), firmware 5.18.1.1.1, jailbroken, on 2026-11-30.

- **Home screen:** every layout was rebuilt on the Kindle by its own Lua from the stock file, checked against the
  expected checksum, loaded, and screenshotted. The app started every time, and each option showed exactly its
  change.
- **Installer, full run** (answers typed in, as a user would). The results:
  - home screen patched (Library, no bottom bar, no store button);
  - the 6 metrics daemons stopped and disabled, the minervad stand-in running, `libmetrics` patched;
  - framework patch installed with the service trim;
  - Goodreads and Audible blocked (`/etc/hosts` and the framework block list);
  - dark mode fix installed and dark mode switched off (light mode applied at once);
  - KOReader plugin installed.

  A second run with the same answers took the full backup first (4.6 MB) and changed nothing.
  `--status` matched, every backup in `/var/local/kt4-patches/backup` had the stock checksum, and no crash reports
  appeared.
- **Long-term use:** the same changes have run on that Kindle since late November 2026 (installed by hand before
  this installer existed): metrics daemons off with the stand-in (it fixed `cmd` crashing on every Wi-Fi
  reconnect), the `libmetrics` patch, the framework patch with the same service trim, the dark mode fix and the
  home-screen patches. Sync, book downloads, "Remove from library" and Goodreads kept working. The framework
  fail-safe was tested by making the framework fail to start: after two tries it came up stock.

- **Changed answers:** a later run with different answers switched the home layout, turned the service trim off,
  allowed Goodreads and Audible, turned dark mode on (checked on the screen's hardware inversion flag), and
  installed the KOReader Night mode patch. After a restart the framework patch loaded from its new location.
- **Start straight into KOReader:** after a restart the Kindle came up in KOReader with no Java framework running;
  the power button and sleep worked, and KOReader
  started in its own Night mode setting (both light and dark). Exiting KOReader brought up the stock interface in
  about 50 seconds, with its sleep screen working.
- **The app:** every page was shown on the Kindle. Through its local server it read the settings, blocked
  Goodreads and then allowed it again (backup first, no restart needed), and fell back to its own installer copy
  when there was nothing to download. The server refused requests without the session secret, wrong answers, and
  an attempt to add a shell command.

- **Web-app repair:** on a Kindle whose engine had the renamed names, the repaired engine files matched the stock
  files byte for byte, except for one name the blanking tool also renamed that the repair leaves alone. KindleForge
  got its functions back: it listed its packages. A second run changed nothing.

- **The ⋮ menu (1.1.0, 2026-12-01):** each item was hidden on the Kindle, one at a time and all at once (the menu
  then shows nothing), and Web Browser alone. The installer read the slot bytes back
  correctly, and its read/write helpers were checked with the Kindle's own busybox.
- **App fixes (1.1.5, 2026-12-01):** reopening the app starts on a fresh first page and reads the settings (before,
  it could hang on "Reading the Kindle's current settings…"). The cached settings were updated step by step during a
  build that changed three settings and restarted, and afterwards matched the Kindle's real settings exactly.
  Swipe-scrolling a long page was tested in a desktop browser at the Kindle's screen size, not yet by hand on the
  Kindle.

Still being tested:
- `--remove-all`;
- `--defaults`;
- the app's automatic restart after a build that needs one;
- tapping through the app's pages and switches by hand (so far shown and driven over SSH);
- a full Build from the app that hides ⋮ menu items (the filter itself was tested with test builds).

This list will be updated.

Not tested: Audible playback (only that its servers are blocked or allowed), other Kindle models, other firmware.

## How it works (and why there is no Amazon code here)

The repository and the release contain only code written for this project. Amazon's files are changed on the
Kindle, starting from the Kindle's own copy:

- **Home screen, libmetrics, dark mode:** each change is a small delta (`.ktd`, under 1 KB). A delta says "copy
  these bytes from your own stock file" plus the few bytes that are new. Anything that also occurs in the stock
  file is copied from it, so no firmware content is shipped. `installer/kdelta.lua` applies a delta on the Kindle,
  and the result is checked against the expected checksum before it is installed. There are 6 home-screen deltas,
  one for each possible set of answers to the home-screen questions.
- **Framework:** the new classes are compiled here, and `installer/jarmerge.lua` adds them to the Kindle's own
  `kaf.jar`, copying all other entries byte for byte. The four firmware classes it replaces are first checked
  against their stock checksums.

`build/` makes everything from your own copy of the firmware files:

```sh
# needs: python3 with kpp_patch + hbctool, a JDK (javac), clang + lld (Rust's rust-lld works)
STOCK_IGL=path/to/stock/liblab126IGL.so.1.0 PY=path/to/venv/python \
  build/make-release.sh ROOTFS path/to/stock/KPPMainApp.js.hbc dist/
```

`ROOTFS` is a copy of the Kindle's root filesystem from firmware 5.18.1.1.1 (at least `/lib`, `/usr/lib`,
`/usr/java/lib` and `/opt/amazon/ebook/lib`).

| Folder | Contents |
|---|---|
| `installer/` | `install.sh` (runs on the Kindle), `kdelta.lua`, `jarmerge.lua`, the framework mount script, upstart jobs |
| `build/kpp/` | Home-screen patches (Hermes bytecode) built on [KPP_Patch](https://github.com/KindleModding/KPP_Patch) and hbctool; `build-variants.sh` makes the 6 variants |
| `build/framework/` | Java sources of the framework patch and the service list |
| `build/minerva-sink/` | The stand-in for the metrics daemon (C, built against the Kindle's own libc and liblipc) |
| `build/metrics-off/`, `build/darkmode/` | The native library patches |
| `build/mkdelta.py`, `build/make-release.sh` | Delta maker and release builder |
| `koreader/` | The KOReader plugin, KOReader user patches (KUAL start fix, SSH key-only, Night mode, boot splash, power dialog) and the direct-boot script |
| `build/kaf-stub/` | Stand-in for the framework's `frameworkStarted` answer during direct boot (C) |

## Recovery

- Run `sh kt4-patches-1.1.5.sh --remove-all`, then restart.
- **Home screen doesn't start** after the home-screen patch: the installer checks this itself, and if the home app
  doesn't come up within 30 seconds, it puts the previous file back. If you ever see Amazon's "crash recovery"
  screen, don't tap "Reset". Connect over SSH and run the `--remove-all` command above.
- **Framework:** two failed starts in a row turn the framework patch off by itself.

## Credits

- **[KPP_Patch](https://github.com/KindleModding/KPP_Patch)** by Sighery and notmarek (KindleModding), MIT
  license. It is the foundation of the home-screen part. `build/kpp/patch_library2.py` runs its four patches
  (`patch_registration_detection`, `patch_store_button`, `patch_collection_not_synced_popup`, `patch_homepage`)
  and uses its `KindleHBC` helpers to find and rewrite functions. The extra patches here were written on top of it.
- **[hbctool](https://github.com/Sighery/hbctool)** by Pongsakorn Sommalai (bongtrop), with Sighery's updates for
  newer Hermes versions, MIT license. It reads and writes Hermes bytecode.
- The Kindle jailbreak and modding community, whose tools (jailbreaks, hotfix, KUAL, kterm, USBNetLite) this
  needs.

Neither project's code is included here; the build installs them as Python packages. Their licenses are in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## License

MIT, see [LICENSE](LICENSE). Not affiliated with or endorsed by Amazon. "Kindle" is a trademark of Amazon.
