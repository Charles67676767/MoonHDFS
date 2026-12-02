"""Independent NameNode/DataNode peers testing the streaming native CLI."""

from contextlib import contextmanager
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
import threading
import time
import unittest
import zlib

from reference_server import ROOT, blob, delimited, fields, receive, receive_frame, split_messages, uint


BINARY = ROOT / "_build/native/debug/build/cmd/moonhdfs/moonhdfs.exe"


def receive_delimited(peer):
    size = 0
    for i in range(10):
        byte = receive(peer, 1)[0]
        size |= (byte & 127) << (i * 7)
        if byte < 128:
            if size > 1024 * 1024:
                raise ValueError("oversized client message")
            return receive(peer, size)
    raise ValueError("invalid client length")


def file_status(size, name=b"test"):
    return (uint(1, 2) + blob(2, name) + uint(3, size)
            + blob(4, uint(1, 0o644)) + blob(5, b"hdfs") + blob(6, b"users")
            + uint(7, 1) + uint(8, 2))


def crc32c(data):
    value = 0xFFFFFFFF
    for byte in data:
        value ^= byte
        for _ in range(8):
            value = (value >> 1) ^ (0x82F63B78 if value & 1 else 0)
    return value ^ 0xFFFFFFFF


def packet(offset, seq, data, kind, last=False, corrupt=False):
    header = (b"\x09" + struct.pack("<Q", offset) + b"\x11" + struct.pack("<Q", seq)
              + uint(3, int(last)) + b"\x25" + struct.pack("<I", len(data)))
    checksum = crc32c if kind == 2 else zlib.crc32
    checks = b"".join(struct.pack(">I", checksum(data[i:i + 512]))
                      for i in range(0, len(data), 512))
    if corrupt and checks:
        checks = bytes([checks[0] ^ 1]) + checks[1:]
    return struct.pack(">IH", 4 + len(checks) + len(data), len(header)) + header + checks + data


