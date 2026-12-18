#!/bin/zsh
# Install (or reinstall) the daily 9 pm run:   zsh scripts/install_schedule.sh
# Remove it:                                   zsh scripts/install_schedule.sh --remove
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="com.nbawins.daily"
DEST="$HOME/Library/LaunchAgents/$LABEL.plist"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
if [[ "$1" == "--remove" ]]; then rm -f "$DEST"; echo "Daily run removed."; exit 0; fi
mkdir -p "$HOME/Library/LaunchAgents"
sed "s|__PROJECT__|$PROJECT|g" "$PROJECT/launchd/$LABEL.plist" > "$DEST"
plutil -lint "$DEST" >/dev/null || { echo "plist is invalid"; exit 1; }
launchctl bootstrap "gui/$(id -u)" "$DEST" && echo "Daily run installed: 9:00 pm every day ($DEST)"
echo "Test it now with:  launchctl kickstart gui/$(id -u)/$LABEL   (then check logs/)"
