#!/bin/bash
# Copy the unique IC-Info.sidb keybag file onto the iPod disk at iPod_Control/iTunes/.
# Usage: ./copy-ic-info.sh <archive_dir> <disk image>
#   archive_dir  directory that holds IC-Info.sidb, e.g. ".../My Drive/Game and Firmware Originals/iPod Games"
#   disk image   path to the iPod disk image

ARCHIVE_DIR="${1:-}"
DISK="${2:-}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [[ -z "$ARCHIVE_DIR" || ! -d "$ARCHIVE_DIR" || -z "$DISK" ]]; then
  echo "Usage: $0 <archive_dir> <disk image>"
  exit 1
fi

ICINFO="$ARCHIVE_DIR/IC-Info.sidb"
if [[ ! -f "$ICINFO" ]]; then
  echo "IC-Info.sidb not found at $ICINFO"
  exit 1
fi

BIN=$(find "$REPO_ROOT" -name ipodfiles -type f 2>/dev/null | grep -v "dSYM" | head -1)
if [[ -z "$BIN" ]]; then
  echo "ipodfiles binary not found under $REPO_ROOT. Build the package first (scripts/build-app.sh)."
  exit 1
fi

"$BIN" put "$DISK" "$ICINFO" "iPod_Control/iTunes/IC-Info.sidb"
echo "Copied IC-Info.sidb -> iPod_Control/iTunes/IC-Info.sidb on $DISK"
