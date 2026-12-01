"""Independent stdlib-only Hadoop IPC fixture driving the native CLI.

Checks wire bytes against the Hadoop 3.4.2 schemas listed in docs/PROTOCOL.md.
This is a controlled protocol peer, not a substitute for a real HDFS cluster.
"""

from pathlib import Path
import socket
import struct
import subprocess
import threading
import unittest


ROOT = Path(__file__).resolve().parents[1]
PROTOCOL = b"org.apache.hadoop.hdfs.protocol.ClientProtocol"


def varint(value):
    out = bytearray()
    while value >= 128:
        out.append((value & 127) | 128)
        value >>= 7
    out.append(value)
    return bytes(out)


def read_varint(data, pos=0):
    result = 0
    for shift in range(0, 70, 7):
        byte = data[pos]
        pos += 1
        result |= (byte & 127) << shift
        if byte < 128:
            return result, pos
    raise ValueError("overlong fixture varint")


def delimited(data):
    return varint(len(data)) + data


def uint(number, value):
    return varint(number << 3) + varint(value)


def blob(number, value):
    return varint((number << 3) | 2) + delimited(value)


def split_messages(data):
    result = []
    pos = 0
    while pos < len(data):
        size, pos = read_varint(data, pos)
        end = pos + size
        if end > len(data):
            raise ValueError("truncated fixture message")
        result.append(data[pos:end])
        pos = end
    return result


def fields(data):
    result = {}
    pos = 0
    while pos < len(data):
        key, pos = read_varint(data, pos)
        number, kind = key >> 3, key & 7
        if kind == 0:
            value, pos = read_varint(data, pos)
        elif kind == 2:
            size, pos = read_varint(data, pos)
            value = data[pos:pos + size]
            if len(value) != size:
                raise ValueError("truncated fixture field")
            pos += size
        else:
            raise ValueError("unexpected fixture wire type")
        if number in result:
            raise ValueError("duplicate fixture field")
        result[number] = value
    return result


def receive(sock, size):
    out = bytearray()
    while len(out) < size:
        part = sock.recv(size - len(out))
        if not part:
            raise EOFError("client closed before request completed")
        out.extend(part)
    return bytes(out)


def receive_frame(sock):
    size, = struct.unpack(">I", receive(sock, 4))
    if size > 1024 * 1024:
        raise ValueError("unexpected client frame size")
    return receive(sock, size)


class NativeCliTests(unittest.TestCase):
    def run_case(self, path, status, body):
        failures = []
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        server.bind(("127.0.0.1", 0))
        server.listen(1)
        server.settimeout(60)
        port = server.getsockname()[1]

        def serve():
            try:
                with server.accept()[0] as peer:
                    peer.settimeout(10)
                    self.assertEqual(receive(peer, 7), b"hrpc\x09\x00\x00")
                    context_header, context = split_messages(receive_frame(peer))
                    context_header = fields(context_header)
                    self.assertEqual(context_header[1], 2)  # RPC_PROTOCOL_BUFFER
                    self.assertEqual(context_header[2], 0)  # RPC_FINAL_PACKET
                    self.assertEqual(context_header[3], 5)  # zigzag(-3)
                    self.assertEqual(context_header[5], 1)  # zigzag(-1)
                    client_id = context_header[4]
                    self.assertEqual(len(client_id), 16)
                    self.assertEqual(fields(context)[3], PROTOCOL)
                    self.assertEqual(fields(fields(context)[2])[1], b"hdfs")
                    rpc, method, request = split_messages(receive_frame(peer))
                    rpc = fields(rpc)
                    self.assertEqual(rpc, {1: 2, 2: 0, 3: 0, 4: client_id, 5: 1})
                    self.assertEqual(fields(method), {
                        1: b"getFileInfo", 2: PROTOCOL, 3: 1,
                    })
                    self.assertEqual(fields(request), {1: path.encode("utf-8")})
                    header = uint(1, 0) + uint(2, status)
                    if status:
                        header += blob(4, b"java.io.IOException") + blob(5, body)
                        payload = delimited(header)
                    else:
                        payload = delimited(header) + delimited(body)
                    packet = struct.pack(">I", len(payload)) + payload
                    # Small writes exercise transport assembly without sharing
                    # any of the MoonBit encoder/decoder implementation.
                    for pos in range(0, len(packet), 3):
                        peer.sendall(packet[pos:pos + 3])
            except BaseException as error:
                failures.append(error)

        worker = threading.Thread(target=serve, daemon=True)
        worker.start()
        try:
            result = subprocess.run(
                ["moon", "run", "cmd/stat", "--target", "native", "--",
                 f"hdfs://127.0.0.1:{port}{path}", "hdfs"],
                cwd=ROOT, capture_output=True, text=True, timeout=60,
            )
            worker.join(timeout=10)
            self.assertFalse(worker.is_alive(), "reference server did not finish")
            if failures:
                raise failures[0]
            return result
        finally:
            server.close()

    def test_stat_found(self):
        file_status = (
            uint(1, 2) + blob(2, b"reference") + uint(3, 1234567890123)
            + blob(4, uint(1, 0o644)) + blob(5, b"hdfs")
            + blob(6, b"users") + uint(7, 100) + uint(8, 200)
        )
        result = self.run_case("/reference", 0, blob(1, file_status))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("length=1234567890123 permission=420 owner=hdfs group=users", result.stdout)

    def test_stat_missing(self):
        result = self.run_case("/missing", 0, b"")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("not found", result.stdout)

    def test_stat_remote_error(self):
        result = self.run_case("/denied", 1, b"denied by reference fixture")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("denied by reference fixture", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
