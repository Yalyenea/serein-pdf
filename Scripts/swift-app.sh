#!/usr/bin/env bash
set -euo pipefail

# Swift Build can stamp the deployment target as the SDK, which makes AppKit
# select legacy controls even when the current SDK was used for compilation.
minimum="$(plutil -extract LSMinimumSystemVersion raw -o - Resources/Info.plist)"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
exec swift "$@" -Xlinker -platform_version -Xlinker macos -Xlinker "$minimum" -Xlinker "$sdk"
