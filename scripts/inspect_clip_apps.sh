#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
/usr/bin/swift scripts/inspect_clip_apps.swift
