#!/bin/bash
# Extract the preserved clickwheel games from the Google Drive archive.
# Usage: ./extract-games.sh <archive_dir> [target_dir]
#   archive_dir  directory that holds iPod.Games.Files.7z,
#                e.g. "/Users/oliverames/Library/CloudStorage/GoogleDrive-oliverames@gmail.com/My Drive/Clickwheel Games"
#   target_dir   where to place the extracted game folders.
#                Defaults to ./iPod.Games.Files.
#
# Produces:
#   target_dir/iPod Games Files/All iPods/iPod_Control/Games_RO/<id>/   (all games)
#   target_dir/iPod Games Files/iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO/<id>/   (video-only games)
#
# Then point the iPod Simulator's "Music and games" step at the extracted
# iPod_Control/Games_RO folder (or its parent), sync, and copy IC-Info.sidb
# with scripts/copy-ic-info.sh.

ARCHIVE_DIR="${1:-}"
TARGET_DIR="${2:-./iPod.Games.Files}"

if [[ -z "$ARCHIVE_DIR" || ! -d "$ARCHIVE_DIR" ]]; then
  echo "Usage: $0 <archive_dir> [target_dir]"
  exit 1
fi

ARCHIVE="$ARCHIVE_DIR/iPod.Games.Files.7z"
if [[ ! -f "$ARCHIVE" ]]; then
  echo "iPod.Games.Files.7z not found at $ARCHIVE"
  exit 1
fi

mkdir -p "$TARGET_DIR"
if command -v 7z >/dev/null 2>&1; then
  7z x -o"$TARGET_DIR" -y "$ARCHIVE"
else
  echo "7z not found on PATH. Install p7zip or extract manually with another 7z tool."
  exit 1
fi

echo "Extracted iPod.Games.Files.7z to $TARGET_DIR"
echo "Game folders:"
ls -1 "$TARGET_DIR/iPod Games Files/All iPods/iPod_Control/Games_RO" 2>/dev/null | wc -l | tr -d ' '
echo " Video-only game folders:"
ls -1 "$TARGET_DIR/iPod Games Files/iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO" 2>/dev/null | wc -l | tr -d ' '
