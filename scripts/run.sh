#!/bin/zsh
# Build Ahiru from the command line and open it. (Or open Ahiru.xcodeproj in Xcode and press ⌘R.)
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"
xcodebuild -project Ahiru.xcodeproj -scheme Ahiru -configuration Debug -derivedDataPath build build -quiet
open build/Build/Products/Debug/Ahiru.app
