#!/bin/bash
# Creates the live DASH MBS User Service and its Ingest Session through the application provider
# as a MULTICAST service, then asks the MBS Client to join it.
#
# This is the Multicast counterpart of ../mbs-broadcast-demo/06-provision-live-service.sh. The
# media, the operating mode and the announcement channel are deliberately identical to it: the
# Distribution Session runs in OBJECT_STREAMING with the presentation manifest as its entry point
# (the mode 3GPP recommends for DASH, TS 26.517 clause 6.2.3.5), and the MBSF runs the Service
# Announcement carousel itself. Only two things differ, and both are below:
#
#   1. servType is MULTICAST, which is what makes the MBSF ask the MB-SMF for a Multicast MBS
#      Session rather than a Broadcast one.
#   2. mbsSessionId carries a TMGI the AF chooses, not an SSM. Both forms are valid for a
#      multicast session (TS 23.247 V18.8.0 clause 6.5.1: "-TMGI (for broadcast and multicast MBS
#      sessions);" and "-source specific IP multicast address (for multicast MBS sessions)."), but
#      this demo needs the TMGI form specifically -- see env.sh's own MBS Multicast section for
#      why the value cannot be one the MB-SMF allocates.
#
# Inputs (all defaulted in env.sh or by the caller):
#   PRESENTATION_PATH   manifest to distribute, relative to the media server's public directory
#   SESSION_MAX_BITRATE session maximum bit rate
#   CLIENT_API          the MBS Client's local API
#   CLIENT_CURL         command prefix that reaches it (the client runs inside $NETNS here)
#
# The two halves can be run separately, and start-all.sh does run them separately. Creating the
# service and its Ingest Session needs only the provider and the MBSF, while activating needs the
# MBS Client, which needs the UE's PDU session. Creating first means the MBS Session exists before
# the UE attaches, which is what lets the SMF's join bridge find it by TMGI at PDU Session
# Establishment; created afterwards, the bridge has already fired against nothing.
#
#   --provision-only   create the MBS User Service and Ingest Session, do not activate
#   --activate-only    activate an already-created service on the MBS Client
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source env.sh
source lib.sh

MODE="${1:-all}"
case "$MODE" in
    all|--provision-only|--activate-only) ;;
    *) die "unknown argument: $MODE (expected --provision-only or --activate-only)" ;;
esac

SERVICE_ID="${MCAST_SERVICE_ID}"
SERVICE_CLASS="${MCAST_SERVICE_CLASS:-urn:oma:bcast:oma_bsc:st:1.0}"
SERVICE_NAME="${MCAST_SERVICE_NAME}"
SERVICE_DESC="${MCAST_SERVICE_DESC}"
PRESENTATION_PATH="${PRESENTATION_PATH:-$LIVE_STREAM_NAME/manifest.mpd}"
SESSION_MAX_BITRATE="${SESSION_MAX_BITRATE:-${BYPASS_MAX_BITRATE:-6 Mbps}}"

# Application-layer FEC, off by default for the same reason as in the Broadcast demo: see that
# script's own comment for the full reasoning. Multicast does not change the argument -- this
# fork's multicast path has no retransmission either -- so the same default and the same override
# apply here.
FEC_SCHEME="${FEC_SCHEME:-urn:ietf:rmt:fec:encoding:0}"
FEC_OVERHEAD="${FEC_OVERHEAD:-20}"
if [ "$FEC_SCHEME" = "urn:ietf:rmt:fec:encoding:0" ]; then
    FEC_CONFIG_JSON=""
else
    FEC_CONFIG_JSON="\"fecConfig\": { \"fecScheme\": \"$FEC_SCHEME\", \"fecOverHead\": $FEC_OVERHEAD },"
fi

# restrictedFlag. TS 29.580 V18.8.0 table 6.2.6.2.3-1, row restrictedFlag: "Represents an
# indication that this MBS Distribution Session is not open to any UE, i.e. restricted to a set of
# UEs according to their MBS related subscription information." It is applicable only to a
# MULTICAST service, which is why it appears in this script and not in the Broadcast one, and the
# MBSF rejects it on a BROADCAST service.
#
# true here, deliberately: this demo authorizes the join against the subscriber's own MBS
# subscription data (01-start-core-nfs.sh grants it), which is the "restricted to a set of UEs"
# case. Setting it false would ask the network to admit any UE and make the subscription data the
# demo provisions irrelevant.
RESTRICTED_FLAG="${MCAST_RESTRICTED_FLAG:-true}"

