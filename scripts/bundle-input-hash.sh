#!/usr/bin/env bash
set -euo pipefail

# Resource-only changes must invalidate the bundle just like executable changes.
# Sort file checksums so directory enumeration order cannot trigger a re-bundle.
{
  for input in "$@"; do
    if [ -d "$input" ]; then
      find "$input" -type f -exec shasum -a 256 {} + | LC_ALL=C sort
    else
      shasum -a 256 "$input"
    fi
  done
} | shasum -a 256 | cut -d' ' -f1
