#!/bin/bash
# Email Notify - one-shot build & launch (Linux Mint / Vala+GTK3)
# Usage:
#   ./build.sh              build and launch
#   ./build.sh --build-only build only, don't launch
#   ./build.sh --clean      wipe build/ then rebuild and launch
#   ./build.sh --install    build and install system-wide (needs sudo)
#   ./build.sh --install-user install to ~/.local without root (for containers / no sudo)
set -e

cd "$(dirname "$0")"

ACTION="run"
for arg in "$@"; do
  case "$arg" in
    --build-only) ACTION="build" ;;
    --clean) ACTION="clean_run" ;;
    --install) ACTION="install" ;;
    --install-user) ACTION="install-user" ;;
    -h|--help)
      echo "Usage: ./build.sh [--build-only] [--clean] [--install] [--install-user]"
      echo "  no args        build and launch ./build/email-notify"
      echo "  --build-only   build only, don't launch (for headless envs)"
      echo "  --clean        wipe build/ then rebuild"
      echo "  --install      build + sudo install to /usr/local + refresh icon cache"
      echo "  --install-user rootless install to ~/.local (for containers / no sudo)"
      exit 0
      ;;
  esac
done

# 1. Dependency check
need="valac meson ninja pkg-config"
for c in $need; do
  if ! command -v "$c" >/dev/null 2>&1; then
    echo "[missing] $c not installed. Run:"
    echo "  sudo apt install valac meson ninja-build libgtk-3-dev libnotify-dev"
    exit 1
  fi
done
for pc in gtk+-3.0 gio-2.0 libnotify libsecret-1; do
  if ! pkg-config --exists "$pc"; then
    echo "[missing dev lib] $pc not found. Run:"
    echo "  sudo apt install libgtk-3-dev libnotify-dev libsecret-1-dev"
    exit 1
  fi
done

# 2. Clean (optional)
if [ "$ACTION" = "clean_run" ]; then
  echo "==> Cleaning build/ ..."
  rm -rf build
  ACTION="run"
fi

# 3. Configure + build
if [ "$ACTION" = "install-user" ]; then
  echo "==> User-level install mode prefix=$HOME/.local (no sudo)..."
  if [ ! -d build ]; then
    meson setup build --prefix="$HOME/.local"
  else
    meson setup build --reconfigure --prefix="$HOME/.local" >/dev/null 2>&1 || true
  fi
elif [ "$ACTION" = "install" ]; then
  echo "==> System-wide install mode prefix=/usr/local (needs sudo)..."
  if [ ! -d build ]; then
    meson setup build --prefix=/usr/local
  else
    meson setup build --reconfigure --prefix=/usr/local >/dev/null 2>&1 || true
  fi
elif [ ! -d build ]; then
  echo "==> meson setup build ..."
  meson setup build
else
  meson setup build --reconfigure >/dev/null 2>&1 || true
fi
echo "==> ninja -C build ..."
ninja -C build

BIN="./build/email-notify"
if [ ! -x "$BIN" ]; then
  echo "[failed] $BIN not found"
  exit 1
fi
echo "==> Build OK: $(ls -lh "$BIN" | awk '{print $9, $5}')"

# 4. Install (optional)
if [ "$ACTION" = "install-user" ]; then
  echo "==> Installing to $HOME/.local (no sudo)..."
  ninja -C build install
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
  fi
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1 || true
  fi
  case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) echo "==> Note: ~/.local/bin is not on PATH. Run: export PATH=\"\$HOME/.local/bin:\$PATH\" (consider adding to ~/.bashrc)" ;;
  esac
  echo "==> Installed. Run: \$HOME/.local/bin/email-notify (or search \"Email Notify\" in the menu after re-login)"
  echo "    Autostart (either):"
  echo "      1) In-app: Accounts -> check \"Start at login\" (recommended, copies the desktop file to ~/.config/autostart/)"
  echo "      2) Manual: mkdir -p ~/.config/autostart && cp $HOME/.local/share/applications/email-notify.desktop ~/.config/autostart/"
  exit 0
fi

if [ "$ACTION" = "install" ]; then
  echo "==> sudo install (icons+desktop, prefix=/usr/local)..."
  sudo ninja -C build install
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    # Installed under /usr/local/share/icons; refresh both locations
    sudo gtk-update-icon-cache -f /usr/local/share/icons/hicolor >/dev/null 2>&1 || true
    sudo gtk-update-icon-cache -f /usr/share/icons/hicolor >/dev/null 2>&1 || true
  fi
  if command -v update-desktop-database >/dev/null 2>&1; then
    sudo update-desktop-database /usr/local/share/applications >/dev/null 2>&1 || true
  fi
  echo "==> Installed. Search \"Email Notify\" in the menu, or run email-notify"
  echo "    Autostart (either):"
  echo "      1) In-app: Accounts -> check \"Start at login\" (recommended, copies the desktop file to ~/.config/autostart/)"
  echo "      2) Manual: mkdir -p ~/.config/autostart && cp data/email-notify.desktop ~/.config/autostart/"
  exit 0
fi

if [ "$ACTION" = "build" ]; then
  echo "==> Build only, not launching. Run: $BIN"
  exit 0
fi

# 5. Launch
echo "==> Launching $BIN ..."
exec "$BIN"
