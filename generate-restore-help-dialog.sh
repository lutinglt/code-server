#!/usr/bin/env bash
# Generate and append the dialog restore section to patches/my-app-change.diff
#
# code-server's patches/integration.diff patches
# src/vs/workbench/browser/parts/dialogs/dialog.ts to show the code-server version
# in the About dialog. This script reverses that modification and appends it to
# patches/my-app-change.diff, so patches/integration.diff can stay in sync with
# upstream without conflicts.
#
# Usage: ./generate-restore-help-dialog.sh

set -euo pipefail

cd "$(dirname "${0}")"

PATCH_NAME="my-app-change"
PATCH_FILE="patches/${PATCH_NAME}.diff"
INTEGRATION_PATCH="patches/integration.diff"
TARGET="lib/vscode/src/vs/workbench/browser/parts/dialogs/dialog.ts"

if [ ! -f "$INTEGRATION_PATCH" ]; then
  echo "ERROR: Cannot find $INTEGRATION_PATCH"
  exit 1
fi

python3 - "$INTEGRATION_PATCH" "$TARGET" > /tmp/restore-help-dialog-raw.diff <<'PY'
import sys

integration_path, target = sys.argv[1], sys.argv[2]
with open(integration_path, "r") as f:
    lines = f.read().splitlines(keepends=True)

marker = f"Index: code-server/{target}\n"
try:
    start = lines.index(marker)
except ValueError:
    print(f"ERROR: Cannot find dialog section for {target} in {integration_path}", file=sys.stderr)
    sys.exit(1)

end = len(lines)
for i in range(start + 1, len(lines)):
    if lines[i].startswith("Index: "):
        end = i
        break
section = lines[start:end]

hunk_start = None
for i, line in enumerate(section):
    if line.startswith("@@"):
        hunk_start = i
        break
if hunk_start is None:
    print("ERROR: No hunks found in dialog patch section", file=sys.stderr)
    sys.exit(1)

out = [
    f"Index: code-server/{target}\n",
    "===================================================================\n",
    f"--- code-server.orig/{target}\n",
    f"+++ code-server/{target}\n",
]

removed = []
added = []


def flush():
    out.extend(removed)
    out.extend(added)
    removed.clear()
    added.clear()


for line in section[hunk_start:]:
    if line.startswith("@@"):
        flush()
        parts = line.rstrip("\n").split(" ")
        if len(parts) < 3 or not parts[1].startswith("-") or not parts[2].startswith("+"):
            print(f"ERROR: Unexpected hunk header: {line}", file=sys.stderr)
            sys.exit(1)
        old_range = parts[1][1:]
        new_range = parts[2][1:]
        rest = " ".join(parts[3:])
        out.append(f"@@ -{new_range} +{old_range} {rest}\n" if rest else f"@@ -{new_range} +{old_range}\n")
    elif line.startswith("+") and not line.startswith("+++"):
        removed.append("-" + line[1:])
    elif line.startswith("-") and not line.startswith("---"):
        added.append("+" + line[1:])
    else:
        flush()
        out.append(line)
flush()

sys.stdout.write("".join(out))
PY

echo "=== Appending patch section to $PATCH_FILE ==="
if [ -f "$PATCH_FILE" ]; then
  # Drop a previously generated dialog section so the script can be re-run safely.
  awk -v marker="Index: code-server/${TARGET}" '$0 == marker {exit} {print}' "$PATCH_FILE" > "${PATCH_FILE}.tmp"
  mv "${PATCH_FILE}.tmp" "$PATCH_FILE"
  if [ -s "$PATCH_FILE" ] && [ -n "$(tail -c 1 "$PATCH_FILE")" ]; then
    echo "" >> "$PATCH_FILE"
  fi
fi

cat /tmp/restore-help-dialog-raw.diff >> "$PATCH_FILE"
rm -f /tmp/restore-help-dialog-raw.diff

echo ""
echo "=== Done: dialog restore section appended to $PATCH_FILE ==="
