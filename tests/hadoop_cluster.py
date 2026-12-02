"""Linux read interoperability against real Hadoop 3.4.2 daemons.

Requires HADOOP_HOME and JAVA_HOME. All cluster state is isolated under _build;
only processes started by this script are stopped. No system HDFS is modified.
"""

from pathlib import Path
import hashlib
import json
import os
import re
import random
import signal
import socket
import subprocess
import time
import xml.etree.ElementTree as ET
from urllib.parse import quote


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "_build/hadoop-validation"
BLOCK = 8 * 1024 * 1024
BINARY = ROOT / "_build/native/debug/build/cmd/moonhdfs/moonhdfs.exe"


def digest(path):
    result = hashlib.sha256()
    with Path(path).open("rb") as source:
        while data := source.read(1024 * 1024):
            result.update(data)
    return result.hexdigest()


def port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def xml(path, properties):
    root = ET.Element("configuration")
    for name, value in properties.items():
        prop = ET.SubElement(root, "property")
        ET.SubElement(prop, "name").text = name
        ET.SubElement(prop, "value").text = str(value)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


class Cluster:
    def __init__(self, token_enabled):
        import tempfile
        self.root = Path(tempfile.mkdtemp(prefix=f"tokens-{token_enabled}-", dir=OUTPUT))
        self.hdfs = Path(os.environ["HADOOP_HOME"]) / "bin/hdfs"
        self.uri = f"hdfs://127.0.0.1:{port()}"
        self.processes, self.logs, self.checks = [], [], []
        self.token_enabled = token_enabled
        self.env = os.environ.copy()
        self.env.pop("HADOOP_USER_NAME", None)
        self.env.update(HADOOP_HEAPSIZE_MAX="256m", HADOOP_OPTS="-Djava.net.preferIPv4Stack=true")
        client_runtime = self.root / "runtime-client"
        client_runtime.mkdir()
        self.env.update(HADOOP_PID_DIR=str(client_runtime), HADOOP_LOG_DIR=str(client_runtime))
        common = {
            "dfs.namenode.name.dir": (self.root / "name").as_uri(),
            "dfs.namenode.http-address": f"127.0.0.1:{port()}",
            "dfs.replication": 3,
            "dfs.blocksize": BLOCK,
            "dfs.ls.limit": 3,
            "dfs.bytes-per-checksum": 512,
            "dfs.permissions.enabled": "true",
            "dfs.block.access.token.enable": str(token_enabled).lower(),
            "dfs.encrypt.data.transfer": "false",
            "dfs.datanode.hostname": "127.0.0.1",
            "dfs.namenode.datanode.registration.ip-hostname-check": "false",
            "dfs.namenode.redundancy.considerLoad": "false",
        }
        self.configs = []
        for index in range(4):
            conf = self.root / f"conf-{index}"
            conf.mkdir()
            core = {"fs.defaultFS": self.uri, "hadoop.security.authentication": "simple",
                    "hadoop.tmp.dir": self.root / f"tmp-{index}"}
            specific = dict(common)
            specific.update({
                "dfs.datanode.data.dir": (self.root / f"data-{index}").as_uri(),
                "dfs.datanode.address": f"127.0.0.1:{port()}",
                "dfs.datanode.ipc.address": f"127.0.0.1:{port()}",
                "dfs.datanode.http.address": f"127.0.0.1:{port()}",
            })
            xml(conf / "core-site.xml", core)
            xml(conf / "hdfs-site.xml", specific)
            logging = Path(os.environ["HADOOP_HOME"]) / "etc/hadoop/log4j.properties"
            if logging.exists():
                (conf / "log4j.properties").write_bytes(logging.read_bytes())
            self.configs.append(conf)

    def reference(self, *args, check=True):
        result = subprocess.run([str(self.hdfs), "--config", str(self.configs[0]), *map(str, args)],
                                env=self.env, capture_output=True, timeout=90)
        with (self.root / "reference.log").open("ab") as log:
            log.write(("COMMAND " + " ".join(map(str, args)) + "\n").encode())
            log.write(result.stdout + result.stderr)
        if check and result.returncode:
            raise RuntimeError(f"Hadoop command failed: {args}: {result.stderr.decode(errors='replace')}")
        return result

    def start(self):
        self.reference("namenode", "-format", "-force", "-nonInteractive")
        for index, role in enumerate(["namenode", "datanode", "datanode", "datanode"]):
            runtime = self.root / f"runtime-{index}"
            runtime.mkdir()
            node_env = self.env.copy()
            node_env.update(HADOOP_PID_DIR=str(runtime), HADOOP_LOG_DIR=str(runtime),
                            HADOOP_IDENT_STRING=f"moonhdfs-{index}")
            log = (self.root / f"{role}-{index}.log").open("wb")
            self.logs.append(log)
            process = subprocess.Popen([str(self.hdfs), "--config", str(self.configs[index]), role],
                                       env=node_env, stdout=log, stderr=subprocess.STDOUT,
                                       start_new_session=True)
            self.processes.append(process)
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline:
            if any(process.poll() is not None for process in self.processes):
                raise RuntimeError("Hadoop daemon exited; inspect daemon logs")
            report = self.reference("dfsadmin", "-report", check=False)
            if report.returncode == 0 and b"Live datanodes (3)" in report.stdout:
                self.reference("dfsadmin", "-safemode", "wait")
                self.reference("dfs", "-mkdir", "-p", "/moonhdfs-test/pages")
                return
            time.sleep(1)
        raise RuntimeError("three DataNodes did not become ready")

    def cli(self, *args, ok=True):
        result = subprocess.run([str(BINARY), *map(str, args)], capture_output=True, timeout=90)
        with (self.root / "client.log").open("ab") as log:
            log.write(("COMMAND " + " ".join(map(str, args)) + "\n").encode())
            log.write(result.stdout + result.stderr)
        if ok and result.returncode != 0:
            raise RuntimeError(f"MoonHDFS failed: {args}: {result.stderr.decode(errors='replace')}")
        if not ok and result.returncode == 0:
            raise AssertionError(f"MoonHDFS unexpectedly succeeded: {args}")
        return result

    def read_case(self, kind, size, path=None, content=None):
        source = self.root / "input.bin"
        # Repeat all byte values, preserving embedded zeroes and a short last chunk.
        pattern = bytes(range(256)) * 4096
        rng = random.Random(42)
        with source.open("wb") as out:
            remaining = size if content is None else 0
            if content is not None:
                if len(content) != size:
                    raise AssertionError("incorrect fixture size")
                out.write(content)
            while remaining:
                amount = min(remaining, len(pattern))
                part = rng.randbytes(amount) if size == BLOCK + 1 else pattern[:amount]
                out.write(part)
                remaining -= len(part)
        expected = digest(source)
        path = path or f"/moonhdfs-test/{kind}-{size}"
        uri = self.uri + quote(path, safe="/")
        self.reference("dfs", f"-Ddfs.checksum.type={kind}", "-put", source, path)
        destination = self.root / f"download-{kind}-{size}-{len(self.checks)}.bin"
        self.cli("get", uri, "reader", destination)
        actual = digest(destination)
        if actual != expected or destination.stat().st_size != size:
            raise AssertionError("download differs from Hadoop-uploaded input")
        self.checks.append({"case": "full-read", "kind": kind, "size": size, "sha256": actual, "path": path})
        if size > 3 * BLOCK:
            for offset, length in [(513, 800), (BLOCK - 3, BLOCK + 31), (size, 20), (size - 3, 100)]:
                ranged = self.root / f"range-{kind}-{size}-{offset}.bin"
                self.cli("get", uri, "reader", ranged, offset, length)
                with source.open("rb") as reference:
                    reference.seek(offset)
                    expected_range = reference.read(length)
                if ranged.read_bytes() != expected_range:
                    raise AssertionError("range differs from reference slice")
                self.checks.append({"case": "range-read", "kind": kind, "offset": offset, "length": length})
            self.verify_replicas(path, size, 3)
        # Files are released after verification to bound test-cluster disk use.
        self.reference("dfs", "-rm", "-skipTrash", path)

    def verify(self):
        version = self.reference("version").stdout.decode()
        if "Hadoop 3.4.2" not in version:
            raise AssertionError("incorrect Hadoop baseline")
        for kind in ["CRC32C", "CRC32"]:
            sizes = [0, 1, 511, 512, 513, BLOCK - 1, BLOCK, BLOCK + 1, 3 * BLOCK + 17] if kind == "CRC32C" else [513, 3 * BLOCK + 17]
            for size in sizes:
                print(f"tokens={self.token_enabled} checksum={kind} bytes={size}", flush=True)
                self.read_case(kind, size)
        text = ("中文日志 MoonHDFS\n" * 40).encode("utf-8")
        self.read_case("CRC32C", len(text), "/moonhdfs-test/中文 空格 % 测试.bin", content=text)
        names = [f"entry-{i:02}" for i in range(7)] + ["中文", "space name", "percent%"]
        paths = ["/moonhdfs-test/pages/" + name for name in names]
        self.reference("dfs", "-touchz", *paths)
        listed = self.cli("ls", self.uri + "/moonhdfs-test/pages", "reader")
        if sorted(listed.stdout.splitlines()) != sorted(name.encode() for name in names):
            raise AssertionError("real directory pagination lost or duplicated entries")
        denied = "/moonhdfs-test/denied"
        self.reference("dfs", "-touchz", denied)
        self.reference("dfs", "-chmod", "600", denied)
        self.cli("get", self.uri + denied, "reader", self.root / "denied.bin", ok=False)
        self.cli("get", self.uri + "/moonhdfs-test/missing", "reader", self.root / "missing.bin", ok=False)
        if list(self.root.glob("*.part")):
            raise AssertionError("failed download left a temporary file")
        self.checks.append({"case": "directory-pagination-and-errors", "passed": True})
        self.verify_mutations()

    def verify_replicas(self, path, size, replicas):
        deadline = time.monotonic() + 60
        while time.monotonic() < deadline:
            result = self.reference("fsck", path, "-files", "-blocks", "-locations")
            counts = [int(x) for x in re.findall(rb"Live_repl=(\d+)", result.stdout)]
            if b"HEALTHY" in result.stdout and len(counts) == (size + BLOCK - 1) // BLOCK and all(n == replicas for n in counts):
                return
            time.sleep(1)
        raise AssertionError("not every block reached its requested replica count")

    def verify_mutations(self):
        import getpass
        user = getpass.getuser()
        base = "/moonhdfs-test/writes"
        self.cli("mkdir", self.uri + base + "/nested", user, "--parents")
        self.cli("mkdir", self.uri + base + "/nested", user)
        self.verify_metadata(base + "/nested", user)
        self.cli("mkdir", self.uri + base + "/missing/leaf", user, ok=False)
        cases = [(size, 3, "CRC32C") for size in [0, 1, 511, 512, 513, BLOCK - 1, BLOCK, BLOCK + 1, 3 * BLOCK + 17]]
        cases += [(size, replicas, kind) for replicas, kind in [(1, "CRC32C"), (3, "CRC32")] for size in [513, 3 * BLOCK + 17]]
        for size, replicas, kind in cases:
            source = self.root / "upload.bin"
            pattern = bytes(range(256)) * 4096
            rng = random.Random(42)
            with source.open("wb") as out:
                remaining = size
                while remaining:
                    amount = min(len(pattern), remaining)
                    piece = rng.randbytes(amount) if size == 3 * BLOCK + 17 else pattern[:amount]
                    out.write(piece)
                    remaining -= len(piece)
            path = base + f"/nested/file-{size}"
            self.cli("put", self.uri + path, user, source, "--replication", replicas, "--checksum", kind)
            restored = self.root / f"written-{size}-{replicas}-{kind}.bin"
            self.reference("dfs", "-get", path, restored)
            if source.read_bytes() != restored.read_bytes():
                raise AssertionError("MoonHDFS upload differs from Hadoop download")
            self.verify_metadata(path, user)
            if size > 3 * BLOCK:
                self.verify_replicas(path, size, replicas)
            self.cli("put", self.uri + path, user, source, ok=False)
            self.cli("mv", self.uri + path, user, path + "-moved")
            self.cli("rm", self.uri + path + "-moved", user)
            self.checks.append({"case": "write-rename-delete", "size": size, "replication": replicas, "kind": kind})
        source.write_bytes(b"replacement")
        self.cli("put", self.uri + base + "/overwrite", user, source)
        source.write_bytes(b"new contents")
        self.cli("put", self.uri + base + "/overwrite", user, source, "--overwrite")
        result = self.reference("dfs", "-cat", base + "/overwrite")
        if result.stdout != b"new contents":
            raise AssertionError("explicit overwrite did not replace content")
        self.cli("rm", self.uri + base, user, ok=False)
        self.cli("put", self.uri + base + "/nested/keep", user, source)
        self.cli("mkdir", self.uri + base + "/target", user)
        self.cli("mv", self.uri + base + "/nested", user, base + "/target", ok=False)
        self.cli("mv", self.uri + base + "/nested", user, base + "/renamed")
        if self.reference("dfs", "-cat", base + "/renamed/keep").stdout != source.read_bytes():
            raise AssertionError("nonempty directory rename changed file data")
        self.cli("mkdir", self.uri + base + "/overwrite", user, ok=False)
        self.cli("rm", self.uri + base, user, "--recursive")
        self.cli("rm", self.uri + base, user, "--recursive", ok=False)
        samples = base + "-samples"
        self.cli("mkdir", self.uri + samples, user)
        for i in range(5):
            source.write_bytes(b"one\ntwo\n")
            self.cli("put", self.uri + samples + f"/log-{i}", user, source)
        aggregate = ROOT / "_build/native/debug/build/cmd/aggregate/aggregate.exe"
        result = subprocess.run([str(aggregate), self.uri, user, samples, samples + "-result"], capture_output=True, timeout=90)
        if result.returncode:
            raise RuntimeError(result.stderr.decode(errors="replace"))
        if self.reference("dfs", "-cat", samples + "-result").stdout != b"files=5 lines=10 bytes=40\n":
            raise AssertionError("aggregation result mismatch")
        self.checks.append({"case": "S01-aggregation-read-process-write", "passed": True})
        self.cli("rm", self.uri + samples, user, "--recursive")
        self.cli("rm", self.uri + samples + "-result", user)
        from fault_proxy import check_uncertain_writes
        check_uncertain_writes(self)
        for sample in ["data_processing", "file_management", "range_read"]:
            result = subprocess.run(["bash", str(ROOT / "examples" / (sample + ".sh")), self.uri, user], cwd=ROOT, capture_output=True, timeout=180)
            with (self.root / "examples.log").open("ab") as log:
                log.write(result.stdout + result.stderr)
            if result.returncode:
                raise RuntimeError(f"example {sample} failed: {result.stderr.decode(errors='replace')}")
            self.checks.append({"case": "example-" + sample, "passed": True})

    def verify_metadata(self, path, user):
        actual = dict(part.split("=", 1) for part in self.cli("stat", self.uri + path, user).stdout.decode().split())
        expected = self.reference("dfs", "-stat", "%b|%a|%u|%g|%Y|%X|%r|%o|%F", path).stdout.decode().strip().split("|")
        keys = ["length", "permission", "owner", "group", "modification_time", "access_time", "replication", "block_size", "type"]
        expected[1] = str(int(expected[1], 8))
        expected[-1] = expected[-1].replace("regular file", "file")
        if any(actual[key] != value for key, value in zip(keys, expected)):
            raise AssertionError("metadata differs from Hadoop reference")
        self.checks.append({"case": "M01-metadata-parity", "path": path, "type": actual["type"]})

    def close(self):
        for process in reversed(self.processes):
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
        for process in self.processes:
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait(timeout=5)
        for log in self.logs:
            log.close()


def main():
    if os.name != "posix" or not os.environ.get("HADOOP_HOME") or not os.environ.get("JAVA_HOME"):
        raise SystemExit("Linux with HADOOP_HOME and JAVA_HOME is required")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    reports = []
    for tokens in [False, True]:
        cluster = Cluster(tokens)
        try:
            cluster.start()
            cluster.verify()
            reports.append({"tokens": tokens, "status": "passed", "checks": cluster.checks})
        except BaseException as error:
            reports.append({"tokens": tokens, "status": "failed", "checks": cluster.checks,
                            "error": f"{type(error).__name__}: {error}"})
            raise
        finally:
            cluster.close()
            report = {"hadoop_version": "3.4.2", "commit": os.environ.get("GITHUB_SHA"),
                      "profiles": reports}
            (OUTPUT / "report.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(json.dumps(reports, indent=2))


if __name__ == "__main__":
    main()
