#!/bin/bash
# Starts MBSTF (rt-mbs-transport-function) then MBSF (rt-mbs-function), in that order --
# MBSF's own Nmb8 client needs MBSTF's distSessionAPI already registered with the NRF.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source env.sh
source lib.sh
ensure_dirs

require_file "$MBSTF_BUILD/src/mbstf/open5gs-mbstfd"
require_file "$MBSF_BUILD/src/mbsf/open5gs-mbsfd"
wait_for_tcp "$NRF_ADDR" "$SBI_PORT" 5 || die "NRF is not up yet -- run 01-start-core-nfs.sh first"

# How the MBSTF reads its SBI section depends on the Open5GS it is built against. An MBSTF built against the
# Release 19 uplift of Open5GS (Open5GS 2.8) reads it as the other network functions do: mbstf.sbi.server and
# mbstf.sbi.client.nrf, with no top-level sbi: and nrf:. Earlier builds read the older form, a list of
# addr/port under mbstf.sbi, a top-level sbi: for TLS and a top-level nrf:. MBSTF_CONFIG_FORM=uplift selects the
# first; the default, legacy, is the second.
case "${MBSTF_CONFIG_FORM:-legacy}" in
    uplift)
        MBSTF_YAML_TOP=""
        MBSTF_YAML_SBI="    sbi:
      server:
        - address: $MBSTF_SBI_ADDR
          port: $SBI_PORT
      client:
        nrf:
          - uri: http://$NRF_ADDR:$SBI_PORT"
        MBSTF_YAML_NRF=""
        ;;
    legacy)
        MBSTF_YAML_TOP="sbi:
  server:
    no_tls: true
  client:
    no_tls: true
"
        MBSTF_YAML_SBI="    sbi:
      - addr: $MBSTF_SBI_ADDR
        port: $SBI_PORT"
        MBSTF_YAML_NRF="
nrf:
    sbi:
      - addr:
          - $NRF_ADDR
        port: $SBI_PORT"
        ;;
    *) die "MBSTF_CONFIG_FORM must be legacy or uplift, not '${MBSTF_CONFIG_FORM}'" ;;
esac

# MBS_AS=1 runs the MBS AS co-located with the MBSTF (TS 26.502 clause 4.3.4) and has the MBSF announce it as the object repair server
# (hostedBy: mbstf). It listens on the root-namespace end of the veth pair, which a client reaches over its PDU session as it reaches MBS-5.
MBSTF_YAML_MBSAS=""
MBSF_YAML_REPAIR=""
if [[ "${MBS_AS:-0}" == 1 ]]; then
    MBSAS_ADDR="${MBSAS_ADDR:-$VETH_ROOT_ADDR}"
    MBSAS_PORT="${MBSAS_PORT:-8889}"
    MBSTF_YAML_MBSAS="    mbsAs:
      - addr: $MBSAS_ADDR
        port: $MBSAS_PORT
    repairRetentionSeconds: ${REPAIR_RETENTION_SECONDS:-3600}"
    MBSF_YAML_REPAIR="  objectRepairParameters:
    offsetTime: ${REPAIR_OFFSET_TIME:-1}
    randomTimePeriod: ${REPAIR_RANDOM_TIME_PERIOD:-2}
    objectRepairBaseLocator: http://$MBSAS_ADDR:$MBSAS_PORT
    hostedBy: mbstf
"
fi

