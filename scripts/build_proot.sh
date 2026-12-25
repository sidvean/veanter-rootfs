#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
NDK_ROOT="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"

if [[ -z "$NDK_ROOT" && -n "$SDK_ROOT" && -d "$SDK_ROOT/ndk" ]]; then
    NDK_ROOT="$(find "$SDK_ROOT/ndk" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n 1)"
fi
if [[ -z "$NDK_ROOT" || ! -f "$NDK_ROOT/source.properties" ]]; then
    echo "Set ANDROID_NDK_HOME to Android NDK r28 or newer." >&2
    exit 1
fi

NDK_MAJOR="$(sed -n 's/^Pkg.Revision[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p' \
    "$NDK_ROOT/source.properties")"
if [[ -z "$NDK_MAJOR" || "$NDK_MAJOR" -lt 28 ]]; then
    echo "Android NDK r28 or newer is required (found ${NDK_MAJOR:-unknown})." >&2
    exit 1
fi

TOOLCHAIN="$NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin"
CC="$TOOLCHAIN/aarch64-linux-android24-clang"
if [[ ! -x "$CC" ]]; then
    echo "Android NDK arm64 clang not found: $CC" >&2
    exit 1
fi

PROOT_TAG="v5.1.107.105"
PROOT_COMMIT="313522956f1b189a231ae26e06b345c323eb8f44"
TALLOC_VERSION="2.6.0"
TALLOC_SHA256="26e4cfaaf37ef924b453079fcc08ef5deb612caf6579b11fe29ebedd6f60d93d"
DOLLAR_ESCAPE='\$'
BUILD_DIR="${TMPDIR:-/tmp}/veanter-proot-build"
SOURCE_DIR="$BUILD_DIR/proot"
TALLOC_DIR="$BUILD_DIR/talloc-$TALLOC_VERSION"
PREFIX="$BUILD_DIR/prefix"
OUTPUT_DIR="$ROOT_DIR/dist/arm64-v8a"
mkdir -p "$BUILD_DIR" "$PREFIX/include" "$PREFIX/lib" "$OUTPUT_DIR"
rm -rf "$SOURCE_DIR" "$TALLOC_DIR"

git init -q "$SOURCE_DIR"
git -C "$SOURCE_DIR" remote add origin https://github.com/termux/proot.git
git -C "$SOURCE_DIR" fetch --quiet --depth 1 origin "refs/tags/$PROOT_TAG"
git -C "$SOURCE_DIR" checkout --quiet --detach FETCH_HEAD
if [[ "$(git -C "$SOURCE_DIR" rev-parse HEAD)" != "$PROOT_COMMIT" ]]; then
    echo "PRoot tag $PROOT_TAG no longer matches the pinned commit." >&2
    exit 1
fi
ASHMEM_MEMFD_SOURCE="$SOURCE_DIR/src/extension/ashmem_memfd/ashmem_memfd.c"
if ! grep -Fqx '#include <string.h>' "$ASHMEM_MEMFD_SOURCE"; then
    sed -i '/^#include <stdlib.h>$/a #include <string.h>' "$ASHMEM_MEMFD_SOURCE"
fi
if ! grep -Fqx '#include <string.h>' "$ASHMEM_MEMFD_SOURCE"; then
    echo "Could not add the string header to the PRoot ashmem extension." >&2
    exit 1
fi
sed -i "/^LOADER_LDFLAGS${DOLLAR_ESCAPE}1 +=/s/$/ -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -Wl,-z,relro -Wl,-z,now/" \
    "$SOURCE_DIR/src/GNUmakefile"
if ! grep -Fq -- '-Wl,-z,max-page-size=16384' "$SOURCE_DIR/src/GNUmakefile"; then
    echo "Could not add 16 KB alignment flags to the PRoot loader build." >&2
    exit 1
fi

TALLOC_ARCHIVE="$BUILD_DIR/talloc-$TALLOC_VERSION.tar.gz"
curl --fail --location --silent --show-error \
    "https://www.samba.org/ftp/talloc/talloc-$TALLOC_VERSION.tar.gz" \
    -o "$TALLOC_ARCHIVE"
