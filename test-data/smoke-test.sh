#!/bin/bash
#
# Launch a built Horos.app against a throwaway database, import DICOM files,
# open them in a 2D viewer through XML-RPC and check that the app survives.
#
# This catches the class of regression that broke Horos on macOS 27: AppKit
# exceptions thrown when a viewer window is first displayed, which no compiler
# warning reports.
#
# Usage: test-data/smoke-test.sh [path/to/Horos.app] [DICOM files or dirs...]
#   Defaults: build/Build/Products/Debug/Horos.app and test-data/dicom-samples.
# Env:    SMOKE_OUT  directory for logs/screenshots (default: a temp dir)
#         SMOKE_PORT XML-RPC port (default 18080), SMOKE_AEPORT DICOM listener port (default 18112)
#         SMOKE_SOAK seconds the viewer must stay up (default 15)
#         SMOKE_SCREENSHOTS=1 capture the screen with each viewer (for CI; off by default)
#
# Your own Horos preferences are exported first and restored on exit; the
# database lives in a temp dir, so an existing "Horos Data" is never touched.
# Horos also writes ~/Library/Application Support/Horos (web portal users, the
# bundled HorosCloud plugin): if that folder did not exist before the run, it
# is removed afterwards; an existing one is left as it is. Without earlier
# preferences, an empty org.horosproject.horos.plist (cfprefsd) may remain.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app="${1:-$repo_root/build/Build/Products/Debug/Horos.app}"
[ $# -gt 0 ] && shift
inputs=("$@")
[ ${#inputs[@]} -eq 0 ] && inputs=("$repo_root/test-data/dicom-samples")

port="${SMOKE_PORT:-18080}"
aeport="${SMOKE_AEPORT:-18112}"
aetitle=HOROSSMOKE
soak="${SMOKE_SOAK:-15}"
work="$(mktemp -d "${TMPDIR:-/tmp}/horos-smoke.XXXXXX")"
out="${SMOKE_OUT:-$work/out}"
mkdir -p "$out"

fail() { echo "SMOKE FAIL: $*" >&2; exit 1; }
log() { echo "smoke: $*"; }

[ -x "$app/Contents/MacOS/Horos" ] || fail "no Horos binary in $app (build first: make ADHOC=1)"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"

# At launch Horos sends SIGTERM to every other process named "Horos"
# (+[AppController cleanOsiriXSubProcesses], meant for its listener children),
# so starting the test would kill a Horos you have open.
if pgrep -x Horos > /dev/null; then
    fail "quit Horos first: launching a second instance terminates the running one"
fi

# Preserve the user's preferences: Horos writes some settings back at runtime
prefs_backup=""
if defaults export "$bundle_id" "$work/prefs-backup.plist" 2>/dev/null; then
    prefs_backup="$work/prefs-backup.plist"
fi

# Per-user state Horos creates outside the database; removed only if this run created it
created_by_horos=(
    "$HOME/Library/Application Support/Horos"
    "$HOME/Library/Containers/$bundle_id"
    "$HOME/Library/Saved Application State/$bundle_id.savedState"
    "$HOME/Library/Caches/$bundle_id"
    "$HOME/Library/HTTPStorages/$bundle_id"
)
preexisting=""
for d in "${created_by_horos[@]}"; do [ -e "$d" ] && preexisting="$preexisting|$d|"; done

pid=""
cleanup() {
    status=$?
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
        for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
        kill -9 "$pid" 2>/dev/null || true
    fi
    for d in "${created_by_horos[@]}"; do
        case "$preexisting" in *"|$d|"*) ;; *) rm -rf "$d" ;; esac
    done
    if [ -n "$prefs_backup" ]; then
        defaults import "$bundle_id" "$prefs_backup"
    else
        defaults delete "$bundle_id" 2>/dev/null || true
    fi
    [ -z "${SMOKE_OUT:-}" ] && [ $status -eq 0 ] && rm -rf "$work"
    [ $status -ne 0 ] && echo "smoke: logs kept in $out" >&2
    exit $status
}
trap cleanup EXIT

xmlrpc() { # method [key value]...
    local method="$1"; shift
    local members=""
    while [ $# -ge 2 ]; do
        members="$members<member><name>$1</name><value><string>$2</string></value></member>"
        shift 2
    done
    curl --silent --show-error --max-time 30 -H 'Content-Type: text/xml' \
        --data "<?xml version=\"1.0\"?><methodCall><methodName>$method</methodName><params><param><value><struct>$members</struct></value></param></params></methodCall>" \
        "http://127.0.0.1:$port/"
}

crash_reports() {
    find "$HOME/Library/Logs/DiagnosticReports" -maxdepth 1 \( -name 'Horos*.ips' -o -name 'Horos*.crash' \) -newer "$work/started" 2>/dev/null || true
}

alive_or_fail() {
    if ! kill -0 "$pid" 2>/dev/null; then
        for r in $(crash_reports); do cp "$r" "$out/"; done
        fail "Horos exited during: $1 (see $out/horos.log and crash reports)"
    fi
}

touch "$work/started"
log "launching $app ($bundle_id), database in $work"
# Settings passed as arguments land in NSArgumentDomain: they override the
# user's defaults for this run only and are never written to disk.
"$app/Contents/MacOS/Horos" \
    -DATABASELOCATION 1 -DATABASELOCATIONURL "$work" \
    -httpXMLRPCServer YES -httpXMLRPCServerPort "$port" \
    -STORESCP YES -AETITLE "$aetitle" -AEPORT "$aeport" \
    -NSQuitAlwaysKeepsWindows NO -ApplePersistenceIgnoreState YES \
    > "$out/horos.log" 2>&1 &
pid=$!

log "waiting for the XML-RPC server on port $port"
for i in $(seq 1 120); do
    alive_or_fail "launch"
    xmlrpc PathToFrontDCM > /dev/null 2>&1 && break
    [ "$i" -eq 120 ] && fail "XML-RPC server did not come up within 120 s"
    sleep 1
done

# The DICOM listener must accept associations: a sandboxed build without the
# network-server entitlement, for one, refuses them.
log "C-ECHO to the DICOM listener ($aetitle@127.0.0.1:$aeport)"
for i in $(seq 1 30); do
    alive_or_fail "listener start"
    "$app/Contents/Resources/echoscu" -aec "$aetitle" -to 5 127.0.0.1 "$aeport" > "$out/echoscu.log" 2>&1 && break
    [ "$i" -eq 30 ] && fail "DICOM listener did not answer C-ECHO within 30 s (see $out/echoscu.log)"
    sleep 1
done

# Stage the files first: Horos moves files out of INCOMING as soon as it sees
# them, so anything read from there afterwards (counts, PatientIDs) races it.
staging="$work/staging"
mkdir -p "$staging"
count=0
for input in "${inputs[@]}"; do
    while IFS= read -r -d '' f; do
        count=$((count + 1))
        cp "$f" "$staging/$count-$(basename "$f")" # prefix: inputs may share file names
    done < <(if [ -d "$input" ]; then find "$input" -type f -name '*.dcm' -print0; else printf '%s\0' "$input"; fi)
done
[ "$count" -gt 0 ] || fail "no DICOM files found in ${inputs[*]}"

# Every study's PatientID, read from the staged files
patient_ids="$(python3 -I - "$staging"/* <<'EOF'
import sys
# (0010,0020) PatientID, little endian. Explicit VR: tag, "LO", 2-byte length.
# Implicit VR: tag, 4-byte length. It sits in the header, before pixel data.
for path in sys.argv[1:]:
    data = open(path, "rb").read(65536)
    i = data.find(b"\x10\x00\x20\x00")
    if i < 0:
        continue
    if data[i + 4:i + 6] == b"LO":
        n, start = int.from_bytes(data[i + 6:i + 8], "little"), i + 8
    else:
        n, start = int.from_bytes(data[i + 4:i + 8], "little"), i + 8
    value = data[start:start + n].decode("latin-1").strip("\x00 ")
    if value and n < 65:
        print(value)
EOF
)"
patient_ids="$(printf '%s\n' "$patient_ids" | sort -u)"
[ -n "$patient_ids" ] || fail "could not read a PatientID from the imported files"
studies="$(printf '%s\n' "$patient_ids" | wc -l | tr -d ' ')"

# Hand them over with rename (same file system), so Horos never sees a partial file
incoming="$work/Horos Data/INCOMING.noindex"
mkdir -p "$incoming"
mv "$staging"/* "$incoming/"
log "importing $count files ($studies patients)"

opened=0
for patient in $patient_ids; do
    log "opening PatientID $patient in a 2D viewer"
    path=""
    for i in $(seq 1 60); do # import is asynchronous: retry until the study is indexed
        alive_or_fail "import/open of $patient"
        xmlrpc CloseAllWindows > /dev/null || true
        xmlrpc DisplayStudy PatientID "$patient" > "$out/display-$patient.xml" || true
        sleep 2
        alive_or_fail "displaying $patient"
        path="$(xmlrpc PathToFrontDCM | sed -n 's:.*<name>currentDCMPath</name>[[:space:]]*<value>\(<string>\)\{0,1\}\([^<]*\).*:\2:p')"
        [ -n "$path" ] && break
    done
    [ -n "$path" ] || fail "no 2D viewer opened for PatientID $patient"
    opened=$((opened + 1))

    log "viewer up ($(basename "$path")); soaking ${soak}s"
    for _ in $(seq 1 "$soak"); do alive_or_fail "viewer soak for $patient"; sleep 1; done
    # Opt-in: screencapture grabs the whole desktop and, on a workstation,
    # makes macOS ask for Screen Recording permission. CI turns it on.
    if [ "${SMOKE_SCREENSHOTS:-0}" = 1 ]; then
        screencapture -x "$out/viewer-$patient.png" 2>/dev/null || true
    fi
done

[ -z "$(crash_reports)" ] || fail "crash report written: $(crash_reports)"
[ "$opened" -eq "$studies" ] || fail "opened $opened of $studies studies"
log "PASS: DICOM listener answered C-ECHO; $opened of $studies studies ($count files) opened in a 2D viewer without crashing"