# MBS_TLS=1 serves the MBS AF (MBS-1, MBS-5 and MBS-11), the MBS AS and the object push server over HTTPS (TS 26.517 V19.3.0 clause 8.2.1.1: "TLS [24]
# shall be supported on these interfaces") under one demo certificate that names the demo's addresses, and has the MBSTF and the MBS Client trust it
# (mbstf.tlsCaFile, tls_ca_file). The certificate is self-signed, valid for 30 days, and made here once per run directory.
MBSF_YAML_TLS=""
MBSTF_YAML_TLS=""
MBSTF_YAML_TLSCA=""
MBSF_YAML_TLSCA=""
MBSTF_YAML_ADVERTISE=""
URL_SCHEME=http
if [[ "${MBS_TLS:-0}" == 1 ]]; then
    TLS_DIR="$GEN_CONF_DIR/tls"
    mkdir -p "$TLS_DIR"
    if [[ ! -s "$TLS_DIR/server.crt" || ! -s "$TLS_DIR/server.key" ]]; then
        openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=mbs-demo" \
            -addext "subjectAltName=IP:$MBSAF_ADDR,IP:$VETH_ROOT_ADDR,IP:$MBSTF_INGEST_ADDR,IP:127.0.0.1,DNS:localhost" \
            -keyout "$TLS_DIR/server.key" -out "$TLS_DIR/server.crt" 2>/dev/null || die "could not make the demo certificate (openssl)"
    fi
    chmod 644 "$TLS_DIR/server.crt" "$TLS_DIR/server.key"
    URL_SCHEME=https
    MBSF_YAML_TLS="
      tls:
        pem: $TLS_DIR/server.crt
        key: $TLS_DIR/server.key"
    MBSTF_YAML_TLS="
        tls:
          pem: $TLS_DIR/server.crt
          key: $TLS_DIR/server.key"
    MBSTF_YAML_TLSCA="    tlsCaFile: $TLS_DIR/server.crt"
    MBSF_YAML_TLSCA="  tlsCaFile: $TLS_DIR/server.crt"
    MBSTF_YAML_ADVERTISE="
        advertise: $MBSTF_INGEST_ADDR"
    MBSTF_YAML_MBSAS="${MBSTF_YAML_MBSAS/port: $MBSAS_PORT/port: $MBSAS_PORT$MBSTF_YAML_TLS}"
    MBSF_YAML_REPAIR="${MBSF_YAML_REPAIR/http:\/\//https://}"
fi

cat > "$GEN_CONF_DIR/mbstf.yaml" <<EOF
logger:
  level: debug

global:

${MBSTF_YAML_TOP}
mbstf:
    # mbstf.pathMtu is left at its 1500 byte default, which is the MTU of every interface these
    # packets cross here: veth-h into the core's namespace, and tun_bcastue on the UE side.
${MBSTF_YAML_SBI}
    distSessionAPI:
      - addr: $MBSTF_DISTSESSION_ADDR
        port: $SBI_PORT
    packetIngest:
      - addr: $MBSTF_INGEST_ADDR
        port: 0
    httpPushIngest:
      - addr: $MBSTF_INGEST_ADDR
        port: 0${MBSTF_YAML_ADVERTISE}${MBSTF_YAML_TLS}
${MBSTF_YAML_TLSCA}
${MBSTF_YAML_MBSAS}
    totalMaxBitRateSoftLimit: 1000
    consecutiveIngestFailuresBeforeDeactivate: 5
    packetModeSchedulingQueueSize: 131072
    serverResponseCacheControl:
      - distMaxAge: 60
        ObjectMaxAge: 60
${MBSTF_YAML_NRF}
EOF

cat > "$GEN_CONF_DIR/mbsf.yaml" <<EOF
logger:
  level: debug

global:
  max:
    ue: 128

mbsf:
${MBSF_YAML_TLSCA}
  sbi:
    server:
      - address: $MBSF_ADDR
        port: $SBI_PORT
    client:
      nrf:
        - uri: http://$NRF_ADDR:$SBI_PORT

  mbsUserServices:
    - addr: $MBSF_ADDR
      port: $SBI_PORT
