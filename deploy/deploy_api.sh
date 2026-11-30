#!/usr/bin/env bash
# Upload a release and roll the Auto Scaling group.
#
# Required environment variables:
#   ARTIFACTS_BUCKET  e.g. driveeasy-demo-artifacts-123456789012
#   ASG_NAME          e.g. driveeasy-demo-app
#
# Optional:
#   VERSION           defaults to the short git SHA
#   WAIT_FOR_REFRESH  true (default) or false
set -euo pipefail

: "${ARTIFACTS_BUCKET:?Set ARTIFACTS_BUCKET to the Terraform artifacts bucket}"
: "${ASG_NAME:?Set ASG_NAME to the Terraform Auto Scaling group name}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${VERSION:-$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo dev)}"
WAIT_FOR_REFRESH="${WAIT_FOR_REFRESH:-true}"

"$ROOT/deploy/build_release.sh" "$VERSION"

aws s3 cp "$ROOT/dist/driveeasy-api.tar.gz" \
  "s3://$ARTIFACTS_BUCKET/releases/$VERSION/driveeasy-api.tar.gz"

# The launch template uses releases/latest by default. Uploading the same
# tarball under both keys lets a pinned release and a rolling release coexist.
aws s3 cp "$ROOT/dist/driveeasy-api.tar.gz" \
  "s3://$ARTIFACTS_BUCKET/releases/latest/driveeasy-api.tar.gz"

aws autoscaling start-instance-refresh \
  --auto-scaling-group-name "$ASG_NAME" \
  --preferences '{"MinHealthyPercentage":50,"InstanceWarmup":120}'

echo "Started instance refresh for $ASG_NAME (release $VERSION)."

if [ "$WAIT_FOR_REFRESH" != "true" ]; then
  echo "WAIT_FOR_REFRESH=false; not waiting."
  exit 0
fi

for _ in $(seq 1 60); do
  STATUS=$(aws autoscaling describe-instance-refreshes \
    --auto-scaling-group-name "$ASG_NAME" \
    --query 'InstanceRefreshes[0].Status' --output text 2>/dev/null || true)

  echo "instance refresh: ${STATUS:-unknown}"

  case "$STATUS" in
    Successful) exit 0 ;;
    Failed|Cancelled|RollbackFailed) exit 1 ;;
  esac

  sleep 15
done

echo "Timed out waiting for the instance refresh." >&2
exit 1
