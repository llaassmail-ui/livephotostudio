#!/usr/bin/env python3
"""Checks that the build manifests stay consistent with the files on disk.

A new source file that is missing from Package.swift or parse-check.sh would silently
escape Linux verification, and a stray @main in Tests/ breaks the XCTest target. These are
the mistakes that previously slipped through, so they are checked mechanically here.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
problems = []


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
        return handle.read()


def rel_files(sub, pattern=None):
    directory = os.path.join(ROOT, sub) if sub else ROOT
    names = []
    for entry in sorted(os.listdir(directory)):
        full = os.path.join(directory, entry)
        if not os.path.isfile(full):
            continue
        if pattern and not entry.endswith(pattern):
            continue
        names.append(entry)
    return names


# 1. Raw Swift sources included in the app target (excluding subdirectories).
#    Package.swift legitimately lives in the root, but project.yml must exclude it, or it
#    would be compiled into the app target.
app_names = [n for n in rel_files("", ".swift")]
app_sources = [n for n in app_names if n != "Package.swift"]
project_text = read("project.yml")
if "Package.swift" not in project_text:
    problems.append("project.yml must exclude Package.swift from the app target")

# 2. Every app source must appear in the syntax-parse list.
parse_list = read("Tests/parse-check.sh")
for name in app_sources:
    if name not in parse_list:
        problems.append(f"{name} is not covered by Tests/parse-check.sh")

# 3. Package.swift sources and test sources must exist and be real files.
package = read("Package.swift")
declared = re.findall(r'"([A-Za-z0-9_]+\.swift)"', package)
for name in declared:
    candidates = [os.path.join(ROOT, name), os.path.join(ROOT, "Tests", name)]
    if not any(os.path.isfile(c) for c in candidates):
        problems.append(f"Package.swift references missing file: {name}")

# 4. The pure-logic target must not silently reference Apple-only files.
apple_only = {"LivePhotoComposer.swift", "LivePhotoMetadataBuilder.swift",
              "ContentView.swift", "LivePhotoEditorView.swift",
              "VideoToLiveView.swift", "ZLPhotoPickerWrapper.swift",
              "LivePhotoStudioApp.swift"}
for name in declared:
    if name in apple_only:
        problems.append(f"Package.swift must not compile Apple-only file: {name}")

# 5. XCTest files must not declare @main or a top-level exit(), which would collide
#    with the test bundle's own entry point.
for name in rel_files("Tests", ".swift"):
    body = read(os.path.join("Tests", name))
    if "@main" in body:
        problems.append(f"Tests/{name} declares @main; it cannot live in the XCTest target")
    if re.search(r"(?m)^\s*exit\(", body):
        problems.append(f"Tests/{name} calls exit() at file scope; not allowed in a test bundle")

# 6. Shell helpers must be LF-only without a BOM, or bash fails on the shebang.
for name in rel_files("Tests", ".sh"):
    raw = open(os.path.join(ROOT, "Tests", name), "rb").read()
    if raw.startswith(b"\xef\xbb\xbf"):
        problems.append(f"Tests/{name} has a UTF-8 BOM; bash reports 'No such file or directory'")
    if b"\r\n" in raw:
        problems.append(f"Tests/{name} uses CRLF; Linux scripts should use LF")

# 7. Required Info.plist permission strings must exist for the features we ship.
project = read("project.yml")
for key in ("NSPhotoLibraryUsageDescription", "NSPhotoLibraryAddUsageDescription"):
    if key not in project:
        problems.append(f"project.yml is missing {key}")

# 8. The app must have exactly one @main.
mains = [n for n in app_sources if "@main" in read(n)]
if mains != ["LivePhotoStudioApp.swift"]:
    problems.append(f"expected exactly one @main (LivePhotoStudioApp.swift), found: {mains}")

# 9. The requirement trace table must cite files that exist and line numbers in range,
#    otherwise it quietly rots into misleading documentation.
trace_path = "REQUIREMENTS_TRACE.md"
if os.path.isfile(os.path.join(ROOT, trace_path)):
    import itertools
    trace = read(trace_path)
    # Forms supported: `A.swift:12`, `A.swift:12,34`, and ``:12`` continuing the previous file.
    current_file = None
    for match in re.finditer(r'`([A-Za-z0-9_]+\.swift)?:([0-9]+(?:,[0-9]+)*)`', trace):
        name, numbers = match.group(1), match.group(2)
        if name:
            current_file = name
        elif current_file is None:
            problems.append(f"{trace_path}: line reference `:{numbers}` has no preceding file")
            continue
        target = os.path.join(ROOT, current_file)
        if not os.path.isfile(target):
            problems.append(f"{trace_path}: references missing file {current_file}")
            continue
        line_count = len(read(current_file).splitlines())
        for number in numbers.split(","):
            if int(number) > line_count:
                problems.append(f"{trace_path}: {current_file}:{number} exceeds file length {line_count}")

# 10. Documentation must not claim verification that never happened. These patterns are
#     deliberately narrow so legitimate negative statements ("cannot prove iOS builds")
#     do not trip them.
doc_files = [n for n in ("DEVELOPER_GUIDE.md", "VALIDATION.md", "REQUIREMENTS_TRACE.md")
             if os.path.isfile(os.path.join(ROOT, n))]
forbidden = [
    (r"(?i)iOS\s*工程\s*(已|已经)?\s*(编译|构建)\s*通过", "claims the iOS project was built"),
    (r"(?i)真机(测试)?\s*(已|已经)\s*通过", "claims real-device testing passed"),
    (r"(?i)小红书.{0,10}(已|已经).{0,6}(验证|确认|测试)" , "claims platform acceptance was verified"),
    (r"(?i)保证.{0,8}(识别|兼容|一定能)", "promises platform acceptance"),
]
for name in doc_files:
    body = read(name)
    for pattern, why in forbidden:
        if re.search(pattern, body):
            problems.append(f"{name} {why}")

if problems:
    print("MANIFEST_CHECK_FAIL")
    for item in problems:
        print("  -", item)
    sys.exit(1)

print(f"MANIFEST_CHECK_PASS (app sources: {len(app_sources)}, package refs: {len(declared)})")
