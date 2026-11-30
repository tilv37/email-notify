# Email Notify (native on Linux Mint, Vala + GTK3)

A minimal read-only client: monitors multiple mailboxes over IMAP, shows only the unread subject list. Clicking jumps to the homepage you configured (e.g. `https://mail.qq.com`) in the default browser, where you sign in and read/send mail yourself.

* **Passive sync**: never sends `STORE`, never touches `\Seen`. Entries disappear from the list on the next sync after being read on web.
* **Multi-account**: one IMAP IDLE connection per account, each with its own homepage.
* **Native & light**: single ~500KB binary, ~15MB resident, `XApp/Cinnamon` tray + `libnotify` bubbles.

## Dependencies (Mint 22.x)

```bash
sudo apt install valac meson ninja-build libgtk-3-dev libnotify-dev libsecret-1-dev
# Optional sound: sudo apt install libcanberra-pulse
```

## Build & run

```bash
meson setup build
ninja -C build
./build/email-notify
```

Or use the helper script:

```bash
./build.sh              # build and launch
./build.sh --build-only # build only
./build.sh --install-user  # rootless install to ~/.local (containers / no sudo)
sudo ./build.sh --install  # system-wide install to /usr/local (needs sudo)
```

## Install

System-wide:

```bash
sudo ./build.sh --install
```

Rootless (no sudo, e.g. containers):

```bash
./build.sh --install-user
# make sure ~/.local/bin is on PATH
```

Autostart (either):
1. In-app: Accounts -> check "Start at login" (recommended, copies the desktop file to `~/.config/autostart/`)
2. Manual: `mkdir -p ~/.config/autostart && cp data/email-notify.desktop ~/.config/autostart/`

## Configuration

The account manager pops up automatically on first run. Config file:

```
~/.config/email-notify/accounts.ini   # mode 0600
```

Example:

```ini
[qq-1]
name=QQ Mail
imap_host=imap.qq.com
imap_port=993
use_tls=true
username=xxx@qq.com
password=your-auth-code
homepage=https://mail.qq.com
```

> QQ / 163 / Gmail all require an "auth code / app-specific password", not the login password.
> QQ: webmail -> Settings -> Account -> enable IMAP -> generate an auth code.

## Behavior

1. Per account: `LOGIN → SELECT INBOX → UID SEARCH UNSEEN → FETCH headers`, then IDLE for pushes.
2. On new `EXISTS`, resync and bubble `New mail · [account]`. First sync after startup never notifies for old mail, only for arrivals afterwards.
3. Only the newest 50 unread per sync (configurable 10-200) to avoid stalling on huge mailboxes.
4. Clicking any row (or notification) → `Gtk.show_uri()` opens that account's `homepage`; no UID parameters are appended.
5. Closing the window (X) only hides to tray; tray menu offers Refresh/Quit.
6. Offline-aware: pauses while the network is down, rebuilds monitors on reconnect. UIDVALIDITY changes trigger a full resync. Diagnostics go to `~/.cache/email-notify/email-notify.log`.

## Icons (Iconify MDI, Apache-2.0)

| Usage | File | Source |
|---|---|---|
| App/window | `apps/email-notify.svg` blue `#5294E2` | `mdi:email` |
| Tray idle | `status/email-notify-idle.svg` gray `#8A8A8A` | `mdi:email-outline` |
| Tray unread + notification | `status/email-notify-unread.svg` red `#E74C3C` | `mdi:email-alert` |
| Tray error | `status/email-notify-error.svg` gray `#999999` | `mdi:email-off-outline` |
| Tray DND/muted | `status/email-notify-mute.svg` gray `#999999` | `mdi:bell-off-outline` |
| Refresh button | `actions/email-notify-refresh.svg` | `mdi:refresh` |
| Open-webmail button | `actions/email-notify-open.svg` | `mdi:open-in-new` |
| Accounts button | `actions/email-notify-accounts.svg` | `mdi:account-cog-outline` |
| Attachment column | `actions/email-notify-attach.svg` | `mdi:paperclip` |
| Flag column | `actions/email-notify-flag.svg` | `mdi:flag-outline` |

Rationale: MDI stays legible at 16/22px; the red alert only appears with unread mail, gray stays quiet otherwise; visible on light and dark trays. `meson install` ships them under `hicolor/scalable`; re-login or `gtk-update-icon-cache` applies them on Cinnamon.

## Notes / limitations

* Passwords live in gnome-keyring (libsecret); a leftover ini password auto-migrates and is cleaned up, with ini fallback (0600) when the keyring is unavailable.
* Tray intentionally stays on `Gtk.StatusIcon` (zero deps, works on Cinnamon; the 3 deprecation warnings are intentional). `ayatana-appindicator3-dev` is not required.
* STARTTLS is supported (143+TLS upgrades after the greeting); 993 implicit TLS unchanged.
* Sync: IDLE push + configurable fallback poll (default 5 min, capped at 25 min); last-sync time shown in the window.
* Attachment/flag column icons are subject-keyword heuristics (MailInfo carries no BODYSTRUCTURE; FETCH stays light), as documented in the code comments.
