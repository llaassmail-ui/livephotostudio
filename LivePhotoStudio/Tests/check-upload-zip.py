#!/usr/bin/env python3
"""Verifies the uploadable zip contains exactly the current source files.

A stale zip is a real delivery bug: the user would upload old code and the cloud build would
reflect a version that no longer matches this workspace. Skips (exit 0) when the repository
root is not reachable, which is the case when only the project directory is mounted.
"""
import argparse
import os
import sys
import zipfile



def expected_entries(repo_root):
    """Maps every source file to its CRC32, so content drift is detected, not just renames."""
    import zlib

    excluded_dirs = {".build", ".swiftpm", "DerivedData", "Generated", "build", "ipa"}
    excluded_suffixes = (".xcresult", ".log", ".ipa")
    entries = {}

    def record(full_path, arc_name):
        with open(full_path, "rb") as handle:
            entries[arc_name] = zlib.crc32(handle.read()) & 0xFFFFFFFF

    readme = os.path.join(repo_root, "README.md")
    if os.path.isfile(readme):
        record(readme, "README.md")
    for sub in (".github", "LivePhotoStudio"):
        base = os.path.join(repo_root, sub)
        if not os.path.isdir(base):
            continue
        for dirpath, dirnames, filenames in os.walk(base):
            dirnames[:] = [d for d in dirnames if d not in excluded_dirs]
            for name in filenames:
                if name.endswith(excluded_suffixes):
                    continue
                full = os.path.join(dirpath, name)
                rel = os.path.relpath(full, repo_root).replace("\\", "/")
                record(full, rel)
    return entries


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", default=None)
    args = parser.parse_args()
    repo_root = args.repo_root or os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    zip_path = os.path.join(repo_root, "LivePhotoStudio-repo-upload.zip")

    if not os.path.isdir(os.path.join(repo_root, "LivePhotoStudio")):
        print("UPLOAD_ZIP_CHECK_SKIP (project directory not visible from here)")
        return 0
    if not os.path.isfile(zip_path):
        # The zip is a convenience artifact, not a build input. Uploading only the folders is
        # the documented route, so a missing zip must not fail the build. If it IS present,
        # it must match the sources or the user would ship stale code.
        print("UPLOAD_ZIP_CHECK_SKIP (no LivePhotoStudio-repo-upload.zip in this checkout)")
        return 0

    expected = expected_entries(repo_root)
    with zipfile.ZipFile(zip_path) as archive:
        actual = {info.filename: (info.CRC & 0xFFFFFFFF) for info in archive.infolist()}

    missing = sorted(set(expected) - set(actual))
    extra = sorted(set(actual) - set(expected))
    changed = sorted(n for n in set(expected) & set(actual) if expected[n] != actual[n])

    if missing or extra or changed:
        print("UPLOAD_ZIP_CHECK_FAIL (zip is out of date)")
        for name in missing:
            print("  missing from zip:", name)
        for name in extra:
            print("  stale in zip:", name)
        for name in changed:
            print("  content differs:", name)
        print("  run: python3 LivePhotoStudio/Tests/make-upload-zip.py")
        return 1

    print(f"UPLOAD_ZIP_CHECK_PASS ({len(actual)} files match sources and contents)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
