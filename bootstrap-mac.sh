#!/bin/bash
# Build CoverUP 0.4.2 locally on macOS 13+ (Apple Silicon or Intel).
# Downloads are limited to Homebrew (Python/Tk/Poppler) and hash-pinned PyPI wheels at least 48 hours old. No publishing.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$ROOT"
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ -f CoverUP.py && -d coverup/fonts && -f requirements.txt ]] ||
    die 'Put bootstrap.sh in the CoverUP repository root.'
[[ "$(uname -s)" == Darwin ]] || die 'This script builds a macOS .app and must run on a Mac.'
MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[[ "$MAJOR" -ge 13 ]] || die 'The pinned PDFium wheel requires macOS 13 or later.'

REVIEWED_COMMIT=1462de0cee407be248c25551ae2931a582ff652b
if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    if ! git diff --quiet "$REVIEWED_COMMIT" -- CoverUP.py coverup requirements.txt pyproject.toml ||
        [[ -n "$(git ls-files --others --exclude-standard -- CoverUP.py coverup requirements.txt pyproject.toml)" ]]; then
        printf 'Warning: source differs from the previously reviewed CoverUP snapshot; review it before processing private documents.\n' >&2
    fi
fi

# Locate Homebrew if already installed, even on a fresh shell without its PATH.
BREW="$(command -v brew || true)"
if [[ -z "$BREW" ]]; then
    for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [[ -x "$candidate" ]]; then BREW="$candidate"; break; fi
    done
fi
if [[ -n "$BREW" ]]; then
    export PATH="$("$BREW" --prefix)/bin:$PATH"
fi

ensure_poppler() {
    local tool missing=0
    for tool in pdftotext pdfdetach pdfimages pdfinfo; do
        if ! command -v "$tool" >/dev/null 2>&1; then missing=1; fi
    done
    if [[ "$missing" -eq 1 ]]; then
        [[ -n "$BREW" ]] || die 'Install Homebrew from https://brew.sh/ to install Poppler, then rerun.'
        printf 'Installing Poppler PDF verification tools using Homebrew...\n'
        "$BREW" install poppler
        export PATH="$("$BREW" --prefix poppler)/bin:$PATH"
    fi
    for tool in pdftotext pdfdetach pdfimages pdfinfo; do
        command -v "$tool" >/dev/null 2>&1 || die "Poppler verification tool missing: $tool"
        printf 'Found %s: %s\n' "$tool" "$(command -v "$tool")"
    done
}
ensure_poppler

is_python_ready() {
    [[ -n "${1:-}" && -x "$1" ]] &&
        "$1" -I -c 'import sys, tkinter; assert sys.version_info[:2] == (3, 12)' >/dev/null 2>&1
}
PYTHON="$(command -v python3.12 || true)"
if ! is_python_ready "$PYTHON"; then
    [[ -n "$BREW" ]] || die 'Install Homebrew from https://brew.sh/ (or Python 3.12 with Tkinter), then rerun.'
    printf 'Installing missing Python 3.12 / Tkinter using Homebrew...\n'
    "$BREW" install python@3.12 python-tk@3.12
    PYTHON="$("$BREW" --prefix python@3.12)/bin/python3.12"
fi
is_python_ready "$PYTHON" || die 'Python 3.12 with a working tkinter module is required.'

# Use a fresh environment so unrelated packages and startup hooks cannot affect
# the build or be changed by the installation below.
BUILD_TMP="$(mktemp -d -t coverup-build)"
trap 'rm -rf "$BUILD_TMP"' EXIT
VENV="$BUILD_TMP/venv"
"$PYTHON" -I -m venv "$VENV"
VPY="$VENV/bin/python"

# Pin both runtime and build dependencies, including hashes for the Apple Silicon
# and Intel wheels fetched from PyPI. No package source distributions are built.
LOCK="$BUILD_TMP/requirements.txt"
AGED_LOCK="$BUILD_TMP/requirements-aged.txt"
WHEELHOUSE="$BUILD_TMP/wheels"
mkdir -p "$WHEELHOUSE"
cat > "$LOCK" <<'LOCKED_REQUIREMENTS'
altgraph==0.17.5 --hash=sha256:f3a22400bce1b0c701683820ac4f3b159cd301acab067c51c653e06961600597
appdirs==1.4.4 --hash=sha256:a841dacd6b99318a741b166adb07e19ee71a274450e68237b4650ca1055ab128
fonttools==4.69.1 --hash=sha256:42d8b7c35023553e4adeaab89266fbcf47871675bea53111c93c030e733c3160 --hash=sha256:ddd3fe4dbcfad028944eabf123fa848780180bd5c52381a7b448edbe2d98062e
fpdf2==2.9.0 --hash=sha256:e57f9eb183a61bbfc1a16ccb3eb68654f9ef3de0d9a78e37015a0df2eb29ab89
FreeSimpleGUI==5.3.0.post1 --hash=sha256:e5b3aa005c94237e9d929a3be72c6311a275e03c8a742a1cd3e565c1903d6e65
macholib==1.16.4 --hash=sha256:da1a3fa8266e30f0ce7e97c6a54eefaae8edd1e5f86f3eb8b95457cae90265ea
packaging==26.4 --hash=sha256:81383611a09c1bc0b08b76e0fd5829d7c6824c65b27a6aee339da133f4233ea2
pillow==13.0.0 --hash=sha256:67c8d44ad89fa7eb88de5d6ef6199b1e03dd24974f85a67639fc8badb801fe79 --hash=sha256:fc481f742ccda20e9ed760b8f978dff50f2a4e9bc253ac167fb0a05b0783ef52
pyinstaller-hooks-contrib==2026.11 --hash=sha256:20709535dc4e30d19b1767097ce622f40e12c3112b88d084a1289d01f1183f1b
pyinstaller==6.22.3 --hash=sha256:052f4a1cd4f81092ccb7a18fe8ebc9ecf832a5917317e39fb3775af4e959b253
pypdfium2==5.16.0 --hash=sha256:65aeda7bb1baa9b445b4a5e0312ad2e753f0d0b54f3a44628f7fdbf7c2b1cdd1 --hash=sha256:c5da8b7dda11331208dc5678f06184ed87444078dd3cdc9830aa56c4f9c427cc
setuptools==84.2.1 --hash=sha256:ca140b45d5325a9478f880e351484f62fef15f336462e449ca0c03c873d589c2
LOCKED_REQUIREMENTS

