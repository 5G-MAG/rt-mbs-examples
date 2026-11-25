#!/bin/bash
# The whole MBS Multicast demo. Same encoder, same media server, same OBJECT_STREAMING
# Distribution Session, same provider and player, same gNB/UE pair over ZMQ RF loopback as
# ../mbs-broadcast-demo/start-all.sh. What differs is what the 5GC is asked to build:
#
#   - the MBS User Service is MULTICAST, so the MBSF asks the MB-SMF for a Multicast MBS Session;
#   - the session is identified by a TMGI the AF chooses, not by an SSM;
#   - the UE's join is authorized against real MBS subscription data in the UDM/UDR;
#   - the join itself is fired by the SMF's test-only bridge at PDU Session Establishment,
#     standing in for the UE-originated NAS join no UE here can send.
#
# There is deliberately no RAN-free path in this demo, unlike the Broadcast one. Bypassing the
# gNB/UE would remove the join, the NGAP relay and the MRB -- which is the whole of what makes
# this Multicast rather than a FLUTE stream over loopback.
#
# See README.md for what this exercises, what is real, and what is not.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source env.sh
source lib.sh
ensure_dirs

SEG_DURATION_S="${LIVE_SEG_DURATION:-5}"
PRESENTATION_PATH="${LIVE_PRESENTATION:-$LIVE_STREAM_NAME/manifest.mpd}"
SESSION_MAX_BITRATE="${BYPASS_MAX_BITRATE:-6 Mbps}"

require_file "$GNB_BIN"
require_file "$UE_BIN"
require_cmd ffmpeg
require_cmd curl

# Start from zero unless told otherwise: a run on top
# of a previous one fails far from its cause, most often as an SSM still held by a surviving MBSF.
if [[ "${DEMO_KEEP_RUNNING:-0}" != "1" ]]; then
    reset_demo
fi

log "=== 1/8 network namespace ==="
./00-setup-netns.sh

log "=== 2/8 core NFs and MBS functions ==="
./01-start-core-nfs.sh
./02-start-mbs-function.sh

log "=== 3/8 media server ==="
./03-start-media-server.sh

if [[ -n "${LIVE_PRESENTATION:-}" ]]; then
    log "=== 4/8 using the existing presentation $LIVE_PRESENTATION ==="
    [[ -f "$MEDIA_DIR/public/$PRESENTATION_PATH" ]] || \
        die "no presentation at $MEDIA_DIR/public/$PRESENTATION_PATH"
else
    log "=== 4/8 looping live encoder ==="
    if pgrep -f "live-encoder.sh|ffmpeg -re -fflags .*$LIVE_STREAM_NAME" >/dev/null 2>&1; then
        log "live encoder already running, leaving it alone"
    else
        LIVE_SEG_DURATION="$SEG_DURATION_S" nohup ./live-encoder.sh > "$LOG_DIR/live-encoder.log" 2>&1 &
        disown
    fi
    log "waiting for the encoder's first segments"
    for _ in $(seq 1 60); do
        [[ $(ls "$MEDIA_DIR/public/$LIVE_STREAM_NAME"/chunk-stream0-*.m4s 2>/dev/null | wc -l) -ge 2 ]] && break
        sleep 2
    done
    [[ $(ls "$MEDIA_DIR/public/$LIVE_STREAM_NAME"/chunk-stream0-*.m4s 2>/dev/null | wc -l) -ge 2 ]] || \
        die "the encoder produced no segments in 120s; see $LOG_DIR/live-encoder.log"
fi

# The entry point must be servable before the session is created: the MBSTF fetches it once and
# does not retry, so a session created too early comes up healthy and then delivers nothing.
log "waiting for $PRESENTATION_PATH to be servable"
manifest_ready=0
for _ in $(seq 1 60); do
    body=$(curl -s -m 5 "http://$MEDIA_HOST:$MEDIA_PORT/$PRESENTATION_PATH" 2>/dev/null || true)
    if [[ "$body" == *"<MPD"* && "$body" == *"<S "* ]]; then manifest_ready=1; break; fi
    sleep 2