class PeerFixture:
    def __init__(self, data, kind=1, fault=None):
        self.data, self.kind, self.fault = data, kind, fault
        self.stop = threading.Event()
        self.failures, self.acks, self.requests = [], [], []
        self.nn, self.dn = self.listen(), self.listen()
        self.uri = f"hdfs://127.0.0.1:{self.nn.getsockname()[1]}"
        self.workers = []

    @staticmethod
    def listen():
        server = socket.socket()
        server.bind(("127.0.0.1", 0))
        server.listen(8)
        server.settimeout(0.2)
        return server

    def start(self):
        for listener, handler in [(self.nn, self.namenode), (self.dn, self.datanode)]:
            def serve(listener=listener, handler=handler):
                while not self.stop.is_set():
                    try:
                        peer, _ = listener.accept()
                    except socket.timeout:
                        continue
                    try:
                        with peer:
                            peer.settimeout(5)
                            handler(peer)
                    except EOFError:
                        pass
                    except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
                        if not self.fault:
                            self.failures.append(AssertionError("unexpected client disconnect"))
                    except BaseException as error:
                        self.failures.append(error)
            worker = threading.Thread(target=serve, daemon=True)
            worker.start()
            self.workers.append(worker)
        return self

    def close(self):
        self.stop.set()
        for worker in self.workers:
            worker.join(6)
            if worker.is_alive():
                self.failures.append(AssertionError("protocol peer did not stop"))
        self.nn.close()
        self.dn.close()
        if self.failures:
            raise self.failures[0]

    def namenode(self, peer):
        if receive(peer, 7) != b"hrpc\x09\x00\x00":
            raise AssertionError("incorrect Hadoop preamble")
        receive_frame(peer)
        while True:
            rpc, method, request = split_messages(receive_frame(peer))
            rpc, method, request = fields(rpc), fields(method), fields(request)
            call_id = rpc[3] >> 1
            self.requests.append(method[1])
            if self.fault == "rpc-timeout":
                self.stop.wait(10)
                return
            path = request[1]
            if path == b"/denied" and method[1] == b"getBlockLocations":
                header = (uint(1, call_id) + uint(2, 1)
                          + blob(4, b"org.apache.hadoop.security.AccessControlException")
                          + blob(5, b"reference read permission denied"))
                payload = delimited(header)
                peer.sendall(struct.pack(">I", len(payload)) + payload)
                continue
            if method[1] == b"getFileInfo":
                body = b"" if path == b"/missing" else blob(1, file_status(len(self.data)))
            elif method[1] == b"getBlockLocations":
                offset, length = request[2], request[3]
                locations = uint(1, len(self.data)) + uint(3, 0) + uint(5, 1)
                for index, start in enumerate(range(0, len(self.data), 1024)):
                    size = min(1024, len(self.data) - start)
                    if start + size <= offset or start >= offset + length:
                        continue
                    block = blob(1, b"BP-reference") + uint(2, 100 + index) + uint(3, 1) + uint(4, size)
                    token = blob(1, b"id") + blob(2, b"pw") + blob(3, b"HDFS_BLOCK_TOKEN") + blob(4, b"")
                    node_id = (blob(1, b"127.0.0.1") + blob(2, b"localhost") + blob(3, b"dn-reference")
                               + uint(4, self.dn.getsockname()[1]) + uint(5, 0) + uint(6, 0))
                    located = (blob(1, block) + uint(2, start) + blob(3, blob(1, node_id))
                               + uint(4, 0) + blob(5, token))
                    locations += blob(2, located)
                body = blob(1, locations)
            elif method[1] == b"getListing":
                after = request[2]
                names = [f"entry-{i:02}".encode() for i in range(10)]
                remaining = [name for name in names if name > after]
                page = b"".join(blob(1, file_status(0, name)) for name in remaining[:3])
                body = blob(1, page + uint(2, max(0, len(remaining) - 3)))
            else:
                raise AssertionError(f"unexpected method {method[1]!r}")
            payload = delimited(uint(1, call_id) + uint(2, 0)) + delimited(body)
            peer.sendall(struct.pack(">I", len(payload)) + payload)

    def datanode(self, peer):
        if receive(peer, 3) != b"\x00\x1c\x51":
            raise AssertionError("incorrect READ_BLOCK preamble")
        request = fields(receive_delimited(peer))
        if self.fault == "timeout":
            self.stop.wait(10)
            return
        base = fields(fields(request[1])[1])
        block, token = fields(base[1]), fields(base[2])
        if token[1] != b"id" or token[2] != b"pw" or request[4] != 1:
            raise AssertionError("token or checksum flag not forwarded")
        start = (block[2] - 100) * 1024
        data = self.data[start:start + block[4]]
        offset, length = request[2], request[3]
        if self.fault == "token":
            peer.sendall(delimited(uint(1, 5) + blob(5, b"reference token denied")))
            return
        first = offset // 512 * 512
        end = min(len(data), (offset + length + 511) // 512 * 512)
        checksum = uint(1, self.kind) + uint(2, 512)
        peer.sendall(delimited(uint(1, 0) + blob(4, blob(1, checksum) + uint(2, first))))
        if self.fault == "packet-timeout":
            self.stop.wait(10)
            return
        seq = 0
        for pos in range(first, end, 512):
            encoded = packet(
                pos + int(self.fault == "offset"), seq + int(self.fault == "sequence"),
                data[pos:min(pos + 512, end)], self.kind, corrupt=self.fault == "checksum",
            )
            if self.fault == "truncated":
                peer.sendall(encoded[:-1])
                return
            for i in range(0, len(encoded), 37):
                peer.sendall(encoded[i:i + 37])
            seq += 1
        if self.fault == "terminal":
            return
        peer.sendall(packet(end, seq, b"", self.kind, last=True))
        ack = fields(receive_delimited(peer))
        if ack != {1: 6}:
            raise AssertionError("missing CHECKSUM_OK acknowledgement")
        self.acks.append(block[2])


@contextmanager
def fixture(*args, **kwargs):
    peer = PeerFixture(*args, **kwargs).start()
    try:
        yield peer
    finally:
        peer.close()


class StreamingTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        subprocess.run(["moon", "build", "--target", "native", "--deny-warn"], cwd=ROOT, check=True)
        if not BINARY.is_file():
            raise AssertionError(f"native CLI not found: {BINARY}")

    def download(self, data, *, kind=1, offset=None, length=None, fault=None, path="/test"):
        with tempfile.TemporaryDirectory(prefix="moonhdfs-read-") as temp:
            destination = Path(temp) / "result.bin"
            with fixture(data, kind=kind, fault=fault) as peer:
                command = [str(BINARY), "get", peer.uri + path, "hdfs", str(destination)]
                if offset is not None:
                    command += [str(offset), str(length)]
                if fault in {"timeout", "rpc-timeout", "packet-timeout"}:
                    command += ["--timeout-ms", "2000"]
                started = time.monotonic()
                result = subprocess.run(command, capture_output=True, timeout=20)
                if fault in {"timeout", "rpc-timeout", "packet-timeout"}:
                    self.assertLess(time.monotonic() - started, 5)
            if fault or path in {"/missing", "/denied"} or (offset is not None and (
                    offset > len(data) or length > (1 << 64) - 1 - offset)):
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(destination.exists())
                self.assertEqual(list(Path(temp).glob("*.part")), [])
                self.assertNotEqual(result.stderr, b"")
            else:
                self.assertEqual(result.returncode, 0, result.stderr)
                expected = data if offset is None else data[offset:offset + length]
                self.assertEqual(destination.read_bytes(), expected)
                if expected:
                    self.assertGreater(len(peer.acks), 0)

    def test_complete_multiblock_crc32_and_crc32c(self):
        for kind in [1, 2]:
            with self.subTest(kind=kind):
                self.download(bytes(range(256)) * 8 + b"!", kind=kind)

    def test_ranges_include_unaligned_and_cross_block_requests(self):
        for offset, length in [(513, 300), (900, 1100), (0, 0), (2049, 20), (1023, 10000)]:
            with self.subTest(offset=offset, length=length):
                self.download(bytes(range(256)) * 8 + b"!", offset=offset, length=length)

    def test_empty_missing_and_invalid_range(self):
        self.download(b"")
        self.download(b"abc", path="/missing")
        self.download(b"", path="/denied")
        self.download(b"abc", offset=4, length=1)
        self.download(b"abc", offset=1, length=(1 << 64) - 1)

    def test_protocol_failures_leave_no_success_file(self):
        for fault in ["checksum", "sequence", "offset", "truncated", "terminal", "token", "timeout", "rpc-timeout", "packet-timeout"]:
            with self.subTest(fault=fault):
                self.download(bytes(range(256)) * 8 + b"!", fault=fault)

    def test_existing_destination_is_unchanged(self):
        with tempfile.TemporaryDirectory() as temp, fixture(b"new data") as peer:
            destination = Path(temp) / "keep.bin"
            destination.write_bytes(b"original")
            result = subprocess.run([str(BINARY), "get", peer.uri + "/test", "hdfs", str(destination)], capture_output=True, timeout=20)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(destination.read_bytes(), b"original")

    def test_connection_failure_is_bounded(self):
        unused = socket.socket()
        unused.bind(("127.0.0.1", 0))
        port = unused.getsockname()[1]
        unused.close()
        with tempfile.TemporaryDirectory() as temp:
            target = Path(temp) / "not-created.bin"
            started = time.monotonic()
            result = subprocess.run([str(BINARY), "get", f"hdfs://127.0.0.1:{port}/test", "hdfs", str(target), "--timeout-ms", "2000"], capture_output=True, timeout=5)
            self.assertLess(time.monotonic() - started, 5)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(target.exists())

    def test_cli_consumes_all_directory_pages(self):
        with fixture(b"") as peer:
            result = subprocess.run([str(BINARY), "ls", peer.uri + "/test", "hdfs"], capture_output=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [f"entry-{i:02}".encode() for i in range(10)])
        self.assertEqual(peer.requests.count(b"getListing"), 4)


if __name__ == "__main__":
    unittest.main(verbosity=2)
