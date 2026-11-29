#!/bin/bash
# Creates the MBS User Service and its Ingest Session for each on-air channel, through the application provider, and asks the
# MBS Client to join it: step 7 of the demo's start-all.sh, in a container that shares the UE's network namespace (the
# client's API is on its loopback).
set -euo pipefail
export REPOS_ROOT="${REPOS_ROOT:-/opt/repos}"
cd "$REPOS_ROOT/rt-mbs/rt-mbs-examples/scripts/mbs-broadcast-demo"
source ./env.sh
source ./lib.sh
ensure_dirs

# 06-provision-live-service.sh reaches the provider on 127.0.0.1: relay it to the provider's container
socat "TCP-LISTEN:$PROVIDER_PORT,bind=127.0.0.1,fork,reuseaddr" "TCP:10.44.44.40:$PROVIDER_PORT" &

wait_for_http "http://127.0.0.1:$PROVIDER_PORT/" 180 || die "the application provider does not answer"
wait_for_http "http://127.0.0.1:$MBS_CLIENT_API_PORT/mbs-client-api/services" 180 || die "the MBS Client does not answer"

# The entry point must be servable before the session is created: the MBSTF fetches it once and does not retry
while IFS=$'\t' read -r ch_id ch_name ch_stream ch_ssm; do
    log "waiting for $ch_stream/manifest.mpd to be servable"
    ok=0
    for _ in $(seq 1 90); do
        body=$(curl -s -m 5 "http://$MEDIA_HOST:$MEDIA_PORT/$ch_stream/manifest.mpd" 2>/dev/null || true)
        if [[ "$body" == *"<MPD"* && "$body" == *"<S "* ]]; then ok=1; break; fi
        sleep 2
    done
    [[ $ok -eq 1 ]] || die "no usable manifest at http://$MEDIA_HOST:$MEDIA_PORT/$ch_stream/manifest.mpd"
done < <(onair_rows)

while IFS=$'\t' read -r ch_id ch_name ch_stream ch_ssm; do
    log "$ch_name ($ch_stream)"
    BYPASS_SERVICE_ID="https://mwc-tv-radio.ebu.io/services/$ch_stream" \
        BYPASS_SERVICE_NAME="$ch_name" \
        BYPASS_SERVICE_DESC="Looping live DASH" \
        BCAST_SSM_DEST="$ch_ssm" \
        PRESENTATION_PATH="$ch_stream/manifest.mpd" \
        SESSION_MAX_BITRATE="${BYPASS_MAX_BITRATE:-6 Mbps}" \
        ./06-provision-live-service.sh
done < <(onair_rows)
log "provisioned: open http://localhost:3050/ and press Play on the service"
