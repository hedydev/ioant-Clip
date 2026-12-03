#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
node scripts/measure-action-popup.mjs
node scripts/measure-action-popup.mjs --loading-page-voter
