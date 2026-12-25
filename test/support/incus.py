"""Stands in for Incus in test/apply.sh, and knows one request.

  incus.py SOCKET

Every request is added to /tmp/requests. If there is a script /tmp/incus, that runs and
answers instead.
"""
import json, os, socket, subprocess, sys

listener = socket.socket(socket.AF_UNIX)
listener.bind(sys.argv[1])
os.chmod(sys.argv[1], 0o660)
listener.listen()
names = ["other-project", "default", "empty%20one"]
while True:
    client = listener.accept()[0]
    request = client.recv(65536).decode().split("\r\n")[0]
    with open("/tmp/requests", "a") as log:
        log.write(request + "\n")
    if os.path.exists("/tmp/incus"):
        client.sendall(subprocess.run(["bash", "/tmp/incus"], capture_output=True).stdout)
    else:
        body = json.dumps({"type": "sync", "metadata": [f"/1.0/projects/{name}" for name in names]})
        client.sendall(f"HTTP/1.0 200 OK\r\nContent-Length: {len(body)}\r\n\r\n{body}".encode())
    client.close()