echo "$TALLOC_SHA256  $TALLOC_ARCHIVE" | sha256sum --check --status
mkdir -p "$TALLOC_DIR"
tar -xzf "$TALLOC_ARCHIVE" --strip-components=1 -C "$TALLOC_DIR"

cat > "$TALLOC_DIR/cross-answers.txt" <<'EOF'
Checking uname sysname type: "Linux"
Checking uname machine type: "dontcare"
Checking uname release type: "dontcare"
Checking uname version type: "dontcare"
Checking simple C program: OK
building library support: OK
Checking for large file support: OK
Checking for -D_FILE_OFFSET_BITS=64: OK
Checking for WORDS_BIGENDIAN: OK
Checking for C99 vsnprintf: OK
Checking for HAVE_SECURE_MKSTEMP: OK
rpath library support: OK
-Wl,--version-script support: FAIL
Checking correct behavior of strtoll: OK
Checking correct behavior of strptime: OK
Checking for HAVE_IFACE_GETIFADDRS: OK
Checking for HAVE_IFACE_IFCONF: OK
Checking for HAVE_IFACE_IFREQ: OK
Checking getconf LFS_CFLAGS: OK
Checking for large file support without additional flags: OK
Checking for working strptime: OK
Checking for HAVE_SHARED_MMAP: OK
Checking for HAVE_MREMAP: OK
Checking for HAVE_INCOHERENT_MMAP: OK
Checking getconf large file support flags work: OK
EOF

export CC="$CC" AR="$TOOLCHAIN/llvm-ar" RANLIB="$TOOLCHAIN/llvm-ranlib"
export CFLAGS="--target=aarch64-linux-android24 -fPIC -O2"
export LDFLAGS="--target=aarch64-linux-android24"
(
    cd "$TALLOC_DIR"
    ./configure --prefix="$PREFIX" --disable-rpath --disable-python \
        --cross-compile --cross-answers=cross-answers.txt
    make -j"$(getconf _NPROCESSORS_ONLN)"
    ar t bin/default/libtalloc.a >/dev/null 2>&1 || \
        "$AR" rcs bin/default/libtalloc.a bin/default/talloc*.o
    install -m 644 talloc.h "$PREFIX/include/talloc.h"
    install -m 644 bin/default/libtalloc.a "$PREFIX/lib/libtalloc.a"
)

# The standalone talloc archive references Samba libreplace's explicit wipe
# helper, but its archive is not part of libtalloc.a. Compile the small upstream
# compatibility implementation into the PRoot link instead of dropping it.
cat > "$BUILD_DIR/rep_memset_explicit.c" <<'EOF'
#include <stddef.h>
#include <string.h>

void *rep_memset_explicit(void *block, int c, size_t size)
{
    void *ptr = memset(block, c, size);
    __asm__ volatile("" : : "g"(block) : "memory");
    return ptr;
}
EOF
"$CC" --target=aarch64-linux-android24 -fPIC -O2 \
    -c "$BUILD_DIR/rep_memset_explicit.c" \
    -o "$BUILD_DIR/rep_memset_explicit.o"

LINK_FLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 -Wl,-z,relro -Wl,-z,now"
(
    cd "$SOURCE_DIR/src"
    make clean
    make -j"$(getconf _NPROCESSORS_ONLN)" \
        CC="$CC" \
        STRIP="$TOOLCHAIN/llvm-strip" \
        OBJDUMP="$TOOLCHAIN/llvm-objdump" \
        OBJCOPY="$TOOLCHAIN/llvm-objcopy" \
        CPPFLAGS="-D_FILE_OFFSET_BITS=64 -D_GNU_SOURCE -I. -I$SOURCE_DIR/src -I$PREFIX/include" \
        CFLAGS="--target=aarch64-linux-android24 -fPIE -O2 -Wall -Wextra" \
        LDFLAGS="-pie $BUILD_DIR/rep_memset_explicit.o -L$PREFIX/lib -Wl,-Bstatic -ltalloc -Wl,-Bdynamic $LINK_FLAGS" \
        HAS_LOADER_32BIT= \
        proot loader/loader
)

cp "$SOURCE_DIR/src/proot" "$OUTPUT_DIR/libproot.so"
cp "$SOURCE_DIR/src/loader/loader" "$OUTPUT_DIR/libproot-loader.so"
