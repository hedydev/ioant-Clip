#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_cloud_activity_contract.py
swift test --filter 'ClipCloudDispatchWorkerTests|ClipCloudV2TransitionsTests|ClipCloudVerificationBatchTests|ClipCloudTransactionModelTests'
