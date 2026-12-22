"""Run container build through an HTTP proxy reachable from the Mac."""

import asyncio
import ipaddress
import json
import os
import socket
import subprocess
import sys
from urllib.parse import urlsplit


def parse_proxy(address):
    error = "BUILD_PROXY must be an HTTP proxy address (host:port or http://host:port)"
    if any(c.isspace() for c in address):
        sys.exit(error)
    try:
        proxy = urlsplit(address if "://" in address else "http://" + address)
        port = proxy.port
    except ValueError:
        sys.exit(error)
    if (
        proxy.scheme != "http"
        or not proxy.hostname
        or not port
        or proxy.username is not None
        or proxy.path not in ("", "/")
        or proxy.query
        or proxy.fragment
    ):
        sys.exit(error)
    return proxy


def builder_network():
    subprocess.run(["container", "builder", "start"], check=True)
    status = subprocess.check_output(["container", "builder", "status", "--format", "json"])
    for builder in json.loads(status):
        for net in builder["networks"]:
            if net["network"] == "default" and builder["status"] == "running":
                gateway = ipaddress.IPv4Address(net["ipv4Gateway"])
                address = ipaddress.IPv4Interface(net["ipv4Address"]).ip
                return str(gateway), str(address)
    sys.exit("Expected a running Apple builder on the default IPv4 network")


async def copy_stream(reader, writer):
    while data := await reader.read(65536):
        writer.write(data)
        await writer.drain()
    writer.write_eof()


async def build(target, args):
    local = f"http://{target.netloc}"
    with socket.create_connection((target.hostname, target.port), timeout=3):
        pass
    bypass = os.getenv(
        "BUILD_NO_PROXY", "localhost,127.0.0.1,goproxy.cn,.goproxy.cn,cdn.isealsuite.com"
    )
    # The CLI and builder startup run on the Mac. RUN instructions run in the VM.
    for name, value in (("HTTP_PROXY", local), ("HTTPS_PROXY", local), ("NO_PROXY", bypass)):
        os.environ[name] = os.environ[name.lower()] = value
    gateway, builder = builder_network()

    async def relay(reader, writer):
        try:
            if writer.get_extra_info("peername")[0] != builder:
                return
            remote, upstream = await asyncio.open_connection(target.hostname, target.port)
            try:
                await asyncio.gather(
                    copy_stream(reader, upstream), copy_stream(remote, writer)
                )
            finally:
                upstream.close()
        except ConnectionError as exc:
            print(f"Build proxy connection: {exc.strerror}", file=sys.stderr)
        finally:
            writer.close()

    async with await asyncio.start_server(relay, gateway, 0) as server:
        proxy = f"http://{gateway}:{server.sockets[0].getsockname()[1]}"
        proc = await asyncio.create_subprocess_exec(
            "container", "build",
            "--build-arg", f"HTTP_PROXY={proxy}",
            "--build-arg", f"HTTPS_PROXY={proxy}",
            "--build-arg", f"NO_PROXY={bypass}",
            *args,
        )
        return await proc.wait()


if __name__ == "__main__":
    target = parse_proxy(os.getenv("BUILD_PROXY", ""))
    try:
        sys.exit(asyncio.run(build(target, sys.argv[1:])))
    except subprocess.CalledProcessError as exc:
        sys.exit(exc.returncode)
    except OSError as exc:
        sys.exit(f"Apple build proxy: {exc.strerror}")
