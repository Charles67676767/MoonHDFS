"""Controlled acknowledgement loss against a real HDFS cluster."""
import getpass
import socket
import struct
import threading
import time
from urllib.parse import urlsplit

from reference_server import receive, receive_frame, split_messages, fields, varint, delimited
from reference_read import receive_delimited


def replace_field(data, number, transform):
    from reference_server import read_varint
    out, pos, changed = bytearray(), 0, False
    while pos < len(data):
        begin = pos
        key, pos = read_varint(data, pos)
        wire = key & 7
        if wire == 0:
            value, end = read_varint(data, pos)
        elif wire == 2:
            size, start = read_varint(data, pos)
            end, value = start + size, data[start:start + size]
        elif wire in {1, 5}:
            end, value = pos + (8 if wire == 1 else 4), None
        else:
            raise ValueError("unexpected proxy wire type")
        if key >> 3 == number and not changed:
            value = transform(value)
            out.extend(varint(key) + (delimited(value) if wire == 2 else varint(value)))
            changed = True
        else:
            out.extend(data[begin:end])
        pos = end
    if not changed:
        raise ValueError(f"missing proxy field {number}")
    return bytes(out)


class LossProxy:
    def __init__(self, cluster, phase):
        self.phase, self.cluster = phase, cluster
        endpoint = urlsplit(cluster.uri)
        self.address = endpoint.hostname, endpoint.port
        self.listener, self.data_listener = self.listen(), self.listen()
        self.uri = f"hdfs://127.0.0.1:{self.listener.getsockname()[1]}"
        self.stop = threading.Event()
        self.dropped = threading.Event()
        self.errors, self.workers, self.peers = [], [], []
        self.allocations = 0
        self.target = None

    @staticmethod
    def listen():
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        listener.listen(8)
        listener.settimeout(0.2)
        return listener

    def start(self):
        for listener, handler in [(self.listener, self.namenode), (self.data_listener, self.datanode)]:
            def accept(listener=listener, handler=handler):
                while not self.stop.is_set():
                    try:
                        peer, _ = listener.accept()
                    except socket.timeout:
                        continue
                    self.peers.append(peer)
                    def run(peer=peer):
                        try:
                            with peer:
                                peer.settimeout(10)
                                handler(peer)
                        except (EOFError, ConnectionResetError, BrokenPipeError):
                            pass
                        except BaseException as error:
                            if not self.stop.is_set():
                                self.errors.append(error)
                    worker = threading.Thread(target=run, daemon=True)
                    worker.start()
                    self.workers.append(worker)
            worker = threading.Thread(target=accept, daemon=True)
            worker.start()
            self.workers.append(worker)
        return self

    def namenode(self, peer):
        with socket.create_connection(self.address, timeout=10) as upstream:
            upstream.sendall(receive(peer, 7))
            context = receive_frame(peer)
            upstream.sendall(struct.pack(">I", len(context)) + context)
            while True:
                request = receive_frame(peer)
                method = fields(split_messages(request)[1])[1]
                upstream.sendall(struct.pack(">I", len(request)) + request)
                response = receive_frame(upstream)
                messages = split_messages(response)
                if method == b"complete" and self.phase.startswith("complete") and len(messages) == 2:
                    if fields(messages[1]).get(1) == 1:
                        self.dropped.set()
                        if self.phase.endswith("timeout"):
                            self.stop.wait(10)
                        return
                if method == b"addBlock":
                    self.allocations += 1
                    if self.phase.startswith("ack") and len(messages) == 2:
                        def node_id(value):
                            original = fields(value)
                            self.target = original[1].decode(), original[4]
                            return replace_field(value, 4, lambda _: self.data_listener.getsockname()[1])
                        body = replace_field(messages[1], 1, lambda block:
                            replace_field(block, 3, lambda node: replace_field(node, 1, node_id)))
                        response = delimited(messages[0]) + delimited(body)
                peer.sendall(struct.pack(">I", len(response)) + response)

    def datanode(self, peer):
        if self.target is None:
            raise AssertionError("missing DataNode target")
        with socket.create_connection(self.target, timeout=10) as upstream:
            upstream.sendall(receive(peer, 3))
            upstream.sendall(delimited(receive_delimited(peer)))
            peer.sendall(delimited(receive_delimited(upstream)))
            prefix = receive(peer, 6)
            size, header = struct.unpack(">IH", prefix)
            upstream.sendall(prefix + receive(peer, size + header - 4))
            # The real three-node pipeline accepted this packet; lose its reply.
            receive_delimited(upstream)
            self.dropped.set()
            if self.phase.endswith("timeout"):
                self.stop.wait(10)

    def close(self):
        self.stop.set()
        for peer in self.peers:
            try:
                peer.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            peer.close()
        for worker in self.workers:
            worker.join(2)
        self.listener.close()
        self.data_listener.close()
        if self.errors:
            raise self.errors[0]


def check_uncertain_writes(cluster):
    user = getpass.getuser()
    source = cluster.root / "uncertain-source.bin"
    source.write_bytes(b"verified pipeline data")
    for phase in ["ack", "ack-timeout", "complete", "complete-timeout"]:
        proxy = LossProxy(cluster, phase).start()
        path = f"/moonhdfs-test/uncertain-{phase}"
        try:
            started = time.monotonic()
            result = cluster.cli("put", proxy.uri + path, user, source, "--timeout-ms", 2000, ok=False)
            if phase.endswith("timeout") and time.monotonic() - started > 5:
                raise AssertionError("write operation did not observe its timeout")
            if not proxy.dropped.is_set() or proxy.allocations != 1:
                raise AssertionError("fault was not injected or write was retried")
            if b"Uploaded" in result.stdout:
                raise AssertionError("unconfirmed write reported success")
            if phase.startswith("complete") and cluster.reference("dfs", "-cat", path).stdout != source.read_bytes():
                raise AssertionError("completion loss did not leave the expected completed file")
            cluster.checks.append({"case": f"E04-lost-{phase}", "passed": True})
        finally:
            proxy.close()
            cluster.reference("dfs", "-rm", "-skipTrash", path, check=False)
