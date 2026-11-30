#!/usr/bin/env python3
"""Regenerates the uploadable repository zip from the current sources.

The zip is the artifact a non-technical user actually uploads, so a stale copy would silently
ship old code. Run this after any source change; `check-upload-zip.py` verifies it matches.
"""
import argparse
import os
import sys
import zipfile

EXCLUDED_DIRS = {".build", ".swiftpm", "DerivedData", "Generated", "build", "ipa"}
EXCLUDED_SUFFIXES = (".xcresult", ".log", ".ipa")


def collect(base):
    """All files under base, skipping build output and caches, with forward-slash paths."""
    found = []
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = [d for d in dirnames if d not in EXCLUDED_DIRS]
        for name in filenames:
            if name.endswith(EXCLUDED_SUFFIXES):
                continue
            full = os.path.join(dirpath, name)
            found.append(os.path.relpath(full, base).replace("\\", "/"))
    return sorted(found)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", default=None,
                        help="repository root containing LivePhotoStudio/ ; defaults to parent of the project dir")
    parser.add_argument("--out", default=None)
    args = parser.parse_args()

    repo_root = args.repo_root or os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    project = os.path.join(repo_root, "LivePhotoStudio")
    out = args.out or os.path.join(repo_root, "LivePhotoStudio-repo-upload.zip")

    if not os.path.isdir(project):
        print(f"project directory not found: {project}")
        return 1

    entries = []
    if os.path.isfile(os.path.join(repo_root, "README.md")):
        entries.append("README.md")
    for sub in (".github", "LivePhotoStudio"):
        base = os.path.join(repo_root, sub)
        if os.path.isdir(base):
            for rel in collect(base):
                entries.append(f"{sub}/{rel}")

    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for rel in entries:
            archive.write(os.path.join(repo_root, rel), rel)

    size = os.path.getsize(out) / 1024
    print(f"wrote {out} ({len(entries)} files, {size:.1f} KB)")
    for required in (".github/workflows/ios-build.yml", "README.md",
                     "LivePhotoStudio/project.yml", "LivePhotoStudio/.gitignore"):
        print(("  OK   " if required in entries else "  MISS "), required)
    return 0 if ".github/workflows/ios-build.yml" in entries else 1


if __name__ == "__main__":
    sys.exit(main())
