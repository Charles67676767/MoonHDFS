#!/usr/bin/env bash
set -euo pipefail
endpoint=${1:?Provide a NameNode URI, such as hdfs://localhost:8020}
hdfs_user=${2:?Provide the effective HDFS user}
remote="/moonhdfs-processing-$(date +%s)-$$"
local_dir=$(mktemp -d)
cleanup() { rm -f "$local_dir/input" "$local_dir/result"; rmdir "$local_dir"; }
trap cleanup EXIT
cli() { moon run cmd/moonhdfs --target native -- "$@"; }
cli mkdir "$endpoint$remote" "$hdfs_user"
printf 'one\ntwo\n' > "$local_dir/input"
cli put "$endpoint$remote/a" "$hdfs_user" "$local_dir/input"
cli put "$endpoint$remote/b" "$hdfs_user" "$local_dir/input"
moon run cmd/aggregate --target native -- "$endpoint" "$hdfs_user" "$remote" "$remote-result"
cli get "$endpoint$remote-result" "$hdfs_user" "$local_dir/result"
test "$(cat "$local_dir/result")" = 'files=2 lines=4 bytes=16'
cli rm "$endpoint$remote" "$hdfs_user" --recursive
cli rm "$endpoint$remote-result" "$hdfs_user"
printf 'Data processing example passed\n'
