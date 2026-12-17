#!/bin/bash
# Install the tested universal app alongside any upstream copy, without sudo.
set -euo pipefail
umask 077
script="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
root="$HOME/Library/Application Support/RustyFilesWeekly"
app="$HOME/Applications/RustyFiles Weekly.app"
label=io.github.throb.rustyfiles.weekly
plist="$HOME/Library/LaunchAgents/$label.plist"
api=https://api.github.com/repos/throb/rustyfiles
mkdir -p "$root" "$HOME/Applications"
cd "$root"
if [[ $(sw_vers -productVersion | cut -d. -f1) -lt 26 ]]; then
    echo "RustyFiles requires macOS 26 or later." >&2
    exit 1
fi
fetch() { curl --fail --silent --show-error --location --retry 3 --proto '=https' "$1" -o "$2"; }
if [[ ${1:-} == --rollback ]]; then
    [[ -d previous.app && -d "$app" ]] || exit 1
    [[ ! -e restore.app ]] || exit 1
    mv "$app" restore.app
    mv previous.app "$app" || { mv restore.app "$app"; exit 1; }
    mv restore.app previous.app
    rm -f current
    exit 0
fi
if [[ ${1:-} != --update && ${1:-} != --check ]]; then
    mkdir -p "$HOME/Library/LaunchAgents"
    if [[ ! "$script" -ef "$root/update.sh" ]]; then cp "$script" "$root/update.sh"; fi
    chmod 700 "$root/update.sh"
    launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
    # plutil escapes paths even when the home directory contains XML punctuation.
    plutil -create xml1 "$root/agent.plist"
    mv -f "$root/agent.plist" "$plist"
    plutil -insert Label -string "$label" "$plist"
    plutil -insert ProgramArguments -array "$plist"
    plutil -insert ProgramArguments.0 -string /bin/bash "$plist"
    plutil -insert ProgramArguments.1 -string "$root/update.sh" "$plist"
    plutil -insert ProgramArguments.2 -string --update "$plist"
    plutil -insert StartCalendarInterval -dictionary "$plist"
    plutil -insert StartCalendarInterval.Hour -integer 5 "$plist"
    plutil -insert StartCalendarInterval.Minute -integer 15 "$plist"
    plutil -insert RunAtLoad -bool true "$plist"
    plutil -insert StandardOutPath -string "$root/update.log" "$plist"
    plutil -insert StandardErrorPath -string "$root/update.log" "$plist"
    plutil -lint "$plist"
    launchctl bootstrap "gui/$(id -u)" "$plist"
    echo "Weekly updates enabled. The login agent retries daily if a release is missed."
    echo "Install log at $root/update.log"
    exit 0
fi
work=$(mktemp -d "$root/download.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
fetch "$api/releases/latest" "$work/release"
tag=$(plutil -extract tag_name raw "$work/release")
[[ "$tag" =~ ^weekly-[0-9]+-[0-9]+$ ]] || exit 1
fetch "$api/git/ref/heads/throb/stable" "$work/stable"
fetch "$api/git/ref/tags/$tag" "$work/tag"
sha=$(plutil -extract object.sha raw "$work/stable")
[[ "$sha" =~ ^[0-9a-f]{40}$ && "$sha" == "$(plutil -extract object.sha raw "$work/tag")" ]] || exit 1
if [[ -d "$app" && -f current && "$(cat current)" == "$tag" ]]; then exit 0; fi
base="https://github.com/throb/rustyfiles/releases/download/$tag"
fetch "$base/SHA256SUMS" "$work/SHA256SUMS"
fetch "$base/macos-universal.zip" "$work/macos-universal.zip"
(
    cd "$work"
    grep -E '^[0-9a-f]{64}  macos-universal\.zip$' SHA256SUMS | shasum -a 256 -c -
    ditto -x -k macos-universal.zip .
    codesign --verify --strict rustyfiles.app
    lipo rustyfiles.app/Contents/MacOS/RustyFiles -verify_arch arm64 x86_64
)
if [[ "$1" == --check ]]; then exit 0; fi
if [[ -e "$app" && ! -f current && ! -d previous.app ]]; then echo "Unmanaged app at $app" >&2; exit 1; fi
if [[ -e "$app" ]]; then
    if [[ -d previous.app ]]; then mv previous.app "$work/older.app"; fi
    mv "$app" previous.app
fi
if ! mv "$work/rustyfiles.app" "$app"; then
    if [[ -d previous.app ]]; then mv previous.app "$app"; fi
    exit 1
fi
printf '%s\n' "$tag" > current
echo "$(date) Installed $tag ($sha) at $app. Reopen the app to use it."
