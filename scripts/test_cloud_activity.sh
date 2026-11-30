#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_cloud_activity_contract.py
python3 scripts/test_storage_ui_contract.py
swift test --filter 'ClipCloudDispatchWorkerTests|ClipCloudImportWorkerTests|ClipCloudQueueViewTests'
