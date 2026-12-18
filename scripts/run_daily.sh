#!/bin/zsh
# Daily run, started by launchd (launchd/com.nbawins.daily.plist) at 9 pm Melbourne time.
# Runs the whole pipeline; failures notify through macOS and are logged in logs/.
PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export LANG="en_AU.UTF-8"
cd "$PROJECT" || { osascript -e 'display notification "Could not open the project folder" with title "NBA projections: run failed"'; exit 1; }
mkdir -p logs
Rscript run_pipeline.R >> "logs/launchd_$(date +%Y-%m).log" 2>&1
