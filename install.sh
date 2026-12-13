#!/bin/zsh
# Builds RzerRGB, puts it in /Applications (or ~/Applications when that is not writable) and opens it.
# An app built on this Mac opens without the warning macOS shows for one downloaded from the internet.
set -euo pipefail
cd "${0:A:h}"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  print -u2 "Apple's command line tools are needed to build RzerRGB. Install them with:  xcode-select --install"
  exit 1
fi

./build.sh

dest=/Applications
[[ -w "$dest" ]] || { dest="$HOME/Applications"; mkdir -p "$dest" }

# A copy that is running would keep the keyboard to itself.
running='RzerRGB\.app/Contents/MacOS/RzerRGB$'
if pgrep -qf "$running"; then
  pkill -f "$running" || true
  for _ in {1..50}; do pgrep -qf "$running" || break; sleep 0.1; done
fi

rm -rf "$dest/RzerRGB.app"
ditto build/RzerRGB.app "$dest/RzerRGB.app"
open "$dest/RzerRGB.app"
echo "Installed $dest/RzerRGB.app and opened it: look for the keyboard icon in the menu bar."
