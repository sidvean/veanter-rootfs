#!/usr/bin/env python3
import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path


REPOSITORY = "sidvean/veanter-rootfs"
ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "dist"
ARCH = "arm64-v8a"
ROOTFS_NAME = "veanter-rootfs-arm64.tar.xz"
NATIVE_LIBRARIES = (
    "libveanter_pty.so",
    "libproot.so",
    "libproot-loader.so",
)


def file_metadata(path: Path) -> tuple[str, int]:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest(), path.stat().st_size


def main() -> None:
    if len(sys.argv) != 2 or not sys.argv[1]:
        raise SystemExit("Usage: generate_manifest.py <release-tag>")
    tag = sys.argv[1]
    rootfs = DIST / ROOTFS_NAME
    library_dir = DIST / ARCH
    paths = [rootfs, *(library_dir / name for name in NATIVE_LIBRARIES)]
    missing = [str(path) for path in paths if not path.is_file()]
    if missing:
        raise SystemExit("Missing release artifact(s): " + ", ".join(missing))

    base_url = f"https://github.com/{REPOSITORY}/releases/download/{tag}"
    rootfs_sha, rootfs_size = file_metadata(rootfs)
    manifest = {
        "version": tag,
        "url": f"{base_url}/{ROOTFS_NAME}",
        "sha256": rootfs_sha,
        "sizeBytes": rootfs_size,
        "built_at": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
        "arch": ARCH,
        "min_free_bytes": 367001600,
        "rootfs": {
            "filename": ROOTFS_NAME,
            "url": f"{base_url}/{ROOTFS_NAME}",
            "sha256": rootfs_sha,
            "size_bytes": rootfs_size,
        },
        "native_libs": [],
    }
    for name in NATIVE_LIBRARIES:
        path = library_dir / name
        digest, size = file_metadata(path)
        manifest["native_libs"].append(
            {
                "name": name,
                "filename": name,
                "url": f"{base_url}/{name}",
                "sha256": digest,
                "size_bytes": size,
            }
        )

    manifest_path = DIST / "veanter.json"
    manifest_path.write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    checksum_paths = [*paths, manifest_path]
    (DIST / "SHA256SUMS.txt").write_text(
        "".join(
            f"{file_metadata(path)[0]}  {path.name}\n"
            for path in checksum_paths
        ),
        encoding="utf-8",
    )
    print(f"Generated {manifest_path} and {DIST / 'SHA256SUMS.txt'}")


if __name__ == "__main__":
    main()
