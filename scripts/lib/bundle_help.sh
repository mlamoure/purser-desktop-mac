#!/bin/bash
# Puts Purser Help, with its search index, and the third-party notices into the app that Xcode is
# building. A build phase of the app runs it; the index and the notices are made anew every time,
# so neither can be older than what it is about.
set -euo pipefail
cd "$(dirname "$0")/../.."
resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
book="$resources/Purser.help"

mkdir -p "$resources"
rsync -a --delete --exclude=.DS_Store --exclude='*.cshelpindex' App/Purser/Help/Purser.help "$resources/"
# macOS keeps what it read of a book for as long as the book has the same version.
for key in CFBundleShortVersionString CFBundleVersion; do
  plutil -replace "$key" -string "$MARKETING_VERSION.$CURRENT_PROJECT_VERSION" "$book/Contents/Info.plist"
done
pages="$book/Contents/Resources/en.lproj"
hiutil -I corespotlight -Caf "$pages/Purser.cshelpindex" -s en -l en "$pages"

python3 scripts/lib/notices.py "$BUILD_DIR" "$resources/ThirdPartyNotices.txt"
