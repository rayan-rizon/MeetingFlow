#!/usr/bin/env bash
# Drive the Windows PC from this Mac over SSH (host alias: winpc in ~/.ssh/config).
# Usage: scripts/win.sh <check|sync|build|test|run <cmd>>
set -euo pipefail
HOST="${WIN_HOST:-winpc}"
WIN_DIR='/c/Users/rayan/Desktop/Project/Meeting Flow'
cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
rsh() { ssh -o BatchMode=yes -o ConnectTimeout=8 "$HOST" "cd \"$WIN_DIR\" && $*" 2> >(grep -v -e '^\*\*' >&2); }

case "${1:-check}" in
  check)  rsh 'echo "connected as $(whoami) on $(hostname)"; git log --oneline -1' ;;
  sync)   # make the Windows tree match this Mac's HEAD + uncommitted files
    head=${WIN_BASE:-$(git rev-parse HEAD)}  # WIN_BASE: a commit the PC already has (use when HEAD is unpushed)
    rsh "git cat-file -e $head 2>/dev/null" || { echo "Windows lacks commit $head: run 'git pull' there first" >&2; exit 1; }
    rsh "git checkout -q $head -- . 2>/dev/null || git checkout -q $head"
    files=$( (git diff --name-only "$head"; git ls-files --others --exclude-standard) | sort -u)
    [ -z "$files" ] && { echo "no local changes to copy"; exit 0; }
    echo "$files" | tr '\n' '\0' | COPYFILE_DISABLE=1 xargs -0 tar -cf - \
      | ssh -o BatchMode=yes "$HOST" "cd \"$WIN_DIR\" && tar -xf -" 2>/dev/null
    echo "synced $(echo "$files" | wc -l | tr -d ' ') files" ;;
  build)  rsh 'powershell -NoProfile -ExecutionPolicy Bypass -File windows/scripts/sync-rust-core.ps1 && dotnet build windows/MeetingFlow.sln -c Release' ;;
  test)   rsh 'dotnet test windows/MeetingFlow.PolicyTests/MeetingFlow.PolicyTests.csproj -c Release' ;;
  run)    shift; rsh "$*" ;;
  *) echo "usage: $0 check|sync|build|test|run <cmd>" >&2; exit 2 ;;
esac
