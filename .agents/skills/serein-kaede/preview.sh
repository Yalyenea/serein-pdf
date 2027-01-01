#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
app="$PWD/.tmp/SereinDev.app"
executable="$app/Contents/MacOS/Serein"
bundle="local.yfff.Serein.dev"

kaede list-workspaces --json | jq -e '.phase == "managing" and any(.workspaces[]; .name == "4")' >/dev/null
./Scripts/swift-app.sh build

# Kaede only lists applications with a bundle ID. Keep the preview out of PDF and URL associations.
running_pid() {
    ps -axo pid=,comm= | awk -v file="$executable" '{ pid=$1; sub(/^ *[0-9]+ +/, ""); if ($0 == file) print pid }'
}
pid=$(running_pid)
if [[ .build/debug/Serein -nt "$executable" || Resources/Info.plist -nt "$executable" ]]; then
    if [[ -n "$pid" ]]; then
        swift -e 'import AppKit
            guard let pid = Int32(CommandLine.arguments[1]),
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.executableURL?.path == CommandLine.arguments[2], app.terminate() else { exit(1) }' "$pid" "$executable"
        for _ in {1..30}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
        if kill -0 "$pid" 2>/dev/null; then echo "开发版仍在运行，已停止重启。" >&2; exit 1; fi
        pid=""
    fi
    mkdir -p "$app/Contents/"{MacOS,Resources}
    cp .build/debug/Serein "$executable"
    cp Resources/AppIcon.icns "$app/Contents/Resources/"
    plist="$app/Contents/Info.plist"
    cp Resources/Info.plist "$plist"
    plutil -replace CFBundleIdentifier -string "$bundle" "$plist"
    plutil -remove CFBundleURLTypes "$plist"
    plutil -remove CFBundleDocumentTypes "$plist"
    codesign --force --sign - --timestamp=none "$app"
fi

before=$(kaede list-workspaces --json)
if [[ -z "$pid" ]]; then
    open -g --env SEREIN_BACKGROUND_PREVIEW=1 "$app"
fi
preview_windows() {
    kaede list-windows --json | jq --arg app "$bundle" '[.clients[] | select(.app == $app and (.sleeping | not))]'
}
for _ in {1..50}; do
    pid=$(running_pid)
    windows=$(preview_windows)
    if [[ -n "$pid" && "$windows" != "[]" ]]; then break; fi
    sleep 0.2
done
if [[ -z "$pid" || "$windows" == "[]" ]]; then echo "未找到本项目的开发版窗口。" >&2; exit 1; fi
echo "SereinDev PID $pid"

if jq -e 'any(.[]; .workspace != "4")' <<<"$windows" >/dev/null; then
    active=$(jq -r '.active' <<<"$before")
    focus=$(jq -r '.active as $w | .workspaces[] | select(.name == $w).focus' <<<"$before")
    visible=$(jq -r '(.workspaces[] | select(.name == "4").screen) as $s |
        .workspaces[] | select(.visible and .screen == $s).name' <<<"$before")
    restore_focus() {
        if [[ "$visible" != 4 && "$visible" != "$active" ]]; then kaede run workspace "$visible"; fi
        if [[ "$focus" != 0 ]]; then kaede run focus-window "$focus"; else kaede run workspace "$active"; fi
    }
    trap restore_focus EXIT
    for id in $(jq -r '.[] | select(.workspace != "4").id' <<<"$windows"); do
        kaede run focus-window "$id"
        preview_windows | jq -e --argjson id "$id" 'any(.[]; .id == $id and .selected)' >/dev/null
        kaede run send 4
    done
    trap - EXIT
    restore_focus
fi
preview_windows | jq -e 'select(length > 0 and all(.[]; .workspace == "4")) | .[] | {id, workspace}'
