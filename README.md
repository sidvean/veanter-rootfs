# veanter-rootfs

This repository builds release assets for Codevean's embedded Android
arm64-v8a Linux terminal. A release contains:

- `veanter-rootfs-arm64.tar.xz`: a minimal Debian Bookworm arm64 root filesystem.
- `libveanter_pty.so`, `libproot.so`, and `libproot-loader.so`: native arm64
  libraries packaged under `dist/arm64-v8a/` during the build.
- `veanter.json`: versioned asset URLs, SHA-256 checksums, sizes, architecture,
  build timestamp, and the minimum free-space requirement.
- `SHA256SUMS.txt`: checksums for the rootfs, native libraries, and manifest.

## Build and verify

The GitHub Actions workflow builds and publishes assets when a `v*` tag is
pushed, or when manually dispatched with a release tag. Pull requests build
and verify the assets without publishing a release. It uses the built-in
`GITHUB_TOKEN`; no custom secrets are required.

The build requires Android NDK r28 or newer and Android build-tools with
`zipalign`, plus Docker Buildx with QEMU for the arm64 rootfs image.

From the repository root, run:

```sh
scripts/build_pty.sh
scripts/build_proot.sh
scripts/build_rootfs.sh
scripts/verify_16kb.sh
python3 scripts/generate_manifest.py v0.1.0
```

All three shared libraries are linked with a maximum ELF page size of 16 KB.
`scripts/verify_16kb.sh` checks every `PT_LOAD` segment with NDK
`llvm-readelf` and checks a temporary uncompressed `lib/arm64-v8a/` archive
with Android build-tools `zipalign -v -c -P 16 4`.

## Manifest schema

`veanter.json` is UTF-8 JSON containing these fields:

| Field | Type | Description |
| --- | --- | --- |
| `version` | string | Release tag |
| `built_at` | string | Build time in ISO-8601 UTC |
| `arch` | string | `arm64-v8a` |
| `min_free_bytes` | integer | Minimum free storage (`367001600`) |
| `rootfs` | object | `filename`, release `url`, `sha256`, and `size_bytes` for the Debian tarball |
| `native_libs` | array | One object per native library with `name`, `filename`, release `url`, `sha256`, and `size_bytes` |

The manifest's download links use the GitHub Releases URL for its `version`.
The checksums and byte sizes are computed from the exact files included in
that release.