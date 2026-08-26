#!/usr/bin/env bash
set -euo pipefail

# Configure these once in your shell profile, or pass them per invocation:
#   export MEETING_FLOW_WINDOWS_HOST=192.168.1.50
#   export MEETING_FLOW_WINDOWS_USER=rayan
#   export MEETING_FLOW_WINDOWS_REPO='C:\\Users\\rayan\\Desktop\\Project\\Meeting Flow'
#   export MEETING_FLOW_WINDOWS_IDENTITY="$HOME/.ssh/meeting-flow-windows"

host="${MEETING_FLOW_WINDOWS_HOST:?Set MEETING_FLOW_WINDOWS_HOST to the Windows LAN IP or hostname}"
user="${MEETING_FLOW_WINDOWS_USER:?Set MEETING_FLOW_WINDOWS_USER to the Windows account name}"
repo="${MEETING_FLOW_WINDOWS_REPO:-C:\\Users\\$user\\Desktop\\Project\\Meeting Flow}"
action="${1:-status}"
configuration="${2:-Debug}"
ref="${3:-}"
identity_args=()
if [[ -n "${MEETING_FLOW_WINDOWS_IDENTITY:-}" ]]; then
  identity_args=(-i "$MEETING_FLOW_WINDOWS_IDENTITY")
fi

case "$action" in
  status|build|test|parity) ;;
  *) echo "Usage: $0 {status|build|test|parity} [Debug|Release] [ref]" >&2; exit 2 ;;
esac

if [[ "$configuration" != Debug && "$configuration" != Release ]]; then
  echo 'Configuration must be Debug or Release.' >&2
  exit 2
fi

if [[ -n "$ref" ]]; then
  ref_arg="-Ref '$ref'"
else
  ref_arg=''
fi

script="${repo}\\windows\\scripts\\remote-build.ps1"
ssh "${identity_args[@]}" -o BatchMode=yes -o ConnectTimeout=5 "${user}@${host}" \
  "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"$script\" -Action $action -Configuration $configuration $ref_arg"
