#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NATIVE_DIR="${SCRIPT_DIR}/../native"

cd "${NATIVE_DIR}"
cargo build --release
echo "Built native library in ${NATIVE_DIR}/target/release"
