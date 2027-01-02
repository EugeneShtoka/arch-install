#!/usr/bin/env bash
# Build kith from the latest main and install it.
#
#   kith-update.sh            build origin/main if it is not what's installed
#   kith-update.sh --force    rebuild and reinstall it even if it is
#   kith-update.sh <ref>      build a specific tag, branch or commit instead
#
# Builds in a throwaway worktree of $KITH_SRC (default ~/dev/kith), so your checkout
# is left alone. Installs kith, kithd, kith-mcp, kith-notify and kith-proxy into
# $BINDIR (default ~/.local/bin), registers kith as the handler for the link schemes
# its desktop entry declares, and restarts every running kithd, kith-proxy and
# kith-notify unit — daemon and clients must match. kith-signal is not rebuilt.
set -euo pipefail

SRC=${KITH_SRC:-$HOME/dev/kith}
BINDIR=${BINDIR:-$HOME/.local/bin}
BINS=(kith kithd kith-mcp kith-notify kith-proxy)

force=0 ref=""
for a in "$@"; do
  case $a in
    -f|--force) force=1 ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown argument: $a" >&2; exit 2 ;;
    *) ref=$a ;;
  esac
done

[[ -d $SRC/.git || -f $SRC/.git ]] || { echo "no kith checkout at $SRC (set KITH_SRC)" >&2; exit 1; }

echo "==> fetching origin"
git -C "$SRC" fetch --quiet --tags origin
want=$(git -C "$SRC" rev-parse --verify --quiet "${ref:-origin/main}^{commit}") ||
  { echo "unknown ref: ${ref:-origin/main}" >&2; exit 1; }

# Installed commit, from `kith --version`'s "commit: <sha>" line.
cur=""
[[ -x $BINDIR/kith ]] && cur=$("$BINDIR/kith" --version 2>/dev/null | awk '/commit:/{print $2; exit}') || true

echo "==> installed: ${cur:0:12}   ${ref:-main}: ${want:0:12}"
if (( ! force )) && [[ $cur == "$want" ]]; then
  echo "==> already up to date (use --force to rebuild)"
  exit 0
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/kith-update.XXXXXX")
wt=$tmp/src
cleanup() { git -C "$SRC" worktree remove --force "$wt" 2>/dev/null || true; rm -rf "$tmp"; }
trap cleanup EXIT
git -C "$SRC" worktree add --quiet --detach "$wt" "$want"

echo "==> building ${want:0:12}"
make -C "$wt" --no-print-directory build-tui build-daemon build-mcp build-notify build-proxy >/dev/null

mkdir -p "$BINDIR"
for b in "${BINS[@]}"; do
  /usr/bin/install -m755 "$wt/$b" "$BINDIR/$b"
  echo "==> $BINDIR/$b"
done

# Link handler: register every scheme the desktop entry declares.
desktop=$wt/packaging/desktop/kith.desktop
if [[ $(uname -s) != Darwin && -f $desktop ]]; then
  appdir=${XDG_DATA_HOME:-$HOME/.local/share}/applications
  mkdir -p "$appdir"
  sed "s|^Exec=.*|Exec=$BINDIR/kith --open %u|" "$desktop" > "$appdir/kith.desktop"
  chmod 0644 "$appdir/kith.desktop"
  command -v update-desktop-database >/dev/null && update-desktop-database "$appdir" || true
  schemes=$(sed -n 's/^MimeType=//p' "$desktop" | tr ';' ' ' | xargs)
  if [[ -n $schemes ]] && command -v xdg-mime >/dev/null; then
    # shellcheck disable=SC2086
    xdg-mime default kith.desktop $schemes
  fi
  echo "==> handler $appdir/kith.desktop ($schemes)"
fi

command -v systemctl >/dev/null || {
  echo "==> done; restart kithd, kith-proxy and kith-notify yourself so they run the new binaries"
  exit 0
}

units=$(systemctl --user list-units --state=active --plain --no-legend \
  'kithd.service' 'kithd@*.service' 'kithd-*.service' 'kith-proxy.service' 'kith-notify*.service' | awk '{print $1}')
for u in $units; do
  systemctl --user restart "$u"
  echo "==> restarted $u"
done
echo "==> kith ${want:0:12} installed; restart any open kith clients"
