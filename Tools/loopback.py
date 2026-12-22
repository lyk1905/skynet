"""Loopback-only diagnostic origin + proxy. No user-supplied destination is dialled."""
import asyncio
import secrets
import struct
import sys


async def origin(reader, writer):
    request = await reader.readuntil(b"\r\n\r\n")
    nonce = secrets.token_hex(8).encode()
    body = b"skynet-origin-" + nonce
    response = (b"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: "
                + str(len(body)).encode() + b"\r\n\r\n" + body)
    print("Origin:", request.split(b"\r\n")[0].decode(), "response:", body.decode())
    writer.write(response)
    await writer.drain()
    writer.close()


async def run(mode):
    done = asyncio.Event()
    server = await asyncio.start_server(origin, "127.0.0.1", 0)
    port = server.sockets[0].getsockname()[1]

    async def proxy(reader, writer):
        try:
            if mode == "http":
                header = await reader.readuntil(b"\r\n\r\n")
                assert header.startswith(b"CONNECT 192.0.2.10:8080 HTTP/")
                accepted = b"HTTP/1.1 200 Connection established\r\n\r\n"
            else:
                version, count = await reader.readexactly(2)
                methods = await reader.readexactly(count)
                assert version == 5 and 0 in methods
                writer.write(b"\x05\x00")
                connect = await reader.readexactly(10)
                assert connect == bytes([5, 1, 0, 1, 192, 0, 2, 10]) + struct.pack("!H", 8080)
                if mode == "reject":
                    print("SOCKS5 CONNECT denied; no origin connection")
                    writer.write(b"\x05\x02\x00\x01" + bytes(6))
                    await writer.drain()
                    return
                accepted = b"\x05\x00\x00\x01\x7f\x00\x00\x01" + struct.pack("!H", port)
            print(f"{mode} CONNECT 192.0.2.10:8080 -> local origin")
            upstream, peer = await asyncio.open_connection("127.0.0.1", port)
            writer.write(accepted)
            request = await reader.readuntil(b"\r\n\r\n")
            peer.write(request)
            await peer.drain()
            response = await upstream.read()
            writer.write(response)
            await writer.drain()
            peer.close()
            print(f"Proxy payload: up={len(request)} down={len(response)}")
        finally:
            writer.close()
            done.set()

    proxy_server = await asyncio.start_server(proxy, "127.0.0.1", 18081)
    print(f"Ready: {mode} on 127.0.0.1:18081", flush=True)
    async with server, proxy_server:
        await asyncio.wait_for(done.wait(), 120)
    print("Closed")


if __name__ == "__main__":
    assert sys.argv[1] in ("socks5", "http", "reject")
    asyncio.run(run(sys.argv[1]))
