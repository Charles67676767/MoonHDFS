#!/usr/bin/env bash
set -euo pipefail
endpoint=${1:?Provide a NameNode URI}
hdfs_user=${2:?Provide the effective HDFS user}
remote="/moonhdfs-range-$(date +%s)-$$"
local_dir=$(mktemp -d)
trap 'rm -f "$local_dir/input" "$local_dir/expected" "$local_dir/output"; rmdir "$local_dir"' EXIT
python3 - "$local_dir" <<'PY'
import pathlib,sys
root=pathlib.Path(sys.argv[1])
data=bytes(range(256))*32772
(root/'input').write_bytes(data)
(root/'expected').write_bytes(data[8388095:8389121])
PY
cli() { moon run cmd/moonhdfs --target native -- "$@"; }
cli put "$endpoint$remote" "$hdfs_user" "$local_dir/input"
cli get "$endpoint$remote" "$hdfs_user" "$local_dir/output" 8388095 1026
cmp "$local_dir/expected" "$local_dir/output"
cli rm "$endpoint$remote" "$hdfs_user"
printf 'Cross-block range example passed\n'
