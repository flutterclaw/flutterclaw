"""proxy.py LISTEN TARGET LOG: passes connections on and writes down what is said.

One line of JSON for each HTTP exchange and each WebSocket message, without
keys. A client that uses the address of the proxy sees what it would see of
the target.
"""
import asyncio, json, re, struct, sys, time

LISTEN, TARGET, LOG = int(sys.argv[1]), int(sys.argv[2]), open(sys.argv[3], "a", buffering=1)
SECRET = re.compile(r"((?:ticket|token|code|state|code_verifier)(?:=|\"\s*:\s*\")|hermes-gateway-ticket\.|(?i:session-token: |bearer ))[\w.~+/=:-]+")
KEPT = ("user-agent", "origin", "host", "sec-websocket-protocol", "content-type", "accept", "x-hermes-session-token", "authorization")
count = 0


def hide(text):
    return SECRET.sub(r"\1***", text)


def log(**fields):
    LOG.write(json.dumps({"at": round(time.time(), 3), **fields}, ensure_ascii=False) + "\n")


class Messages:
    """Reads the messages out of one direction of a WebSocket."""

    def __init__(self, connection, direction):
        self.connection, self.direction, self.bytes, self.message = connection, direction, b"", b""

    def feed(self, chunk):
        self.bytes += chunk
        while len(self.bytes) >= 2:
            first, second = self.bytes[:2]
            size, start = second & 127, 2
            if size > 125:
                start = 4 if size == 126 else 10
                if len(self.bytes) < start:
                    return
                size = int.from_bytes(self.bytes[2:start], "big")
            mask = self.bytes[start:start + 4] if second & 128 else None
            start += 4 if mask is not None else 0
            if len(self.bytes) < start + size:
                return
            data, self.bytes = self.bytes[start:start + size], self.bytes[start + size:]
            if mask:
                long = (mask * (size // 4 + 1))[:size]
                data = (int.from_bytes(data, "big") ^ int.from_bytes(long, "big")).to_bytes(size, "big")
            self.frame(first & 15, first & 128, data)

    def frame(self, kind, ends, data):
        about = {"conn": self.connection, "dir": self.direction}
        if kind == 8:
            return log(**about, close=struct.unpack(">H", data[:2])[0] if len(data) > 1 else None, reason=data[2:].decode("utf8", "replace"))
        if kind > 8:
            return
        self.message += data
        if not ends:
            return
        text, self.message = self.message.decode("utf8", "replace"), b""
        try:
            frame = json.loads(hide(text))
        except ValueError:
            return log(**about, text=hide(text)[:2000])
        params = frame.get("params") if isinstance(frame, dict) else None
        if isinstance(params, dict) and isinstance(params.get("client_env"), dict):
            params["client_env"] = sorted(params["client_env"])  # The CLI sends its whole environment.
        log(**about, frame=frame)


async def pump(reader, writer, seen=None):
    try:
        while chunk := await reader.read(65536):
            if seen:
                seen(chunk)
            writer.write(chunk)
            await writer.drain()
    except OSError:
        pass
    finally:
        writer.close()


async def connection(client, to_client):
    global count
    try:
        head = await client.readuntil(b"\r\n\r\n")
    except (asyncio.IncompleteReadError, OSError):
        return to_client.close()
    count += 1
    number, text = count, head.decode("latin1")
    headers = {k.lower(): v.strip() for k, _, v in (line.partition(":") for line in text.split("\r\n")[1:]) if v}
    is_socket = headers.get("upgrade", "").lower() == "websocket"
    # One request for each connection, and no compressed messages.
    if is_socket:
        text = re.sub(r"(?im)^sec-websocket-extensions:.*\r\n", "", text)
    else:
        text = re.sub(r"(?im)^connection:.*\r\n", "", text).replace("\r\n\r\n", "\r\nConnection: close\r\n\r\n", 1)
    about = {"conn": number, "request": hide(text.split("\r\n")[0].removesuffix(" HTTP/1.1")), "headers": {k: hide(f"{k}: {headers[k]}").split(": ", 1)[1] for k in KEPT if k in headers}}
    try:
        server, to_server = await asyncio.open_connection("127.0.0.1", TARGET)
        to_server.write(text.encode("latin1"))
        if size := int(headers.get("content-length", 0)):
            body = await client.readexactly(size)
            to_server.write(body)
            about["body"] = hide(body[:600].decode("utf8", "replace"))
        await to_server.drain()
        answer = await server.readuntil(b"\r\n\r\n")
    except (OSError, asyncio.IncompleteReadError):
        log(**about, status=0)
        return to_client.close()
    status = int(answer.split(b" ", 2)[1])
    refusal = []
    log(**about, status=status)
    to_client.write(answer)
    opened = is_socket and status == 101

    def failed(chunk):
        if not refusal:
            refusal.append(1)
            log(conn=number, refused=status, body=chunk[-600:].decode("utf8", "replace"))

    await asyncio.gather(
        pump(client, to_server, Messages(number, "c2s").feed if opened else None),
        pump(server, to_client, Messages(number, "s2c").feed if opened else failed if status >= 400 else None),
    )
    if opened:
        log(conn=number, ended=True)


async def main():
    async with await asyncio.start_server(connection, "0.0.0.0", LISTEN, limit=2**24) as server:
        await server.serve_forever()


asyncio.run(main())
