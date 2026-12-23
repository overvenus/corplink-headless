#!/usr/bin/env bash
# Check the Makefile before either runtime can start a real build.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp Makefile "$tmp/"
cd "$tmp"

cat > builder <<'EOF'
#!/bin/sh
echo "$@" > invoked
EOF
chmod +x builder
ln -s builder docker
ln -s builder container
export PATH="$PWD:$PATH"
unset BUILD_PROXY

expect_empty_bundle() {
    if make build RUNTIME="$runtime" INCLUDE_PRIVATE=1 IMAGE=corplink:private >log 2>&1; then
        echo "Unexpected private build success with an empty bundle" >&2
        exit 1
    fi
    test ! -e invoked
    grep -q 'git submodule update --init private' log
}

for runtime in docker container; do
    mkdir "$runtime-test"
    (
        cd "$runtime-test"
        cp ../Makefile .
        make build RUNTIME="$runtime" INCLUDE_PRIVATE=0 >/dev/null
        grep -q 'INCLUDE_PRIVATE=0' invoked
        rm invoked

        mkdir private
        expect_empty_bundle
        mkdir -p private/image/rootfs
        expect_empty_bundle
        touch private/image/.DS_Store private/image/rootfs/.gitkeep
        expect_empty_bundle

        # A local overlay works without Git metadata or runtime.env.
        touch private/image/rootfs/.config
        make build RUNTIME="$runtime" INCLUDE_PRIVATE=1 IMAGE=corplink:private >/dev/null
        grep -q 'INCLUDE_PRIVATE=1' invoked
    )
done
