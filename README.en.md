# File Assistant (luci-app-fileassistant)

[简体中文](README.md) | English

A file assistant for OpenWrt / LuCI: browse, edit, upload, download and manage files on the router, and install packages from the same page. It has a LuCI JavaScript frontend and a Lua backend. No Python and no external services are required.

The page lives under **System → File Assistant** (`admin/system/fileassistant`) and has two tabs: **Files** and **Install**.

## Features

### Files

- Browse with breadcrumbs, list or grid view, sorting by name / size / time, hidden-file toggle, and configurable tap-to-open behaviour.
- Search recursively inside the current folder (up to 12 levels and 500 results); symbolic links are not followed.
- Upload by picking files or dropping them on the page. Transfers are chunked, show progress, can be cancelled, and never overwrite: name clashes get a `_1`, `_2` suffix.
- Download single files with HTTP Range support, or pack a selection of files from one folder into a `tar.gz` archive.
- Edit text files in the browser (up to 96 KiB) and preview images, video, audio, PDFs and common text formats.
- Create folders and files, rename, copy, move, change permissions, create symbolic links, inspect details, compress and extract (tar.gz / tgz / tar.bz2 / tar.xz / txz / tar / zip / gz / rar).
- Multi-select for batch download, compress, copy, move and delete. On phones, long-press an item for the full action menu.
- Deleted items go to a recycle bin that supports restoring, permanent deletion and emptying. The root filesystem and `/overlay` use `/tmp/.trash`; other filesystems use a `.trash` directory on the mount point.
- Storage panel with usage for the current folder, per-disk SMART details, and eMMC wear (estimated life A/B).

### Install

- Accepts `.ipk`, `.apk`, `.sh` and `.run` files.
- Install from a local file or from a URL that the router downloads itself.
- Live output log, with a cancel button that terminates the whole process group.
- Enforces the OpenWrt package format: **25.12+ accepts only apk, 24.10 and earlier accept only ipk**. Unsupported formats are hidden in the UI and rejected by the backend, so calling the API directly does not bypass the rule. `.sh` / `.run` scripts are available on every release.

### Interface

- Follows the LuCI light / dark theme automatically; there is no manual switch.
- Supports `luci-theme-bootstrap` (the OpenWrt 24.10 / 25.12 default) and `luci-theme-argon` 2.x / 3.x.
- Mobile-first layout: the header wraps, dialogs become bottom sheets, and the selection bar and toasts respect safe-area insets.

## Installation

### From Releases