${MBSF_YAML_REPAIR}
  mbsUserDataIngestSession:
    - addr: $MBSF_ADDR
      port: $SBI_PORT

  serverResponseCacheControl:
    - defaultMaxAge: 60
      mbsUserServiceMaxAge: 60
      mbsUserDataIngestSessionMaxAge: 60

  userServiceAnnouncement:
    # How often the User Service Announcement Channel repeats its bundle, in milliseconds. This is
    # the per-object repetitionInterval of the announcement channel's own object manifest
    # (TS 26.517 clause 6.1.2, and clause 5.3.1A for why that channel is a carousel at all), which
    # the MBSF authors itself.
    #
    # 10 s is enough for a receiver to acquire the bundle over the radio path. A shorter interval
    # was tried while the announcement session was being starved of PDCCH candidates by a
    # continuously-loaded content session, on the theory that repeating more often would compensate;
    # it did not, because the constraint was the scheduling order rather than the offered rate.
    # With that fixed in the gNB scheduler the announcement drains normally and this can stay where
    # it was. Overridable if a deployment wants faster acquisition.
    announcementRepetitionTime: ${ANNOUNCEMENT_REPETITION_MS:-10000}
    ssmPort: 3000
    ssmSourceAddress: $MBSF_ADDR
    ssmDestinationAddress: 232.0.0.1
    # mbr governs this carousel's own real on-air pacing (same effect as the content
    # Distribution Session's own maxContBitRate, see env.sh's own INGEST_MAX_BITRATE
    # comment) -- the announcement bundle only needs a few hundred bps even at this
    # repetition rate, so 10 Mbps here was just an oversized, effectively-unlimited
    # ceiling. Found live: with no real pacing, the announcement's two ALC packets went
    # out ~1-2ms apart (confirmed via MBSTF's own "sending TOI" debug log), too tight
    # for the gNB's RLC/scheduler to reliably service both -- the same real-time-headroom
    # issue already found and fixed for content at 500 Kbps, just never applied here.
    mbr: 500 Kbps
    docRoot: $MBSF_CACHE_DIR

  broadcastDistribution:
    sourceAddress: $BCAST_SSM_SOURCE
    destinationAddress: $BCAST_SSM_DEST

  nrParameters:
    - freqBandIndicator: $NR_BAND
      aRFCNValue: $NR_DL_ARFCN

  activeDistributionSessionsSoftLimit: 1000
  activeUserServicesSoftLimit: 50
  actPeriodGoToEstablishedState: 60

mbsaf:
  server:
    - addr: $MBSAF_ADDR
      port: 8888${MBSF_YAML_TLS}
    # Second listener on the root-namespace end of the veth pair. This server carries the
    # User Service Description retrieval API -- TS 26.517 V18.6.0 clause 9.2.2: "The User
    # Service Description retrieval API is accessible from the MBS AF at reference point MBS5
    # and from the MBSTF Client at reference point MBS7' through the following URL base path:"
    # -- and MBS5 is a unicast reference point the MBS Client reaches over its PDU session.
    # \$MBSAF_ADDR is a 127.0.0.0/8 address: fine for the other core NFs, which share the root
    # namespace, but from the UE's namespace 127/8 is that namespace's own loopback, so the
    # MBS5 half of TS 26.502 V18.6.0 clause 4.5.31's Service announcement modes was
    # unreachable. The real MBS AF serves the real API on both addresses; nothing is proxied.
    - addr: $VETH_ROOT_ADDR
      port: 8888${MBSF_YAML_TLS}
EOF

log "starting MBSTF"
run_bg "MBSTF" mbstf "$MBSTF_BUILD/src/mbstf/open5gs-mbstfd" -c "$GEN_CONF_DIR/mbstf.yaml"
wait_for_tcp "$MBSTF_SBI_ADDR" "$SBI_PORT" 15 || die "MBSTF did not come up"

log "starting MBSF"
run_bg "MBSF" mbsf "$MBSF_BUILD/src/mbsf/open5gs-mbsfd" -c "$GEN_CONF_DIR/mbsf.yaml"
wait_for_tcp "$MBSF_ADDR" "$SBI_PORT" 15 || die "MBSF did not come up"

log "MBSTF/MBSF up"
