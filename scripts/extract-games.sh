#!/bin/bash
# Extract the preserved clickwheel games from the Google Drive archive.
# Usage: ./extract-games.sh <archive_dir> [target_dir]
#   archive_dir  directory that holds iPod.Games.Files.7z,
#                e.g. "/Users/oliverames/Library/CloudStorage/GoogleDrive-oliverames@gmail.com/My Drive/Game and Firmware Originals/iPod Games"
#   target_dir   where to place the extracted game folders.
#
# Produces:
#   target_dir/iPod Games Files/All iPods/iPod_Control/Games_RO   (all classic games)
#   target_dir/iPod Games Files/iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO   (video-only games)
#
# Total: 54 games (47 + 7).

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
  7z x -y -o"$TARGET_DIR" -mhe=off "$ARCHIVE"
else
  echo "7z not found on PATH. Install p7zip or extract manually."
  exit 1
fi

echo "Extracted iPod.Games.Files.7z to $TARGET_DIR"
echo "Game folders:"
find "$TARGET_DIR" -type d -name "iPod_Control/Games_RO" | wc -l | tr -d ' '
echo "Video-only game folders:"
find "$TARGET_DIR" -type d -name "iPod_Control/Games_RO" -path "*Videos*" | wc -l | tr -d ' '
