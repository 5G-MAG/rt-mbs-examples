#!/bin/bash
# Starts the 5G core network functions this demo needs, in the root network namespace,
# on loopback addresses (see env.sh). Generates their config files from this project's
# own working values -- not the stale placeholder paths in
# scripts/tmux/mbs-function-tutorial/mbs-function-tutorial.sh.
#
# Order: NRF first (everything else registers with it), then the NF cluster, then
# UPF/SMF/AMF last (SMF's pfcp client needs UPF up; AMF's ngap server needs $NETNS -- see
# 00-setup-netns.sh -- to already exist).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source env.sh
source lib.sh
ensure_dirs

require_file "$OPEN5GS_BUILD/src/nrf/open5gs-nrfd"
require_file "$OPEN5GS_BUILD/src/upf/open5gs-upfd"
netns_exists || die "run 00-setup-netns.sh first"

if ! systemctl is-active --quiet mongod; then
    log "mongod is not active, starting it"
    ensure_sudo
    sudo -n systemctl start mongod || die "could not start mongod (needed by NRF/UDR)"
    # systemctl returns once the service is started, before mongod accepts connections
    wait_for_tcp 127.0.0.1 27017 30 || die "mongod did not accept connections on 127.0.0.1:27017"
fi

# Before the UDR starts, not after: a UE that registers against a database with no matching SUPI is
# rejected, and the rejection reads as a PLMN problem rather than a provisioning one.
ensure_subscriber
# MBS subscription data for the UE that will join the Multicast session.
#
# This is what makes the join authorization real rather than assumed. TS 23.247 V18.8.0
# clause 7.2.1.3 step 4: "The SMF determines whether the user is authorized to join the
# Multicast MBS session taking into account the MBS subscription data received from the UDM
# and the Any UE indication if received from the MB-SMF." The SMF fetches that data from the
# UDM, which serves it from the UDR, which reads these two fields off the subscriber
# document. Without them the join is refused, which is the correct behaviour and looks like
# a broken demo.
#
# The subscriber itself is created by ensure_subscriber above, as in the Broadcast demo. Only the
# MBS fields are added here, idempotently, so re-running costs nothing and an existing subscriber is
# not otherwise disturbed.
require_cmd mongosh
log "granting MBS subscription data to $MCAST_UE_IMSI (TMGI $MCAST_TMGI_MBS_SERVICE_ID)"
mbs_sub_result=$(mongosh --quiet open5gs --eval "
    const r = db.subscribers.updateOne(
        { imsi: '$MCAST_UE_IMSI' },
        { \$set: {
            mbs_allowed: true,
            mbs_allowed_session_id: [ { mbs_service_id: '$MCAST_TMGI_MBS_SERVICE_ID',
                                        mcc: '$MCAST_TMGI_MCC', mnc: '$MCAST_TMGI_MNC' } ] } });
    print(r.matchedCount);
" 2>/dev/null | tr -d '[:space:]') || die "mongosh failed while updating subscriber $MCAST_UE_IMSI"
if [[ "$mbs_sub_result" != "1" ]]; then
    die "no subscriber $MCAST_UE_IMSI in the open5gs database after ensure_subscriber: the subscriber the UE
  attaches with must be the one this demo grants the MBS subscription data to (see MCAST_UE_IMSI in env.sh)."
fi

gen_nf_yaml() {
    # gen_nf_yaml <name> <addr> [extra_yaml_lines...]
    local name="$1" addr="$2"
    cat > "$GEN_CONF_DIR/${name}.yaml"
}

gen_nf_yaml nrf "$NRF_ADDR" <<EOF
logger:
  level: info
global:
db_uri: mongodb://127.0.0.1/open5gs
nrf:
  sbi:
    server:
      - address: $NRF_ADDR
        port: $SBI_PORT
EOF

for pair in "ausf:$AUSF_ADDR" "udm:$UDM_ADDR" "pcf:$PCF_ADDR" "nssf:$NSSF_ADDR" "bsf:$BSF_ADDR" "udr:$UDR_ADDR"; do
    nf="${pair%%:*}"; addr="${pair##*:}"
    extra=""
    if [[ "$nf" == "udm" ]]; then
        extra="  hnet:
    - id: 1
      scheme: 1
      key: $OPEN5GS_BUILD/configs/open5gs/hnet/curve25519-1.key
    - id: 2
      scheme: 2
      key: $OPEN5GS_BUILD/configs/open5gs/hnet/secp256r1-2.key
"
    fi
    if [[ "$nf" == "nssf" ]]; then
        extra_nsi="      nsi:
        - uri: http://$NRF_ADDR:$SBI_PORT
          s_nssai:
            sst: 1
            sd: 1
"
    else
        extra_nsi=""
    fi
    cat > "$GEN_CONF_DIR/${nf}.yaml" <<EOF
logger:
  level: info
global:
db_uri: mongodb://127.0.0.1/open5gs
${nf}:
${extra}  sbi:
    server:
      - address: $addr
        port: $SBI_PORT
    client:
      nrf:
        - uri: http://$NRF_ADDR:$SBI_PORT
${extra_nsi}
EOF
done

cat > "$GEN_CONF_DIR/amf.yaml" <<EOF
logger:
  level: debug
global:
amf:
  sbi:
    server:
      - address: $AMF_ADDR
        port: $SBI_PORT
    client:
      nrf:
        - uri: http://$NRF_ADDR:$SBI_PORT
  ngap:
    server:
      - address: $VETH_ROOT_ADDR
  guami:
    - plmn_id:
        mcc: $PLMN_MCC
        mnc: $PLMN_MNC
      amf_id:
        region: 2
        set: 1
  tai:
    - plmn_id:
        mcc: $PLMN_MCC
        mnc: $PLMN_MNC
      tac: $TAC
  plmn_support:
    - plmn_id:
        mcc: $PLMN_MCC
        mnc: $PLMN_MNC
      s_nssai:
        - sst: 1
          sd: 1
  security:
      integrity_order : [ NIA2, NIA1, NIA0 ]
      ciphering_order : [ NEA0, NEA1, NEA2 ]
  network_name:
    full: 5G-MAG MBS
  amf_name: 5g-mag-amf-with-mbs-0
  # TS 23.527 cl. 8.3.2.2: the AMF sets a Broadcast MBS session up again in an NG-RAN that restarts or comes back.
  mbs:
    restoration: amf
    # A gNB that restarts answers the first restoring Setup Request with a Failure until its DU and CU-UP are connected:
    # the AMF tries again after this many seconds.
    reestablish_after: 3
  time:
    t3512:
      value: 540
EOF

# AMF2=1 starts a second AMF of the same AMF set (GUAMI pointer 1, its own SBI address and its own NGAP address on the
# registered port 38412), for the tests that need two AMFs: the choice of an AMF per request, and the takeover of a
# session by an alternative AMF (TS 23.527 cl. 8.3.2.4). The gNB attaches to it for MBS signalling only (04-start-ran.sh).
if [[ "${AMF2:-0}" == 1 ]]; then
    AMF2_ADDR="${AMF2_ADDR:-127.0.0.55}"
    sed -e "s/address: ${AMF_ADDR}\$/address: ${AMF2_ADDR}/" \
        -e "s/address: ${VETH_ROOT_ADDR}\$/address: ${AMF2_NGAP_ADDR}/" \
        -e "s/amf_name: 5g-mag-amf-with-mbs-0/amf_name: 5g-mag-amf-with-mbs-1/" \
        -e "s/^        set: 1\$/        set: 1\n        pointer: 1/" \
        "$GEN_CONF_DIR/amf.yaml" > "$GEN_CONF_DIR/amf2.yaml"
fi

cat > "$GEN_CONF_DIR/smf.yaml" <<EOF
logger:
  level: info
global:
db_uri: mongodb://127.0.0.1/open5gs
smf:
  # The MB-SMF asks an AMF again for the broadcast context of a session after this many seconds when its Create failed,
  # as when the AMF restarted and no gNB is connected to it yet (the AMF answers 500; TS 29.518 has no code of its own).
  mbsContextRetryDelay: 2
  sbi:
    server:
      - address: $SMF_ADDR
        port: $SBI_PORT
    client:
      nrf:
        - uri: http://$NRF_ADDR:$SBI_PORT
  pfcp:
    server:
      - address: $SMF_ADDR
    client:
      upf:
        - address: $UPF_ADDR
  gtpc:
    server:
      - address: $SMF_ADDR
  gtpu:
    server:
      - address: $SMF_ADDR
  session:
    - subnet: 10.45.0.0/16
      gateway: 10.45.0.1
  dns:
    - 8.8.8.8
    - 8.8.4.4
  mtu: 1400
  info:
    - s_nssai:
        - sst: 1
          sd: 1
          dnn:
            - internet
      tai:
        - plmn_id:
            mcc: $PLMN_MCC
            mnc: $PLMN_MNC
          tac: $TAC
  # TEST-ONLY, NON-STANDARD BRIDGE, and the one thing in this 5GC that is not a real
  # implementation of a 3GPP procedure. It stands in for TS 23.247 V18.8.0 clause 7.2.1.3
  # step 1, the UE-originated NAS multicast join, which no UE in this project can send.
  #
  # Everything downstream of the substitution is real: the SMF correlates the TMGI against
  # a real MBS Session, authorizes the join against real UDM subscription data, tracks the
  # join, and sends a real PDUSessionResourceModifyRequestTransfer to the gNB over NGAP.
  # See src/smf/test-only-mbs-join.h in the open5gs checkout for the full contract.
  #
  # It fires on PDU Session Establishment for any UE, so the TMGI has to be known before
  # this process starts -- which is why the Distribution Session below is provisioned with
  # an AF-chosen TMGI rather than one the MB-SMF allocates.
  test_only_mbs_join:
    tmgi:
      mbs_service_id: $MCAST_TMGI_MBS_SERVICE_ID
      plmn_id:
        mcc: $MCAST_TMGI_MCC
        mnc: $MCAST_TMGI_MNC
  # Coverage of this MB-SMF: a broadcast session requested without a service area is delivered here, and an MB-SMF
  # that has none rejects it (TS 29.518 table 6.5.6.2.2-1 NOTE 1). The demo's Ingest Sessions carry no area.
  mbsServiceArea:
    taiList:
      - plmn_id:
          mcc: $PLMN_MCC
          mnc: $PLMN_MNC
        tac: $TAC
EOF

cat > "$GEN_CONF_DIR/upf.yaml" <<EOF
logger:
  level: info
global:
upf:
  pfcp:
    server:
      - address: $UPF_ADDR
  gtpu:
    server:
      - address: $VETH_ROOT_ADDR
  session:
    - subnet: 10.45.0.0/16
      gateway: 10.45.0.1
  mbs:
    udptunnel:
      address: $VETH_ROOT_ADDR
      port: 0
    multicast_router:
      activate: true
      input_interface: lo
      output_interface: ogstun
EOF

log "starting NRF"
run_bg "NRF" nrf "$OPEN5GS_BUILD/src/nrf/open5gs-nrfd" -c "$GEN_CONF_DIR/nrf.yaml"
cd "$OPEN5GS_BUILD"
wait_for_tcp "$NRF_ADDR" "$SBI_PORT" 15 || die "NRF did not come up"

for nf in ausf udm udr pcf nssf bsf; do
    run_bg "${nf^^}" "$nf" "$OPEN5GS_BUILD/src/$nf/open5gs-${nf}d" -c "$GEN_CONF_DIR/${nf}.yaml"
done
sleep 2

log "starting UPF (needs root for its TUN device)"
sudo -n true || die "passwordless sudo (or a cached sudo timestamp) is required"
sudo -n bash -c "cd '$OPEN5GS_BUILD' && nohup ./src/upf/open5gs-upfd -c '$GEN_CONF_DIR/upf.yaml' >'$LOG_DIR/upf.log' 2>&1 & echo \$! > '$PID_DIR/upf.pid'; disown"
sleep 1

run_bg "SMF" smf "$OPEN5GS_BUILD/src/smf/open5gs-smfd" -c "$GEN_CONF_DIR/smf.yaml"
sleep 1
run_bg "AMF" amf "$OPEN5GS_BUILD/src/amf/open5gs-amfd" -c "$GEN_CONF_DIR/amf.yaml"
# AMF2_START=late leaves it to the test to start the second AMF once the sessions exist in the first
if [[ "${AMF2:-0}" == 1 && "${AMF2_START:-}" != late ]]; then
    run_bg "AMF2" amf2 "$OPEN5GS_BUILD/src/amf/open5gs-amfd" -c "$GEN_CONF_DIR/amf2.yaml"
    wait_for_tcp "$AMF2_ADDR" "$SBI_PORT" 15 || die "AMF2 did not come up"
fi

wait_for_tcp "$SMF_ADDR" "$SBI_PORT" 15 || die "SMF did not come up"
wait_for_tcp "$AMF_ADDR" "$SBI_PORT" 15 || die "AMF did not come up"

log "core NFs up: NRF/AUSF/UDM/UDR/PCF/NSSF/BSF/SMF/AMF/UPF"
