#!/bin/bash
set -euo pipefail

if [[ $# -ne 3 ]]; then
    echo "Usage: $0 <app-path> <output-dmg> <new-staging-directory>" >&2
    exit 1
fi

app_path=$1
output=$2
staging=$3
if [[ ! -d "$app_path" ]]; then
    echo "App not found: $app_path" >&2
    exit 1
fi
if [[ -e "$output" || -L "$output" || -e "$staging" || -L "$staging" ]]; then
    echo "DMG output and staging directory must not already exist." >&2
    exit 1
fi

mkdir "$staging"
ditto "$app_path" "$staging/Threadline.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname Threadline -srcfolder "$staging" -format UDZO "$output"
