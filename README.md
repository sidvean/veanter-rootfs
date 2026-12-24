# veanter-rootfs

Build pipeline for **Veanter** (Codevean's embedded `arm64-v8a` Debian `bookworm` Linux terminal).

## Artifacts Published to GitHub Releases
- `libveanter_pty.so` — Native C POSIX PTY JNI helper (`com.sidvean.codevean.veanter.nativebridge.VeanterPtyBridge`), compiled with NDK r28+ and 16 KB page alignment.
- `libproot.so`, `libproot-loader.so`, `libtalloc.so` — Prebuilt Termux `aarch64` PRoot runtime libraries (packaged as `lib*.so` for Android 15/16 W^X compliance).
- `veanter-rootfs-arm64.tar.xz` — Minimal Debian `bookworm` `arm64` `glibc` rootfs (~25–35 MB compressed) with `/workspace` mountpoint and `apt --no-install-recommends` defaults.
- `veanter.json` — Release manifest consumed by Codevean with download URLs, SHA-256 hashes, byte sizes, and `min_free_bytes`.
- `SHA256SUMS.txt` — Standard checksum list for all release files.

## Verification
Every build runs `scripts/verify_16kb.sh`, checking:
1. `llvm-readelf -l` on every `*.so` file (`PT_LOAD` alignment >= `0x4000` / 16 KB).
2. `zipalign -v -c -P 16 4` on an uncompressed `lib/arm64-v8a/` zip package.

## How to Run
1. Upload/commit these files to the root of `sidvean/veanter-rootfs`.
2. Ensure **Settings → Actions → General → Workflow permissions** is set to **Read and write permissions**.
3. Open **Actions → Build Veanter Assets → Run workflow** (`release_tag`: `v0.1.0`).
