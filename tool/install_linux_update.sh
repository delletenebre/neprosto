#!/bin/sh
set -eu

old_pid=$1
bundle=$2
staging=$3
previous="$staging/previous"

editor_running() {
  IFS= read -r stat 2>/dev/null < "/proc/$old_pid/stat" || return 1
  case "${stat##*) }" in
    Z*|X*) return 1 ;;
    *) return 0 ;;
  esac
}

# Wait until the editor has released its files and preferences.
attempts=0
while editor_running && [ "$attempts" -lt 60 ]; do
  attempts=$((attempts + 1))
  sleep 1
done
if editor_running; then
  rm -rf -- "$staging"
  exit 1
fi

# The staging and installed directories are siblings on the same filesystem.
# Keep the old bundle intact until the new one is in place.
if mv -T -- "$bundle" "$previous"; then
  if ! mv -T -- "$staging/NeProSto" "$bundle"; then
    mv -T -- "$previous" "$bundle"
  fi
fi
rm -rf -- "$staging"
exec "$bundle/neprosto"
