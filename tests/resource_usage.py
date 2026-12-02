"""Release-build 1 GiB streaming resource measurements and lifecycle checks."""
import getpass
import json
import os
from pathlib import Path
import subprocess

import hadoop_cluster as h


def main():
    if os.name != "posix":
        raise SystemExit("Linux is required")
    subprocess.run(["moon", "build", "--target", "native", "--release", "--deny-warn"], cwd=h.ROOT, check=True)
    h.BINARY = h.ROOT / "_build/native/release/build/cmd/moonhdfs/moonhdfs.exe"
    h.OUTPUT.mkdir(parents=True, exist_ok=True)
    cluster = h.Cluster(True)
    report = {"status": "failed", "commit": os.environ.get("GITHUB_SHA"), "size": 1024 ** 3}
    try:
        cluster.start()
        user = getpass.getuser()
        cluster.cli("mkdir", cluster.uri + "/resource", user)
        source = cluster.root / "large.bin"
        pattern = bytes(range(256)) * 4096
        with source.open("wb") as out:
            for _ in range(1024):
                out.write(pattern)
        expected = h.digest(source)
        path = cluster.uri + "/resource/file"
        for direction, args in [
            ("upload", ["put", path, user, str(source)]),
            ("download", ["get", path, user, str(cluster.root / "download.bin")]),
        ]:
            if direction == "download":
                restored = cluster.root / "hadoop-reference.bin"
                cluster.reference("dfs", "-get", "/resource/file", restored)
                if h.digest(restored) != expected:
                    raise AssertionError("Hadoop reference bytes mismatch")
                restored.unlink()
                cluster.reference("dfs", "-rm", "-skipTrash", "/resource/file")
                cluster.reference("dfs", "-put", source, "/resource/file")
            measure = cluster.root / f"{direction}-rss.txt"
            result = subprocess.run(["/usr/bin/time", "-f", "%M", "-o", str(measure), str(h.BINARY), *args], capture_output=True, timeout=600)
            if result.returncode:
                raise RuntimeError(result.stderr.decode(errors="replace"))
            rss = int(measure.read_text().strip())
            report[direction + "_peak_rss_kib"] = rss
            if rss > 256 * 1024:
                raise AssertionError(f"{direction} exceeded 256 MiB RSS")
        if h.digest(cluster.root / "download.bin") != expected:
            raise AssertionError("large file round trip mismatch")
        lifecycle = h.ROOT / "_build/native/release/build/cmd/lifecycle/lifecycle.exe"
        result = subprocess.run([str(lifecycle), path, user], capture_output=True, timeout=180)
        if result.returncode:
            raise RuntimeError(result.stderr.decode(errors="replace"))
        report["lifecycle"] = result.stdout.decode()
        report["sha256"] = expected
        report["status"] = "passed"
        cluster.cli("rm", cluster.uri + "/resource", user, "--recursive")
    except BaseException as error:
        report["error"] = f"{type(error).__name__}: {error}"
        raise
    finally:
        cluster.close()
        (h.OUTPUT / "resources.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
        print(json.dumps(report, indent=2), flush=True)


if __name__ == "__main__":
    main()
