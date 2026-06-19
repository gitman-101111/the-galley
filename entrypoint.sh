#!/bin/bash
set -eo pipefail

if [[ -z "${BUILD_CRON:-}" ]]; then
    exec /build.sh "$@"
fi

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Cron mode enabled. Schedule: ${BUILD_CRON}"
printf '%s /bin/bash -c "/build.sh || kill 1"\n' "${BUILD_CRON}" > /tmp/crontab
exec supercronic /tmp/crontab
