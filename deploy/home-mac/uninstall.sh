#!/bin/bash
# 常駐をやめる。DB・バックアップ・ログは残す（~/Library/Application Support/FridgeStock）。
set -euo pipefail
for label in com.fridgestock.server com.fridgestock.backup; do
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$label.plist"
done
echo "常駐を止めました。データは ~/Library/Application Support/FridgeStock に残っています"
