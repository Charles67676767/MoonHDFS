#!/usr/bin/env bash
set -euo pipefail
endpoint=${1:?Provide a NameNode URI}
hdfs_user=${2:?Provide the effective HDFS user}
remote="/moonhdfs-files-$(date +%s)-$$"
local_dir=$(mktemp -d)
trap 'rm -f "$local_dir/input" "$local_dir/output"; rmdir "$local_dir"' EXIT
cli() { moon run cmd/moonhdfs --target native -- "$@"; }
printf 'MoonHDFS file management example\n' > "$local_dir/input"
cli mkdir "$endpoint$remote/nested" "$hdfs_user" --parents
cli put "$endpoint$remote/nested/input" "$hdfs_user" "$local_dir/input"
cli stat "$endpoint$remote/nested/input" "$hdfs_user"
cli ls "$endpoint$remote/nested" "$hdfs_user"
cli get "$endpoint$remote/nested/input" "$hdfs_user" "$local_dir/output"
cmp "$local_dir/input" "$local_dir/output"
cli mv "$endpoint$remote/nested/input" "$hdfs_user" "$remote/nested/moved"
cli rm "$endpoint$remote/nested/moved" "$hdfs_user"
cli rm "$endpoint$remote" "$hdfs_user" --recursive
printf 'File management example passed\n'
