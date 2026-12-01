#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_basic_media_contract.py
python3 scripts/test_localization.py
swift test --filter 'LocalFileImportTests|LocalMediaPlaybackTests|NoteMediaTests|MediaFileStoreTests|ClipLocalRepositoryTests'