1. Open the [Releases](https://github.com/Arthur97172/luci-app-fileassistant/releases) page and download the package for your release.
2. Upload it to the router (for example to `/tmp`) and install:

   **OpenWrt 24.10 and earlier (opkg)**

   ```sh
   opkg install /tmp/luci-app-fileassistant_*.ipk

   # Optional Simplified Chinese language pack:
   opkg install /tmp/luci-i18n-fileassistant-zh-cn_*.ipk
   ```

   **OpenWrt 25.12+ (apk)**

   ```sh
   apk add --allow-untrusted /tmp/luci-app-fileassistant-*.apk

   # Optional Simplified Chinese language pack:
   apk add --allow-untrusted /tmp/luci-i18n-fileassistant-zh-cn-*.apk
   ```

3. Reload LuCI; the entry appears under **System → File Assistant**.

> Without the language pack the interface is in English. The package is architecture `all`, so the same build works on ARM, x86 and MIPS.

### From source

```sh
cd openwrt
./scripts/feeds update -a
./scripts/feeds install -a
git clone https://github.com/Arthur97172/luci-app-fileassistant.git package/luci-app-fileassistant
make menuconfig     # LuCI → Applications → luci-app-fileassistant
make package/luci-app-fileassistant/compile V=s
```

The package is written to `bin/packages/<arch>/base/`.

## Usage

### Files tab

- The toolbar contains: up one level, breadcrumbs, refresh, new, upload, search, sort, view switch and multi-select.
- Tap a folder to enter it. Tapping a file previews it when "Open files on a single tap" is enabled; the trailing `⋯` button or a long press always opens the full menu.
- In multi-select mode a floating bar offers select all, download, compress, copy, move and delete.
- The header icons are, in order: recycle bin, storage, about and settings.

### Install tab

1. The header shows the current OpenWrt release and the package format it accepts (`ipk` or `apk`).
2. Drop a package on the dashed area or use **Choose file**. You can also enter a URL and press **Fetch and run**; scripts may take extra arguments.
3. The **Output** card streams the installer log. On success the action becomes **Clean**; on failure the exit status is shown in the log.
4. Only one installer may run at a time. Installers run as root — **only install files you trust**.

### Version rule

| System | Allowed | Rejected |
| --- | --- | --- |
| OpenWrt 24.10 and earlier | `.ipk`, `.sh`, `.run` | `.apk` |
| OpenWrt 25.12+ | `.apk`, `.sh`, `.run` | `.ipk` |

The rule is derived from `DISTRIB_RELEASE` in `/etc/openwrt_release` and applied both in the UI and in the backend. When the release cannot be parsed, the plugin falls back to checking whether `opkg` or `apk` exists.

## Themes and compatibility

- Colours come from theme variables (Bootstrap's `--background-color-*` and `--text-color-*`, Argon 3's `--surface-*` and `--text-*`), with a built-in light and dark palette as fallback.
- Dark mode is detected from markers such as `data-darkmode` and `data-argon-mode`; Argon 2 has no marker, so the plugin falls back to background luminance.
- Theme changes, including the system dark-mode preference, apply while the page is open without a reload.
- Layouts were checked against Bootstrap (24.10 / 25.12) and Argon 2.x / 3.x in both light and dark modes. Other themes that expose the same variables work as well.

## Security notes

- An administrator using this plugin can read, modify and delete any file on the router and install packages — the same power as root. Keep LuCI on a trusted LAN and never expose it to the internet.
- Every API call requires a LuCI session and the CSRF token. The upload CGI additionally requires a random session token created by the authenticated backend, so it cannot be used without first opening a session.
- Downloads and previews stream through authenticated endpoints; files are never copied into `/www` and no public symlinks are created.
- Paths, names, permission modes and installer arguments are validated on both sides, shell commands are quoted, and all page output is HTML-escaped.
- Installers, compress and extract jobs run in detached process groups; cancelling terminates the whole group.

## How it works

- The frontend is `htdocs/luci-static/resources/view/fileassistant/fileassistant.js` plus the CSS beside it, built on `view.extend`, `ui`, `L.env.token` and the standard LuCI JavaScript APIs.
- The backend is `root/usr/lib/lua/luci/controller/fileassistant.lua`, running through `luci-lua-runtime` on the ucode LuCI used by 24.10 and 25.12. It exposes `admin/system/fileassistant/api/*`.
- ucode caps request bodies at 100 KiB, so large uploads use a dedicated CGI, `/cgi-bin/fileassistant-upload`, which appends chunks to the session file. If the CGI is unreachable, the frontend falls back to 56 KiB chunks through LuCI itself.
- Compress, extract and delete-to-recycle-bin run as background tasks with progress polling. The installer log is read incrementally by offset.
- Only BusyBox tools (`tar`, `gzip`, `mv`, `rm`, `wc`, …) are needed; Python is not used.

### Backend choice

The backend is a Lua controller running through the `luci-lua-runtime` shipped with 24.10 and 25.12. It integrates with LuCI sessions, CSRF and ACLs, uses `nixio.fs` directly for file operations, and the runtime is confirmed present on both target releases.

- **rpcd scripts / daemon**: rpcd exposes ubus RPC methods, not HTTP streams. It has no Range downloads or chunked uploads, so downloads and previews would need a separate HTTP channel, and a resident root daemon would enlarge the attack surface. It is not a good fit for this plugin's file I/O.
- **ucode**: the native LuCI runtime. It would remove the `luci-lua-runtime` dependency and lower per-request startup cost, and it matches LuCI's long-term direction; the cost is rewriting the whole controller and re-testing every endpoint.
- **Decision**: keep the Lua controller for this release (lowest risk, dependency verified). If `luci-lua-runtime` is ever dropped, or profiling shows meaningful startup overhead, port the controller to ucode as a whole while keeping the existing API contract.

## Files

```
luci-app-fileassistant/
├── Makefile
├── htdocs/luci-static/resources/view/fileassistant/
│   ├── fileassistant.js          # LuCI JavaScript view
│   └── fileassistant.css         # theme-variable driven styles
├── root/
│   ├── usr/lib/lua/luci/controller/fileassistant.lua   # API controller
│   ├── usr/share/luci/menu.d/luci-app-fileassistant.json
│   ├── usr/share/rpcd/acl.d/luci-app-fileassistant.json
│   └── www/cgi-bin/fileassistant-upload                # large-upload receiver
├── po/
│   ├── templates/fileassistant.pot
│   └── zh_Hans/fileassistant.po
├── .github/workflows/build.yml
├── README.md / README.en.md
└── LICENSE
```

## Requirements

- Runtime: `luci-base` and `luci-lua-runtime`.
- Bundled by OpenWrt: BusyBox `tar`, `gzip`, `mv`, `rm` and friends.
- Optional: `curl` or `wget` (URL installs), `smartctl` (disk SMART data), `hdparm` (disk power state), `mmc-utils` (eMMC wear). Missing tools only hide the related information; everything else keeps working.

## Building

GitHub Actions builds the plugin on every push to `main` with the OpenWrt 24.10.8 SDK (`.ipk`) and the 25.12.6 SDK (`.apk`), also produces `luci-i18n-fileassistant-zh-cn`, and creates a release tagged with the package version. See `.github/workflows/build.yml`.

## License

[GPL-3.0-only](LICENSE)