PROVIDER_URL="http://127.0.0.1:$PROVIDER_PORT"
PROVIDER_AUTH="$PROVIDER_AUTH_USER:$PROVIDER_AUTH_TOKEN"
CLIENT_API="${CLIENT_API:-http://127.0.0.1:$MBS_CLIENT_API_PORT/mbs-client-api}"
CLIENT_CURL="${CLIENT_CURL:-curl}"

if [ "$MODE" != "--activate-only" ]; then
    # The provider is a Node server and takes its time to bind; posting into a socket that is not
    # listening yet fails as "HTTP 000", which says nothing about the cause.
    wait_for_http "$PROVIDER_URL/" "${PROVIDER_WAIT_SECS:-90}" || \
        die "the application provider is not listening on $PROVIDER_URL after ${PROVIDER_WAIT_SECS:-90}s.
  See $LOG_DIR/provider.log; it is started by 05-start-client-and-app.sh."

    log "creating the MULTICAST MBS User Service and its Ingest Session via the provider"
    svc_id=$(post_for_id "MBS User Service creation" "$PROVIDER_URL/mbs-user-services" "$PROVIDER_AUTH" "{
          \"extServiceIds\": [\"$SERVICE_ID\"],
          \"servType\": \"MULTICAST\",
          \"servClass\": \"$SERVICE_CLASS\",
          \"servAnnModes\": [\"VIA_MBS_DISTRIBUTION_SESSION\"],
          \"servNameDescs\": [{\"servName\": \"$SERVICE_NAME\", \"servDescrip\": \"$SERVICE_DESC\", \"language\": \"eng\"}],
          \"mainServLang\": \"eng\"
        }")
    echo "$svc_id" > "$STATE_DIR/multicast_service_id"
    log "MBS User Service: $svc_id"

    # locationDependent is deliberately absent here, unlike the Broadcast demo which sets it true.
    # TS 29.580 V18.8.0 table 6.2.6.2.3-1, NOTE 2 makes an SSM-identified session with
    # locationDependent true request a TMGI from the MB-SMF; this session already carries the AF's own
    # TMGI, so asking for allocation as well would be contradictory. The library the MBSF uses treats
    # an AF-supplied TMGI and a TMGI-allocation request as mutually exclusive.
    ing_id=$(post_for_id "Ingest Session creation" "$PROVIDER_URL/ingest-sessions" "$PROVIDER_AUTH" "{
          \"mbsUserServId\": \"$svc_id\",
          \"mbsDisSessInfos\": { \"AP_MBS_SESSION_1\": {
              \"mbsSessionId\": { \"tmgi\": { \"mbsServiceId\": \"$MCAST_TMGI_MBS_SERVICE_ID\",
                                              \"plmnId\": { \"mcc\": \"$MCAST_TMGI_MCC\",
                                                            \"mnc\": \"$MCAST_TMGI_MNC\" } } },
              \"restrictedFlag\": $RESTRICTED_FLAG,
              \"mbsDistSessState\": \"ACTIVE\",
              \"maxContBitRate\": \"$SESSION_MAX_BITRATE\",
              $FEC_CONFIG_JSON
              \"distrMethod\": \"OBJECT\",
              \"objDistrInfo\": { \"operatingMode\": \"STREAMING\", \"objAcqMethod\": \"PULL\",
                \"objIngUri\": \"http://$MEDIA_HOST:$MEDIA_PORT/\", \"objAcqIds\": [\"$PRESENTATION_PATH\"] } } },
          \"suppFeat\": \"3\"
        }")
    echo "$ing_id" > "$STATE_DIR/ingest_session_id"
    log "Ingest Session: $ing_id"
fi

# The client learns the service from the announcement channel by itself; this only waits for that
# to arrive before asking it to join. A client does not join an announced service on its own.
#
# Note what this activation is and is not. It is the application-layer join: the MBS Client
# starting FLUTE reception on the announced session. It is not TS 23.247 clause 7.2.1.3's
# UE-originated NAS multicast join, which happens a layer below and is fired here by the SMF's
# test-only bridge at PDU Session Establishment (see 01-start-core-nfs.sh). The two are
# independent, and on this demo the NAS-level join has already happened by the time this runs.
[ "$MODE" = "--provision-only" ] && exit 0

log "waiting for the client to learn the service from the announcement, then activating"
for _ in $(seq 1 45); do
    $CLIENT_CURL -s -m 10 "$CLIENT_API/services" 2>/dev/null | grep -q "$SERVICE_ID" && break
    sleep 2
done
$CLIENT_CURL -s -m 30 --get --data-urlencode "external-service-id=$SERVICE_ID" \
    "$CLIENT_API/services/activate" -o /dev/null -w '' || true
log "activation requested"
