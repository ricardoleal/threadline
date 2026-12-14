#!/bin/bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <archive-path> <version>" >&2
    exit 1
fi

archive_path=$1
version=$2
: "${CODE_SIGN_IDENTITY:?Set CODE_SIGN_IDENTITY to a signing identity, or - for ad-hoc signing}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Version must be in the form 1.2.3." >&2
    exit 1
fi
if [[ -e "$archive_path" || -L "$archive_path" ]]; then
    echo "Archive already exists: $archive_path" >&2
    exit 1
fi

project_dir="$(cd "$(dirname "$0")/.." && pwd -P)"
signing_args=("CODE_SIGN_IDENTITY=$CODE_SIGN_IDENTITY")
if [[ -n "${APPLE_TEAM_ID:-}" ]]; then
    signing_args+=("DEVELOPMENT_TEAM=$APPLE_TEAM_ID")
fi

xcodebuild archive \
    -project "$project_dir/Threadline.xcodeproj" \
    -scheme Threadline \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -archivePath "$archive_path" \
    "${signing_args[@]}" \
    CODE_SIGN_STYLE=Manual \
    ENABLE_HARDENED_RUNTIME=YES \
    "ARCHS=arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    "MARKETING_VERSION=$version"

codesign --verify --deep --strict --verbose=2 \
    "$archive_path/Products/Applications/Threadline.app"
