#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec swift "${SCRIPT_DIR}/app_store_status.swift" "$@"
