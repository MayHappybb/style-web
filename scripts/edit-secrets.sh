#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SECRET_FILE="${REPO_ROOT}/home/.secrets/claude.json.age"
KEY_FILE="${HOME}/.config/chezmoi/key.txt"

if [ ! -f "$KEY_FILE" ]; then
  echo "Error: age key not found at $KEY_FILE" >&2
  exit 1
fi

PUBKEY="$(age-keygen -y "$KEY_FILE")"
TMP_FILE="$(mktemp)"
trap 'rm -f "$TMP_FILE"' EXIT
chmod 600 "$TMP_FILE"

if [ -f "$SECRET_FILE" ]; then
  age -d -i "$KEY_FILE" -o "$TMP_FILE" "$SECRET_FILE"
else
  cat > "$TMP_FILE" <<'JSON'
{
  "env": {
    "ANTHROPIC_AUTH_TOKEN": "",
    "ANTHROPIC_BASE_URL": ""
  }
}
JSON
fi

"${EDITOR:-vim}" "$TMP_FILE"

# Validate JSON before re-encrypting
python3 -m json.tool "$TMP_FILE" >/dev/null
age -e -a -r "$PUBKEY" -o "$SECRET_FILE" "$TMP_FILE"
echo "Updated and re-encrypted: $SECRET_FILE"
echo "Run 'chezmoi apply' to apply locally, then git commit & push to sync."
