#!/usr/bin/env bash
set -euo pipefail
PASS=0; FAIL=0

check() {
  local desc="$1"
  local result="$2"
  if [ "$result" = "pass" ]; then
    echo "  PASS: $desc"; PASS=$((PASS + 1))
  else
    echo "  FAIL: $desc"; FAIL=$((FAIL + 1))
  fi
}

FAKE_MODELS=/tmp/archiver-test/models
FAKE_ARCHIVE=/tmp/archiver-test/archive

setup() {
  rm -rf /tmp/archiver-test
  mkdir -p "$FAKE_MODELS" "$FAKE_ARCHIVE"
  echo '[]' > "$FAKE_ARCHIVE/archive-index.json"
  mkdir -p "$FAKE_MODELS/llama-3-8b"
  touch "$FAKE_MODELS/llama-3-8b/model.bin"
  touch -a -m -t "$(date -d '40 days ago' +%Y%m%d%H%M)" "$FAKE_MODELS/llama-3-8b/model.bin"
  mkdir -p "$FAKE_MODELS/mistral-7b"
  touch "$FAKE_MODELS/mistral-7b/model.bin"
}

echo "=== Model Archiver Tests ==="
setup

# Test 1: Stale model appears in dry-run output
DRY_OUTPUT=$(MODELS_DIR="$FAKE_MODELS" ARCHIVE_DIR="$FAKE_ARCHIVE" STALE_DAYS=30 \
  bash /usr/local/bin/model-archiver.sh --dry-run 2>&1)
if echo "$DRY_OUTPUT" | grep -q "llama-3-8b"; then
  check "Stale model identified for archiving" pass
else
  check "Stale model identified for archiving" fail
  echo "    Output was: $DRY_OUTPUT"
fi

# Test 2: Recent model does NOT appear in dry-run output
if echo "$DRY_OUTPUT" | grep -q "mistral-7b"; then
  check "Recent model NOT in archive list" fail
else
  check "Recent model NOT in archive list" pass
fi

# Test 3: Dry-run does NOT move files
setup
MODELS_DIR="$FAKE_MODELS" ARCHIVE_DIR="$FAKE_ARCHIVE" STALE_DAYS=30 \
  bash /usr/local/bin/model-archiver.sh --dry-run > /dev/null 2>&1
if [ -d "$FAKE_MODELS/llama-3-8b" ]; then
  check "Dry-run does not move files" pass
else
  check "Dry-run does not move files" fail
fi

# Test 4: Live run moves stale model
setup
MODELS_DIR="$FAKE_MODELS" ARCHIVE_DIR="$FAKE_ARCHIVE" STALE_DAYS=30 \
  bash /usr/local/bin/model-archiver.sh > /dev/null 2>&1
if [ ! -d "$FAKE_MODELS/llama-3-8b" ] && [ -d "$FAKE_ARCHIVE/llama-3-8b" ]; then
  check "Live run moves stale model to archive" pass
else
  check "Live run moves stale model to archive" fail
fi

# Test 5: Index updated
INDEX_ENTRY=$(jq -r '.[0].name // empty' "$FAKE_ARCHIVE/archive-index.json" 2>/dev/null)
if [ "$INDEX_ENTRY" = "llama-3-8b" ]; then
  check "Archive index updated with model entry" pass
else
  check "Archive index updated with model entry" fail
fi

# Test 6: Recall moves model back
MODELS_DIR="$FAKE_MODELS" ARCHIVE_DIR="$FAKE_ARCHIVE" \
  bash /usr/local/bin/model-recall.sh llama-3-8b > /dev/null 2>&1
if [ -d "$FAKE_MODELS/llama-3-8b" ] && [ ! -d "$FAKE_ARCHIVE/llama-3-8b" ]; then
  check "Recall restores model to models dir" pass
else
  check "Recall restores model to models dir" fail
fi

rm -rf /tmp/archiver-test
echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
