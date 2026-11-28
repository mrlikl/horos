#!/bin/bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"

# Every xib, not a hand-kept list: a window added later must not reintroduce it.
xib_count=0
while IFS= read -r -d '' xib; do
    relative_path="${xib#"$repo_root"/}"
    xmllint --noout "$xib"

    if grep -q 'texturedBackground="YES"' "$xib"; then
        echo "error: textured window style is forbidden in $relative_path (deprecated; crashes NSSlider toolbars on macOS 27)" >&2
        exit 1
    fi
    xib_count=$((xib_count + 1))
done < <(find "$repo_root/Horos" "$repo_root/Preference Panes" -name '*.xib' -print0)

if [ "$xib_count" -eq 0 ]; then
    echo "error: no xib files found under $repo_root" >&2
    exit 1
fi

if grep -rqE 'NSWindowStyleMaskTexturedBackground|NSTexturedBackgroundWindowMask' --include='*.m' --include='*.mm' "$repo_root/Horos/Sources"; then
    echo "error: textured window style is forbidden in Horos/Sources" >&2
    exit 1
fi

viewer_controller="$repo_root/Horos/Sources/ViewerController.m"
if grep -E -q 'setImage: *\[NSImage imageNamed: *(Play|Pause)ToolbarItemIdentifier\]' "$viewer_controller"; then
    echo "error: cine Play/Pause images must pass through toolbarSizedImage:" >&2
    exit 1
fi

# Initialization belongs at the shared rendering boundary, so every caller is safe.
for method in render renderBlendedVolume; do
    body="$(LC_ALL=C sed -n "/^- (void) $method\$/,/^}/p" "$repo_root/Horos/Sources/VRView.mm")"
    if ! awk '
        /\[self initializeVTKRenderWindowIfNeeded\];/ { initialized = 1 }
        /->Render\(/ { renders++; if (!initialized) failed = 1 }
        END { exit (failed || renders != 1) }
    ' <<< "$body"; then
        echo "error: VRView $method must initialize VTK before the mapper renders" >&2
        exit 1
    fi
done

app_controller="$repo_root/Horos/Sources/AppController.m"
if grep -q 'Error = GetAllPIDsForProcessName(' "$app_controller"; then
    echo "error: startup cleanup must not use the blocking KERN_PROC_ALL process scan" >&2
    exit 1
fi

browser_controller="$repo_root/Horos/Sources/BrowserController.m"
browser_toolbar_delegate="$(LC_ALL=C sed -n '/^- (NSToolbarItem \*) toolbar:/,/^}$/p' "$browser_controller")"
if ! grep -q 'toolbarItem = nil;' <<< "$browser_toolbar_delegate"; then
    echo "error: unavailable saved plugin toolbar items must be discarded" >&2
    exit 1
fi

echo "macOS 27 compatibility checks passed"
