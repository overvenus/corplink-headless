# Apple container runtime (macOS)

[Apple container](https://github.com/apple/container) runs each Linux container
in its own lightweight VM through the Virtualization framework. corplink-headless
uses the same multi-arch image as Docker; on Apple silicon the arm64 variant is
selected, which contains the arm64 Feilian service.

Requirements: an Apple silicon Mac, macOS 26 or later (container networking
needs it), the `container` CLI, and a guest kernel with TUN and nf_tables
support (see below).

## Guest kernel

Upgrading the `container` CLI does not necessarily update a default kernel
installed by an earlier version. Kernel 6.12.28 lacks both TUN and nf_tables;
6.18.15, recommended by `container` 0.12.1, has both. With the old kernel the
container exits immediately and `container logs ubuntu` shows:

```text
iptables v1.8.10 (nf_tables): Could not fetch rule set generation id: Invalid argument
```

Install the kernel recommended by your `container` version, then recreate the
container:

```bash
container system kernel set --recommended
make destroy   # also removes the login state, if any
make up COMPANY_CODE=your_company
```

The command downloads a full Kata Containers release (about 600 MB) and
installs only its kernel. It changes the default for all new containers.

## Start

```bash
make up COMPANY_CODE=your_company
```

On macOS `make` selects Apple container automatically. This runs:

```bash
container system start
container run -d --name ubuntu \
  --cap-add NET_ADMIN --cap-add NET_RAW \
  -p 127.0.0.1:8888:8118 -p 127.0.0.1:1088:1080 \
  -e COMPANY_CODE=your_company \
  overvenus/corplink:latest
```

- `NET_ADMIN` lets the Feilian service create its TUN interface and routes.
  `NET_RAW` is needed in addition for the `iptables` NAT rule in `startup.sh`.
- Ports are published on `127.0.0.1` only. The Feilian service also listens on
  `127.0.0.1:31080`/`31443` inside the container for browser quick login; these
  are not published.
- `make` variables: `DEVICE_HOSTNAME` (default `ubuntu`, also the container
  name), `IMAGE` (default `overvenus/corplink:latest`) and `PROXY_BIND`
  (default `127.0.0.1`).

## Container name and device ID

Apple container has no `--hostname` option. The container name is its ID and its
hostname. Without a DMI UUID in the guest, the Feilian service derives part of
its device ID from the hostname and replaces a stored ID that does not match it.
Recreating the container under a different name therefore registers a new
device. Keep `DEVICE_HOSTNAME` stable; `ubuntu` matches the Docker example, so a
device ID moved from a Docker setup stays valid.

## Daily operations

| Task | Command |
| --- | --- |
| Watch login / QR code | `make logs` |
| Service status | `make status` |
| Shell | `make shell` |
| Stop | `make stop` |
| Start again (state kept) | `make start` |
| Remove the container | `make destroy` |

Apple container has no restart policy. After a reboot or logout, run
`make start`. A stopped container keeps its filesystem, including the
Feilian login state; `make destroy` removes it.

## Build through a local HTTP proxy

Set `BUILD_PROXY` to the address of an HTTP or mixed proxy reachable from
the Mac. Use `host:port` or `http://host:port`. For a local proxy, set
`PROXY_PORT` in your shell to its listening port before running the example.
The helper requires Python 3.9 or later.

```bash
container system start
make build BUILD_PROXY="127.0.0.1:$PROXY_PORT"
```

Inside the BuildKit VM, `127.0.0.1` points to the VM itself. The helper starts
the builder, reads its IPv4 address and gateway from the default network,
and listens on a temporary gateway port. Only the builder's IP can use this
relay. The helper forwards connections to the specified proxy and closes
the listener when the build exits.

The host CLI receives the specified proxy in its environment. Dockerfile
`RUN` steps receive the relay address through the standard `HTTP_PROXY` and
`HTTPS_PROXY` build arguments. The default `NO_PROXY` list keeps Go modules
and the arm64 Feilian download on a direct connection. Override the list
with `BUILD_NO_PROXY`, for example to proxy both downloads.

```bash
make build BUILD_PROXY="127.0.0.1:$PROXY_PORT" BUILD_NO_PROXY=localhost,127.0.0.1
```

Omit `BUILD_PROXY` for a normal build. The relay only applies to Apple
container builds and leaves the Mac's proxy settings and image environment
unchanged.

## Private images

Build locally with private files and run that tag:

```bash
make build INCLUDE_PRIVATE=1 IMAGE=corplink:private
make up COMPANY_CODE=your_company IMAGE=corplink:private
```

`private/image` is loaded at startup exactly as under Docker; see
[private image configuration](private-image.md).

## Not yet verified on Apple container

The image is tested under Docker on Linux. With `container` 0.12.1 and kernel
6.18.15, all services start, the `iptables` NAT rule applies, TUN devices can be
created, and the guest exposes no `/sys/class/dmi/id/product_uuid`, so the
device ID follows the hostname. Not exercised yet:

- VPN routing through the Feilian TUN interface.
