#!/usr/bin/env bash
# Build the React app and publish it to S3 + CloudFront.
#
# Required environment variables:
#   WEB_BUCKET        e.g. driveeasy-demo-web-123456789012
#   DISTRIBUTION_ID   e.g. E1234567890ABC
#
# Optional:
#   API_BASE_URL      baked into the build, e.g. https://api.example.com
set -euo pipefail

: "${WEB_BUCKET:?Set WEB_BUCKET to the Terraform web bucket}"
: "${DISTRIBUTION_ID:?Set DISTRIBUTION_ID to the CloudFront distribution ID}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WEB_DIR="$ROOT/web"

cd "$WEB_DIR"

if [ -n "${API_BASE_URL:-}" ]; then
  export VITE_API_BASE_URL="$API_BASE_URL"
fi

npm ci
npm run build

# Hashed assets can be cached forever. index.html must never be cached, or
# users keep loading an old bundle after a deploy.
aws s3 sync dist "s3://$WEB_BUCKET" \
  --delete \
  --exclude index.html \
  --cache-control "public,max-age=31536000,immutable"

aws s3 cp dist/index.html "s3://$WEB_BUCKET/index.html" \
  --cache-control "no-cache,no-store,must-revalidate" \
  --content-type "text/html; charset=utf-8"

aws cloudfront create-invalidation \
  --distribution-id "$DISTRIBUTION_ID" \
  --paths "/*"

echo "Deployed the SPA to s3://$WEB_BUCKET and invalidated $DISTRIBUTION_ID."
