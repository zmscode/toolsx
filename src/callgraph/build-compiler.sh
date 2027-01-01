#!/bin/sh
# Builds the Zig compiler that `toolsx callgraph` needs: the Zig source with
# zig.patch.
#
# usage: build-compiler.sh [directory]
#
# The compiler goes to <directory>/zig. The default is ~/.local/zig-air.
# Set ZIG to use a `zig` that is not on PATH. The build takes some minutes and
# about 4 GB of memory.
set -eu

version=0.17.1
source_sha256=1e89bf06610b769a8c77676c6c8d54b093a0db60f4891f2f91014829012f0e24
zig=${ZIG:-zig}
directory=${1:-$HOME/.local/zig-air}
here=$(cd "$(dirname "$0")" && pwd)

fail() {
    echo "error: $1" >&2
    exit 1
}

found=$("$zig" version) || fail "cannot run $zig. Set ZIG to the path of zig $version."
[ "$found" = "$version" ] || fail "zig.patch is for Zig $version, and $zig is $found."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "download the source of Zig $version" >&2
curl -fsSL -o "$work/zig.tar.xz" "https://ziglang.org/download/$version/zig-$version.tar.xz"
if command -v sha256sum >/dev/null; then
    sum=$(sha256sum "$work/zig.tar.xz")
else
    sum=$(shasum -a 256 "$work/zig.tar.xz")
fi
[ "${sum%% *}" = "$source_sha256" ] || fail "the downloaded source has the wrong checksum."

tar -xf "$work/zig.tar.xz" -C "$work"
cd "$work/zig-$version"
patch -s -p1 <"$here/zig.patch" >&2

echo "build the compiler" >&2
"$zig" build -Ddebug-extensions=true -Denable-llvm=false -Dversion-string="$version" \
    -Dno-lib --release=safe -j4 -p "$work/out" --cache-dir "$work/cache" >&2

mkdir -p "$directory"
directory=$(cd "$directory" && pwd)
cp "$work/out/bin/zig" "$directory/zig"

# `callgraph --setup` finds the compiler itself.
[ -n "${TOOLSX_SETUP:-}" ] || echo "built. Give it to callgraph with TOOLSX_ZIG_AIR=$directory/zig" >&2
echo "$directory/zig"