printf 'Checking PyPI wheel upload timestamps (48-hour minimum age)...\n'
"$VPY" -I - "$LOCK" "$AGED_LOCK" <<'PYPI_AGE_CHECK'
import json
import re
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from urllib.parse import quote
from urllib.request import Request, urlopen

cutoff = datetime.now(timezone.utc) - timedelta(hours=48)
source, destination = map(Path, sys.argv[1:])
approved = []

def eligible_hashes(files, expected, cutoff):
    eligible = set()
    for entry in files:
        digest = entry.get("digests", {}).get("sha256")
        if (digest not in expected or entry.get("yanked", False)
                or entry.get("packagetype") != "bdist_wheel"):
            continue
        try:
            uploaded = datetime.fromisoformat(entry["upload_time_iso_8601"].replace("Z", "+00:00"))
            if uploaded.tzinfo is None:
                continue
        except (KeyError, TypeError, ValueError, AttributeError):
            continue
        if uploaded <= cutoff:
            eligible.add(digest)
    return eligible

for line in source.read_text().splitlines():
    if not line.strip():
        continue
    pin, *hash_args = line.split()
    match = re.fullmatch(r"([A-Za-z0-9_.-]+)==([A-Za-z0-9_.+-]+)", pin)
    if not match or not hash_args or any(not re.fullmatch(r"--hash=sha256:[0-9a-f]{64}", h) for h in hash_args):
        raise SystemExit(f"Invalid pinned requirement: {pin}")
    name, version = match.groups()
    expected = {h.split(":", 1)[1] for h in hash_args}
    url = f"https://pypi.org/pypi/{quote(name, safe='')}/{quote(version, safe='')}/json"
    try:
        with urlopen(Request(url, headers={"Accept": "application/json"}), timeout=30) as response:
            metadata = json.load(response)
        eligible = eligible_hashes(metadata["urls"], expected, cutoff)
    except Exception as exc:
        raise SystemExit(f"Could not verify {pin}; stopping before pip installation: {exc}")
    if not eligible:
        raise SystemExit(f"No approved, non-yanked wheel for {pin} is at least 48 hours old; stopping.")
    print(f"{pin}: {len(eligible)} approved wheel hash(es) meet the minimum age.")
    approved.append(" ".join([pin, *("--hash=sha256:" + h for h in sorted(eligible))]))

destination.write_text("\n".join(approved) + "\n")
PYPI_AGE_CHECK

printf 'Downloading only approved wheels...\n'
PIP_CONFIG_FILE=/dev/null "$VPY" -I -m pip --isolated --disable-pip-version-check download \
    --index-url https://pypi.org/simple --only-binary=:all: --require-hashes \
    --dest "$WHEELHOUSE" -r "$AGED_LOCK"

printf 'Installing verified wheels into the temporary environment without contacting an index...\n'
PIP_CONFIG_FILE=/dev/null "$VPY" -I -m pip --isolated --disable-pip-version-check install \
    --no-index --find-links "$WHEELHOUSE" --only-binary=:all: --require-hashes \
    --force-reinstall -r "$AGED_LOCK"
"$VPY" -I -m pip check

printf 'Building CoverUP.app with PyInstaller...\n'
# Keep every build in its own output directory; the generated spec and working
# files live in the temporary directory and cannot overwrite local files.
mkdir -p "$ROOT/dist"
OUTPUT_DIR="$(mktemp -d "$ROOT/dist/coverup-macos.XXXXXXXX")"
"$VPY" -I -m PyInstaller --noconfirm --clean --windowed --onedir \
    --name CoverUP --osx-bundle-identifier de.digidigital.coverup \
    --paths "$ROOT" --additional-hooks-dir "$ROOT/coverup/pyinstaller_hooks" \
    --distpath "$OUTPUT_DIR" --workpath "$BUILD_TMP/build" --specpath "$BUILD_TMP" \
    "$ROOT/CoverUP.py"

APP="$OUTPUT_DIR/CoverUP.app"
[[ -x "$APP/Contents/MacOS/CoverUP" ]] || die 'PyInstaller did not produce the expected executable.'
"$APP/Contents/MacOS/CoverUP" --version
printf '\nBuild complete: %s\nTo launch: open "%s"\n' "$APP" "$APP"
cat <<'VERIFICATION_HELP'

Before uploading a redacted PDF, run each command separately (replace the path):
  pdftotext "redacted.pdf" -
  pdfdetach -list "redacted.pdf"
  pdfimages -list "redacted.pdf"
  pdfinfo "redacted.pdf"

Check that no sensitive text or metadata remains, there are no attachments,
and each page contains a flattened image. Visually inspect all pages as well.
VERIFICATION_HELP
if [[ -n "$BREW" ]]; then
    printf '\nIf your interactive shell cannot find the tools, run:\n  eval "$(%s shellenv)"\n' "$BREW"
fi
