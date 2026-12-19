#!/usr/bin/env bash
# Run in desktop/dist after the draft's bytes and signatures have been checked.
set -euo pipefail

prefix="$GITHUB_REPOSITORY/releases/download/v$RELEASE_VERSION"
checkpoints=$(mktemp -d "$RUNNER_TEMP/desktop-oss.XXXXXXXX")
trap 'rm -rf -- "$checkpoints"' EXIT

upload() {
  local file=$1 attempt
  for attempt in 1 2 3; do
    echo "Uploading $file to Shenzhen (attempt $attempt, elapsed ${SECONDS}s)"
    # A read timeout alone does not bound a stalled request body. Keep the
    # same checkpoint across attempts so completed parts can be reused.
    if timeout -k 10s 140s aliyun ossutil cp "$file" "oss://$BUCKET/$prefix/$file" \
      --force --no-progress --bigfile-threshold 8Mi --part-size 4Mi --parallel 4 \
      --checkpoint-dir "$checkpoints" --retry-times 2 --connect-timeout 10 --read-timeout 30 \
      --content-type application/octet-stream --content-disposition "attachment; filename=\"$file\"" \
      --cache-control "public, max-age=2592000, immutable"; then
      return 0
    else
      echo "::warning::$file transfer attempt $attempt exited with status $?"
    fi
  done
  echo "::error::Could not upload $file to Shenzhen OSS"
  return 1
}

urls=()
for file in windows-update.json windows-update.json.sig MoonBit365-windows-x64-setup.exe MoonBit365.app.zip MoonBit365.dmg; do
  upload "$file"
  urls+=("https://download.moonbitlang.cn/$prefix/$file")
done
echo "urls=$(jq -cn --args '$ARGS.positional' "${urls[@]}")" >> "$GITHUB_OUTPUT"
