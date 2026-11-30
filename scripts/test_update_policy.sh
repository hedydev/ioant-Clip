#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
/usr/bin/swiftc -swift-version 5 App/Features/Updates/UpdatePolicy.swift scripts/test_update_policy.swift -o "$tmp/update-policy"
"$tmp/update-policy"
