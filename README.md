# kindle-kt4-patches

Patches for a **jailbroken Kindle 10th generation (2019, "KT4")** on **firmware 5.18.1.1.1**: a cleaner home
screen, usage metrics off, a dark mode fix, an optional privacy patch for the Java framework, and a Kindle-style
home screen plugin for KOReader. One installer script runs on the Kindle and asks about each feature.

> [!IMPORTANT]
> **This project is entirely AI-written.** All code, patches, the installer and this README were written by
> Claude (Anthropic's AI). It has been thoroughly tested on the maintainer's own Kindle: a Kindle 10th
> generation (2019, KT4) on firmware 5.18.1.1.1. It has not been tested on any other model or firmware. See
> [What was tested](#what-was-tested).

> [!WARNING]
> **The Kindle has to be jailbroken**, with a root shell (kterm, or SSH such as USBNetLite).
> The installer only runs on firmware 5.18.1.1.1. It refuses to change any file that isn't the exact stock
> 5.18.1.1.1 file, and it backs up every file before changing it. Still, this changes system files: use it at
> your own risk.

## Install

1. Download `kt4-patches-1.0.0.sh` from [Releases](../../releases/latest).
2. Copy it to the Kindle's USB storage, next to the `documents` folder (that is `/mnt/us` on the Kindle).
3. Open a root shell on the Kindle (kterm, or SSH) and run:
   ```sh
   sh /mnt/us/kt4-patches-1.0.0.sh
   ```
4. Answer the questions. Press Enter to take the answer in capitals.

Other ways to run it:

| Command | What it does |
|---|---|
| `sh kt4-patches-1.0.0.sh --status` | Shows what is installed. Changes nothing. |
| `sh kt4-patches-1.0.0.sh --defaults` | No questions; takes the recommended answers. |
| `sh kt4-patches-1.0.0.sh --remove-all` | Puts every file it changed back to stock. |

Run the script again at any time to change your answers. Features you turn off are put back to stock. A log goes
to `kt4-patches.log` on the USB storage, and the stock files are kept in `/var/local/kt4-patches/backup`.

## What it asks

| Question | Default | What it changes |
|---|---|---|
| **Patch the home screen?** No ads, no "register your Kindle" or "collection not synced" pop-ups. | Yes | The home app (`KPPMainApp.js.hbc`). |
| … Open the Library instead of the Home page? | Yes | At start and with the Home button. |
| … Hide the bottom Home/Library bar? | Yes | The Library gets the full height. |
| … Remove the store button? | Yes | The "Search Kindle" bar widens into its space. |
| … Remove "Web Browser" from the menu? | Yes | The ⋮ menu. |
| **Turn off usage metrics?** | Yes | Stops the metrics/diagnostics daemons (fastmetrics, logmgr, acedropboxd, minervad, minervaproxy, minerva_service), blocks their servers in `/etc/hosts`, and patches `libmetrics.so` so the ~30 programs that use it skip building reports. A small stand-in answers for minervad; without it `cmd` crashes after every Wi-Fi reconnect. |
| **Keep Goodreads?** | Yes | Answering No blocks `kca.amazon.com`, the server Goodreads features use. |
| **Fix dark mode?** | Yes | This model has no "night" screen waveforms. The fix makes dark mode use the normal ones (`liblab126IGL.so`), and turns dark mode back on after a restart if it was on. |
| **Patch the Java framework?** (advanced) | No | Adds a few classes to the framework (`kaf.jar`, loaded through a bind mount; the file on the root filesystem is untouched). Its metrics calls do nothing, and the `X-ADP-LTO` (time-zone) header is sent as 0. Also adds an optional block list and request log. If the framework fails to start twice in a row with it, the stock framework is used automatically. |
| … Also turn off 6 framework services? | No | Prime Reading/Read Now offers, upsell, cloud messaging, software version reporting, UI test bridge. Skip this if you use Kindle Unlimited or Prime Reading. |
| **KOReader Kindle-style home screen?** (only if KOReader is installed) | No | Installs `kindlehome.koplugin`: a cover grid with a scroll bar and a search bar for the current folder. It can be switched back to KOReader's classic view from its menu. |

Some changes take effect after a restart; the script offers to restart at the end.

### Framework patch: block list and request log

- `/var/local/kt4-patches/framework/kafnet.block`: URL substrings the framework may not open, one per line.
- `touch /var/local/kt4-patches/framework/kafnet.debug`: from then on every framework request is written to
  `kafnet.log` in the same folder. **The log contains sign-in tokens**: never share it, and delete it and
  `kafnet.debug` when you are done.
- To switch the patch off by hand: `touch /var/local/kt4-patches/framework/disabled`, then restart.

## What was tested

TODO

## How it works (and why there is no Amazon code here)

The repository and the release contain only code written for this project. Amazon's files are changed on the
Kindle, starting from the Kindle's own copy:

- **Home screen, libmetrics, dark mode:** each change is a small delta (`.ktd`, under 1 KB). A delta says "copy
  these bytes from your own stock file" plus the few bytes that are new. Anything that also occurs in the stock
  file is copied from it, so no firmware content is shipped. `installer/kdelta.lua` applies a delta on the Kindle,
  and the result is checked against the expected checksum before it is installed. There are 16 home-screen deltas,
  one for each combination of the four home-screen questions.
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
| `build/kpp/` | Home-screen patches (Hermes bytecode) built on KPP_Patch and hbctool; `build-variants.sh` makes the 16 variants |
| `build/framework/` | Java sources of the framework patch and the service list |
| `build/minerva-sink/` | The stand-in for the metrics daemon (C, built against the Kindle's own libc and liblipc) |
| `build/metrics-off/`, `build/darkmode/` | The native library patches |
| `build/mkdelta.py`, `build/make-release.sh` | Delta maker and release builder |
| `koreader/` | The KOReader plugin |

## Recovery

- Run `sh kt4-patches-1.0.0.sh --remove-all`, then restart.
- **Home screen doesn't start** after the home-screen patch: the installer checks this itself, and if the home app
  doesn't come up within 30 seconds, it puts the previous file back. If you ever see Amazon's "crash recovery"
  screen, don't tap "Reset". Connect over SSH and run the `--remove-all` command above.
- **Framework:** two failed starts in a row turn the framework patch off by itself.

## Credits

- [KPP_Patch](https://github.com/KindleModding/KPP_Patch) (MIT) and [hbctool](https://github.com/bongtrop/hbctool)
  (MIT, Sighery's fork) do the Hermes bytecode work. The home-screen variants build on KPP_Patch's patches.
- The Kindle jailbreak and modding community, whose tools (jailbreaks, hotfix, KUAL, kterm, USBNetLite) this
  needs.

## License

MIT, see [LICENSE](LICENSE). Not affiliated with or endorsed by Amazon. "Kindle" is a trademark of Amazon.
