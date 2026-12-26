#!/usr/bin/env bash
# Update ~/dev/kith to origin/main, rebuild the Gio window when the checkout changed (or after
# a reboot cleared /dev/shm), and start it detached. Arguments go to the window.
#
# The checkout is only fast-forwarded when it is on main with no local changes; otherwise the
# local checkout is built as it is.
set -euo pipefail

repo=${KITH_REPO:-$HOME/dev/kith}
bin=/dev/shm/kith-gio
stamp=/dev/shm/kith-gio.rev
log=/dev/shm/kith-gio.log

cd "$repo"

if [[ $(git branch --show-current) == main && -z $(git status --porcelain) ]]; then
	if git fetch -q origin main; then
		git merge -q --ff-only FETCH_HEAD || echo "kith-gio: not fast-forward, running the local checkout" >&2
	else
		echo "kith-gio: fetch failed, running the local checkout" >&2
	fi
else
	echo "kith-gio: not on a clean main, running the local checkout" >&2
fi

# A dirty tree always rebuilds; go's build cache keeps that cheap when nothing changed.
rev=$(git rev-parse HEAD)
[[ -n $(git status --porcelain) ]] && rev="$rev-dirty-$(date +%s)"
if [[ ! -x $bin || $(cat "$stamp" 2>/dev/null) != "$rev" ]]; then
	echo "kith-gio: building ${rev:0:8}" >&2
	make -s build-gio
	mv -f kith-gio "$bin"
	echo "$rev" >"$stamp"
fi

if pgrep -x kith-gio >/dev/null; then
	echo "kith-gio: already running (pkill -x kith-gio to restart)" >&2
	exit 0
fi
setsid -f "$bin" "$@" >"$log" 2>&1
echo "kith-gio: started, log in $log" >&2
