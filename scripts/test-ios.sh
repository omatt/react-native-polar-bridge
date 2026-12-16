#!/bin/sh
set -eu

if [ -z "${DEVELOPER_DIR:-}" ]; then
  selected_dir=$(xcode-select -p 2>/dev/null || true)
  case "$selected_dir" in
    */Contents/Developer) DEVELOPER_DIR="$selected_dir" ;;
    *)
      for xcode in /Applications/Xcode26.app /Applications/Xcode.app; do
        if [ -x "$xcode/Contents/Developer/usr/bin/xcodebuild" ]; then
          DEVELOPER_DIR="$xcode/Contents/Developer"
          break
        fi
      done
      ;;
  esac
fi

if [ -z "${DEVELOPER_DIR:-}" ]; then
  echo 'iOS tests require full Xcode. Set DEVELOPER_DIR to its Contents/Developer directory.' >&2
  exit 1
fi

export DEVELOPER_DIR
exec xcrun swift test "$@"
