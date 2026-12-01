#!/usr/bin/env python3
"""Exercise production framing against a disposable same-user fixture router.

Never opens Codex's real socket or sends a real chat message. Pass the compiled
test_reply_transport binary and a work directory inside this repository.
"""
from pathlib import Path
import json
import os
import socket
import struct
import subprocess
import sys
import threading
import uuid

BINARY, WORK = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
OWNER, CLIENT = str(uuid.uuid4()), str(uuid.uuid4())
THREAD = "00000000-0000-4000-8000-000000000001"
MESSAGE = "00000000-0000-4000-8000-000000000099"


def exact(stream, count):
    result = bytearray()
    while len(result) < count:
        block = stream.recv(count - len(result))
        if not block:
            raise EOFError()
        result.extend(block)
    return result


def read(stream):
    length, = struct.unpack("<I", exact(stream, 4))
    assert 0 < length < 100000
    return json.loads(exact(stream, length))


def write(stream, value):
    data = json.dumps(value).encode()
    # Fragment headers and bodies to exercise exact, nonblocking IO.
    encoded = struct.pack("<I", len(data)) + data
    for start in range(0, len(encoded), 31):
        stream.sendall(encoded[start:start + 31])


def run(name, host="local", state="idle"):
    path = WORK / "wire.sock"
    path.unlink(missing_ok=True)
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(str(path))
    os.chmod(path, 0o644 if name == "unsafe" else 0o600)
    server.listen(1)
    server.settimeout(2)
    captured, failures = [], []

    def router():
        try:
            if name == "unsafe":
                try:
                    server.accept()
                    raise AssertionError("Unsafe endpoint must not be contacted")
                except socket.timeout:
                    return
            stream, _ = server.accept()
            with stream:
                stream.settimeout(3)
                if name == "unsupported":
                    assert stream.recv(4) == b"", "Unsupported peer receives no handshake"
                    return
                while True:
                    packet = read(stream)
                    captured.append(packet)
                    method = packet["method"]
                    failure = None
                    continue_to_start = False
                    assert packet["type"] == "request"
                    if method == "initialize":
                        assert packet["version"] == 0
                        assert packet["params"] == {"clientType": "cofish"}
                        result = {"clientId": CLIENT}
                        # Incoming discovery is always declined; never claim ownership.
                        write(stream, {"type": "client-discovery-request", "requestId": "fixture-discovery"})
                        assert read(stream) == {"type": "client-discovery-response", "requestId": "fixture-discovery", "response": {"canHandle": False}}
                    elif method == "thread-owner-discovery":
                        assert packet["version"] == 1
                        assert packet["params"] == {"hostId": host, "conversationId": THREAD}
                        result = {"supportsUntrustedAppInput": True}
                    elif method == "thread-follower-read-model-settings":
                        assert packet["targetClientId"] == OWNER
                        assert packet["version"] == (1 if host == "local" else 2)
                        assert packet.get("hostId", "local") == host
                        result = {"settings": {"resumeState": "resumed", "mode": "default", "threadSource": "user", "model": "fixture"}}
                        if name == "unloaded":
                            result["settings"]["resumeState"] = "needs_resume"
                    elif method in ("thread-follower-steer-turn", "thread-follower-start-turn"):
                        assert packet["targetClientId"] == OWNER
                        steering = method == "thread-follower-steer-turn"
                        assert packet["version"] == (1 if steering else 2) + (host != "local")
                        assert packet.get("hostId", "local") == host
                        params = packet["params"]
                        assert params["conversationId"] == THREAD
                        data = params if steering else params["turnStart"]["request"]
                        restore = params["restoreMessage"] if steering else params["turnStart"]["context"]["restoreMessage"]
                        assert data["clientUserMessageId"] == MESSAGE
                        assert data["input"] == [{"type": "text", "text": "fixture message", "text_elements": []}]
                        assert restore["id"] == MESSAGE and restore["text"] == "fixture message"
                        assert restore["context"]["workspaceRoots"] == []
                        assert restore["createdAt"] > 0
                        assert "expectedTurnId" not in data, "The owner resolves its real active turn"
                        if steering:
                            assert params["attachments"] == []
                        else:
                            assert params["turnStart"]["context"]["inheritThreadSettings"] is True
                            assert params["turnStart"]["context"]["useUserMessageAdmission"] is False, "Never enable unavailable addUserMessage extension"
                            assert data["threadId"] == THREAD
                        result = {"result": {"turnId": "fixture-turn"} if steering else {"turn": {"id": "fixture-turn", "status": "inProgress"}}}
                        if name in ("disconnect", "start-disconnect") and (not steering or name == "disconnect"):
                            return
                        if name in ("malformed", "start-malformed") and (not steering or name == "malformed"):
                            result = {"result": None}
                        elif steering and name == "reject":
                            failure = "no-handler-for-request"
                        elif steering and name == "timeout":
                            failure = "request-timeout"
                        elif steering and name == "different-thread":
                            failure = "Cannot steer conversation other-thread because its active turn already ended"
                        elif steering and name not in ("disconnect", "malformed", "broadcast") and state == "idle":
                            failure = f"Cannot steer conversation {THREAD} because its active turn already ended"
                            continue_to_start = True
                    else:
                        raise AssertionError(method)
                    response = {"type": "response", "requestId": packet["requestId"], "method": method, "resultType": "success", "handledByClientId": OWNER, "result": result}
                    if failure:
                        # Match the actual desktop client/router: errors omit
                        # BOTH method and handledByClientId. This was missed328.
                        response = {"type": "response", "requestId": packet["requestId"], "resultType": "error", "error": failure}
                    if name == "wrongowner" and method == "thread-follower-read-model-settings":
                        response["handledByClientId"] = str(uuid.uuid4())
                    if name == "broadcast" and method == "thread-follower-steer-turn":
                        data = b"x" * (2 * 1024 * 1024 + 1)
                        stream.sendall(struct.pack("<I", len(data)) + data)
                    write(stream, response)
                    if method in ("thread-follower-steer-turn", "thread-follower-start-turn") and not continue_to_start or name in ("unloaded", "wrongowner") and method == "thread-follower-read-model-settings":
                        assert stream.recv(4) == b"", "No automatic retry/fallback RPC"
                        return
        except Exception as error:
            failures.append(repr(error))
        finally:
            server.close()

    thread = threading.Thread(target=router)
    thread.start()
    args = [str(BINARY), str(path), host, "send"]
    if name == "unsupported":
        args += ["unsupported"]
    process = subprocess.run(args, check=True, capture_output=True, text=True, timeout=10)
    thread.join(5)
    assert not thread.is_alive() and not failures, (name, failures)
    result = json.loads(process.stdout)
    assert result["accepted"] == (name in ("accepted", "broadcast")), (name, result)
    assert result["unknown"] == (name in ("disconnect", "malformed", "timeout", "different-thread", "start-disconnect", "start-malformed")), (name, result)
    if name == "reject":
        assert result["error"] == 5, "Bare explicit rejection must not become malformed/unknown"
    expected = 0 if name in ("unsafe", "unsupported") else 3 if name in ("unloaded", "wrongowner") else 5 if name in ("start-disconnect", "start-malformed") or name == "accepted" and state == "idle" else 4
    assert len(captured) == expected, (name, captured)
    path.unlink()
    return {"case": name, "host": host, "state": state, "request_count": len(captured), **result}


results = [run("accepted"), run("accepted", state="working"), run("accepted", host="ssh:fixture"), run("accepted", host="ssh:fixture", state="working"), run("broadcast")]
results += [run(name) for name in ("unsafe", "unsupported", "unloaded", "wrongowner", "reject", "disconnect", "malformed", "timeout", "different-thread", "start-disconnect", "start-malformed")]
(WORK / "Transport-Tests.json").write_text(json.dumps(results, indent=2) + "\n")
print(f"PASS: {len(results)} fixture transport cases; zero real Codex messages")