done
[[ $manifest_ready -eq 1 ]] || die "the media server never served a usable manifest at
  http://$MEDIA_HOST:$MEDIA_PORT/$PRESENTATION_PATH"

# The MBS Session has to exist before the UE attaches. The SMF's test-only join bridge fires at
# PDU Session Establishment and looks the session up by the TMGI in env.sh; if the session has not
# been created yet, it finds nothing, logs "no MBS Session Context found for TMGI", and the UE
# never joins -- the Service Announcement still reaches the client over unicast, so the demo looks
# half-alive, with no media. Hence: provider, then the session, then the radio.
log "=== 5/8 application provider ==="
./05-start-client-and-app.sh --provider-only

if [[ "${MCAST_PROVISION:-1}" == "1" ]]; then
    log "=== 6/8 MULTICAST service and ingest session, via the provider ==="
    PRESENTATION_PATH="$PRESENTATION_PATH" SESSION_MAX_BITRATE="$SESSION_MAX_BITRATE" \
        ./06-provision-multicast-service.sh --provision-only
else
    # start-systems.sh's path: everything up, nothing provisioned, so the service and its Ingest
    # Session can be created by hand from the provider. Create it before the UE attaches, for the
    # reason above, and give it the TMGI the UE will join.
    log "=== 6/8 skipped: MCAST_PROVISION=0, provision from the provider yourself ==="
    log "  The session you create must carry TMGI $MCAST_TMGI_MBS_SERVICE_ID"
    log "  (MCC $MCAST_TMGI_MCC / MNC $MCAST_TMGI_MNC), which is what the UE joins at attach."
fi

log "=== 7/8 gNB and UE ==="
./04-start-ran.sh

log "=== 8/8 MBS client (in $NETNS, on the UE's PDU session) and application ==="
./05-start-client-and-app.sh --no-provider

if [[ "${MCAST_PROVISION:-1}" == "1" ]]; then
    # The client's API lives inside the network namespace here, so reach it from there.
    CLIENT_API="http://127.0.0.1:$MBS_CLIENT_API_PORT/mbs-client-api" \
        CLIENT_CURL="sudo -n ip netns exec $NETNS curl" \
        ./06-provision-multicast-service.sh --activate-only
fi

log ""
log "=== all up (gNB + UE, Multicast) ==="
log "  Application (player):  http://localhost:$APP_PORT/  (also http://$VETH_NS_ADDR:$APP_PORT/)"
log "  Application-provider:  http://127.0.0.1:$PROVIDER_PORT/  (login: $PROVIDER_AUTH_USER / $PROVIDER_AUTH_TOKEN)"
log "  Presentation manifest: http://$MEDIA_HOST:$MEDIA_PORT/$PRESENTATION_PATH"
log "  Logs:                  $LOG_DIR/"
log ""
log "  What the client holds (its API is inside $NETNS):"
log "    sudo ip netns exec $NETNS curl -s http://127.0.0.1:$MBS_CLIENT_API_PORT/mbs-client-api/content"
log "  To stop everything: ./stop-all.sh   (it stops the encoder too)"
log ""
log "  Multicast-specific things to check, in this order:"
log "    grep -i 'test_only\|multicast' $LOG_DIR/smf.log     # the join trigger and its authorization"
log "    grep -i 'MBS Multicast gNB Context' $LOG_DIR/amf.log # the AMF's Distribution Setup relay"
log "    grep -i 'multicast\|G-RNTI' $LOG_DIR/gnb.log         # the MRB and the bridged G-RNTI"
log "    grep -i 'multicast\|4_1\|4_2' $LOG_DIR/ue_bcast.log      # the UE blind-searching that G-RNTI"
log "    grep -i 'mbs-servicetype' $MBSF_CACHE_DIR/*/*.sdp     # should read 'multicast <TMGI>'"
