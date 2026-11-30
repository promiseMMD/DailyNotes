#!/usr/bin/env bash
# Retry only Maven/HTTP rate limiting, not compiler or configuration errors.
set -euo pipefail

if (( $# == 0 )); then
  echo 'Usage: retry_android_build.sh command [arguments...]' >&2
  exit 64
fi

log_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dailynotes-build.XXXXXX")
trap 'rm -rf "$log_dir"' EXIT
delays=(10 30 60)

for ((attempt = 0; ; attempt++)); do
  log_file="$log_dir/attempt.log"
  set +e
  "$@" 2>&1 | tee "$log_file"
  statuses=("${PIPESTATUS[@]}")
  set -e
  if (( statuses[1] != 0 )); then
    exit "${statuses[1]}"
  fi
  if (( statuses[0] == 0 )); then
    exit 0
  fi
  if (( attempt >= ${#delays[@]} )) ||
      ! grep -Eiq 'status code 429|http[ /]+429|too many requests' "$log_file"; then
    exit "${statuses[0]}"
  fi
  echo "Maven rate limit detected; retrying in ${delays[attempt]} seconds." >&2
  sleep "${delays[attempt]}"
done
