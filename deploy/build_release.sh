#!/usr/bin/env bash
# Build the API release tarball that EC2 downloads at boot.
#
#   ./deploy/build_release.sh [version]
#
# The tarball layout is deliberately flat:
#   app/ alembic/ alembic.ini requirements.txt
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo dev)}"
OUT_DIR="$ROOT/dist"
BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

mkdir -p "$OUT_DIR"

cp -R "$ROOT/app" "$BUILD_DIR/app"
cp -R "$ROOT/alembic" "$BUILD_DIR/alembic"
cp "$ROOT/alembic.ini" "$BUILD_DIR/alembic.ini"
cp "$ROOT/requirements.txt" "$BUILD_DIR/requirements.txt"

find "$BUILD_DIR" -type d -name __pycache__ -prune -exec rm -rf {} +
find "$BUILD_DIR" -type f -name '*.pyc' -delete

tar -czf "$OUT_DIR/driveeasy-api.tar.gz" -C "$BUILD_DIR" .

echo "Built $OUT_DIR/driveeasy-api.tar.gz (version $VERSION)"
