#!/usr/bin/env bash
# Generate and append the About dialog remote connection HTTPS section to
# patches/my-app-change.diff
#
# code-server serves the web client with a direct <host>:<port> remote
# authority, which does not match any known remote name in the About dialog
# and therefore falls back to "Other". This injects an isWeb branch in
# src/vs/workbench/common/dialogs.ts so web builds show "Remote connection:
# HTTPS" while desktop/unknown remote agents keep "Other".
#
# Usage: ./generate-about-remote-https.sh

set -euo pipefail

cd "$(dirname "${0}")"

PATCH_NAME="my-app-change"
PATCH_FILE="patches/${PATCH_NAME}.diff"
TARGET="lib/vscode/src/vs/workbench/common/dialogs.ts"

echo "=== Unapplying quilt patches ==="
quilt pop -af 2>/dev/null || true

echo "=== Cleaning submodule ==="
git -C lib/vscode checkout -- . 2>/dev/null || true
git -C lib/vscode clean -fdx 2>/dev/null || true

echo "=== Applying patches up to (but not including) $PATCH_NAME ==="
while IFS= read -r patch; do
  [[ -z "$patch" || "$patch" == \#* ]] && continue
  if [ "$patch" = "${PATCH_NAME}.diff" ]; then
    break
  fi
  quilt push 2>&1 || { echo "FAILED at $patch"; exit 1; }
done < patches/series

echo "=== Verifying target file ==="
if ! grep -q "import { OperatingSystem } from '../../base/common/platform.js';" "$TARGET"; then
  echo "ERROR: Cannot find OperatingSystem import in $TARGET"
  echo "The target pattern may have changed. Please update this script."
  exit 1
fi
if ! grep -q "aboutRemoteConnectionOther', \"Other\");" "$TARGET"; then
  echo "ERROR: Cannot find Remote connection fallback in $TARGET"
  echo "The target pattern may have changed. Please update this script."
  exit 1
fi

echo "=== Committing upstream patched state ==="
BASE_COMMIT=$(git -C lib/vscode rev-parse HEAD)
git -C lib/vscode add -A
if ! git -C lib/vscode commit -m "upstream-patches" --allow-empty >/dev/null 2>&1; then
  echo "WARNING: Could not create temporary commit; continuing"
fi

echo "=== Injecting HTTPS remote connection label ==="
python3 - "$TARGET" <<'PY'
import sys

path = sys.argv[1]
with open(path, "r") as f:
    content = f.read()

old_import = "import { OperatingSystem } from '../../base/common/platform.js';\n"
new_import = "import { OperatingSystem, isWeb } from '../../base/common/platform.js';\n"

old_fallback = "\t]).get(remoteName ?? '') ?? localize('aboutRemoteConnectionOther', \"Other\");\n"
new_fallback = (
    "\t]).get(remoteName ?? '') ?? (isWeb\n"
    "\t\t? localize('aboutRemoteConnectionHTTPS', \"HTTPS\")\n"
    "\t\t: localize('aboutRemoteConnectionOther', \"Other\"));\n"
)

for old, new in ((old_import, new_import), (old_fallback, new_fallback)):
    if old not in content:
        print("ERROR: Cannot find pattern: %r" % (old,), file=sys.stderr)
        sys.exit(1)
    content = content.replace(old, new, 1)

with open(path, "w") as f:
    f.write(content)
print("Injected successfully")
PY

echo "=== Generating diff against upstream state ==="
( cd lib/vscode && git diff HEAD -- src/vs/workbench/common/dialogs.ts ) > /tmp/about-remote-https-raw.diff

echo "=== Cleaning up (reverting temp commit) ==="
if [ "$(git -C lib/vscode rev-parse HEAD)" != "$BASE_COMMIT" ]; then
  git -C lib/vscode reset --mixed "$BASE_COMMIT" >/dev/null 2>&1 || true
fi

echo "=== Unapplying quilt patches ==="
quilt pop -af 2>/dev/null || true

git -C lib/vscode checkout -- . 2>/dev/null || true
git -C lib/vscode clean -fdx 2>/dev/null || true
git -C lib/vscode reset --hard "$BASE_COMMIT" >/dev/null 2>&1 || true

if [ ! -s /tmp/about-remote-https-raw.diff ]; then
  echo "ERROR: Generated diff is empty"
  rm -f /tmp/about-remote-https-raw.diff
  exit 1
fi

echo "=== Updating patch file ==="
if [ -f "$PATCH_FILE" ]; then
  # Drop a previously generated section so the script can be re-run safely.
  awk -v marker="Index: code-server/${TARGET}" '$0 == marker {exit} {print}' "$PATCH_FILE" > "${PATCH_FILE}.tmp"
  mv "${PATCH_FILE}.tmp" "$PATCH_FILE"
  if [ -s "$PATCH_FILE" ] && [ -n "$(tail -n 1 "$PATCH_FILE")" ]; then
    echo "" >> "$PATCH_FILE"
  fi
fi

{
  echo "Index: code-server/${TARGET}"
  echo "==================================================================="
  echo "--- code-server.orig/${TARGET}"
  echo "+++ code-server/${TARGET}"
  tail -n +5 /tmp/about-remote-https-raw.diff
} >> "$PATCH_FILE"

rm -f /tmp/about-remote-https-raw.diff

echo ""
echo "=== Done: remote connection HTTPS section appended to $PATCH_FILE ==="
