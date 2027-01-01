#!/bin/sh
# Copies the policy and the terms of the core into the app, in every language the app has them in.
# With --check it only compares.
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
    "") do=cp ;;
    --check) do=cmp ;;
    *) echo "usage: $0 [--check]" >&2; exit 2 ;;
esac
for dir in Pwnger/*.lproj; do
    tag=$(basename "$dir" .lproj | sed 's/^en$//')
    for name in PRIVACY TERMS; do
        "$do" "core/$name${tag:+.$tag}.md" "$dir/$(echo $name | tr '[:upper:]' '[:lower:]').md"
    done
done
