#!/bin/bash
# Starts the gNB (srsRAN_Project_mbs) and UE (srsRAN_4G_mbs) inside $NETNS, connected over
# a ZMQ RF loopback (no SDR hardware needed), or over USRPs with RAN_RADIO=uhd. Both must run inside $NETNS so the gNB's NGU
# socket and the UE's PDU-session TUN device (tun_bcastue) share that namespace's routing
# table, isolated from the host's.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source env.sh
source lib.sh

# RAN parameters written by rt-mbs-application-provider's RAN tab, if it has been used. Sourced
# before the defaults below so anything it sets wins over them, and anything already exported in the
# environment still wins over both: an operator running this script by hand with an explicit value
# should not have it silently overridden by a file the portal wrote earlier. Absent, everything falls
# back to the defaults here exactly as before.
RAN_PARAMS_FILE="${RAN_PARAMS_FILE:-$DEMO_ROOT/../../../rt-mbs-application-provider/ran-params.env}"
if [[ -f "$RAN_PARAMS_FILE" ]]; then
    log "applying RAN parameters from $RAN_PARAMS_FILE"
    while IFS='=' read -r k v; do
        [[ "$k" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
        # Only set what the environment does not already carry, so an explicit value on the command
        # line still governs.
        [[ -n "${!k:-}" ]] || export "$k=$v"
    done < "$RAN_PARAMS_FILE"
fi

# Cell bandwidth, and the sample rate and PRB count that must agree with it. These are one set:
# changing the bandwidth without the other two produces a gNB that will not start.
#
# The ZMQ RF driver carries every I/Q sample over TCP, so the sample rate decides whether this rig
# can run the radio in real time at all. At 23.04 Msps (20 MHz) it does not: measured on the UE's
# own subframe counter, the pair advanced 128 subframes per second against 1000, about 13% of real
# time, and freeing three cores of CPU changed nothing. Everything the radio carries is scaled down
# by that factor, which is why a 464 kbps source could not get through a 20 MHz cell.
#
# 10 MHz halves the sample stream. Fewer PRBs is a smaller cell, but a cell that runs closer to
# real time delivers more than a wider one running at a fraction of it.
CELL_BW_MHZ="${CELL_BW_MHZ:-10}"
CELL_SRATE_MHZ="${CELL_SRATE_MHZ:-11.52}"

# Periodic CSI reporting on the unicast link, off by default: see the csi: block below for why it
# destroys broadcast reception on this UE. true restores the gNB's stock behaviour.
CELL_CSI_ENABLED="${CELL_CSI_ENABLED:-false}"
if [ "$CELL_CSI_ENABLED" = "true" ]; then CELL_CSI_RESOURCES=1; else CELL_CSI_RESOURCES=0; fi

# MCS index for MBS broadcast PDSCH: see the mbs: fixed_mcs_index entry below for what governs it.
CELL_MBS_MCS_INDEX="${CELL_MBS_MCS_INDEX:-20}"
CELL_NOF_PRB="${CELL_NOF_PRB:-52}"
# CORESET#0 belongs to the same set: its index selects a CORESET#0 width from TS 38.213's own
# tables, and that width has to fit inside the carrier. Index 12 gives 96 PRBs, which fits a
# 106-PRB (20 MHz) carrier but not a 52-PRB (10 MHz) one, where the gNB refuses to start with
# "Unable to derive a valid SSB pointA and k_SSB". Index 6 gives 48 PRBs, which fits.
CELL_CORESET0_IDX="${CELL_CORESET0_IDX:-6}"

# Radio: zmq (default), the loopback above; or uhd, the gNB on a USRP N310 and the UE on a USRP B210, cabled to each
# other through attenuators. The N310 master clock (122.88, 125 or 153.6 MHz) does not divide down to 11.52 Msps, so the
# gNB samples at 15.36 Msps; the UE stays at 11.52 Msps, the rate its FFT size for 52 PRBs implies. The gNB reaches the
# N310 over the network interface RAN_N310_IF, which this script moves into $NETNS.
RAN_RADIO="${RAN_RADIO:-zmq}"
case "$RAN_RADIO" in
    zmq)
        GNB_RF_DRIVER=zmq
        GNB_RF_ARGS="tx_port=tcp://127.0.0.1:2100,rx_port=tcp://127.0.0.1:2101,base_srate=${CELL_SRATE_MHZ}e6"
        GNB_RF_SRATE_MHZ="$CELL_SRATE_MHZ"
        GNB_RF_TX_GAIN=0; GNB_RF_RX_GAIN=0
        UE_RF_DEVICE=zmq
        UE_RF_ARGS="tx_port=tcp://127.0.0.1:2101,rx_port=tcp://127.0.0.1:2100,base_srate=${CELL_SRATE_MHZ}e6"
        UE_RF_SRATE_MHZ="$CELL_SRATE_MHZ"
        UE_RF_TX_GAIN=50; UE_RF_RX_GAIN=40 ;;
    uhd)
        RAN_N310_IF="${RAN_N310_IF:-eth0}"
        RAN_N310_ADDR="${RAN_N310_ADDR:-192.168.10.2}"
        RAN_N310_LOCAL="${RAN_N310_LOCAL:-192.168.10.1/24}"
        GNB_RF_DRIVER=uhd
        GNB_RF_ARGS="${GNB_RF_ARGS:-type=n3xx,addr=$RAN_N310_ADDR,mgmt_addr=$RAN_N310_ADDR,master_clock_rate=122.88e6}"
        GNB_RF_SRATE_MHZ="${GNB_RF_SRATE_MHZ:-15.36}"
        GNB_RF_TX_GAIN="${GNB_RF_TX_GAIN:-30}"; GNB_RF_RX_GAIN="${GNB_RF_RX_GAIN:-50}"
        UE_RF_DEVICE=uhd
        UE_RF_ARGS="${UE_RF_ARGS:-type=b200,clock=internal}"
        UE_RF_SRATE_MHZ="${UE_RF_SRATE_MHZ:-11.52}"
        UE_RF_TX_GAIN="${UE_RF_TX_GAIN:-70}"; UE_RF_RX_GAIN="${UE_RF_RX_GAIN:-40}" ;;
    *) die "RAN_RADIO must be zmq or uhd, not '$RAN_RADIO'" ;;
esac
ensure_dirs

require_file "$GNB_BIN"
require_file "$UE_BIN"
netns_exists || die "run 00-setup-netns.sh first"
wait_for_tcp "$AMF_ADDR" "$SBI_PORT" 5 || die "AMF is not up yet -- run 01-start-core-nfs.sh first"
ensure_sudo

if [ "$RAN_RADIO" = uhd ]; then
    if ! sudo -n ip netns exec "$NETNS" ip link show "$RAN_N310_IF" >/dev/null 2>&1; then
        log "moving $RAN_N310_IF (the N310) into $NETNS"
        sudo -n ip link set "$RAN_N310_IF" netns "$NETNS" || die "cannot move $RAN_N310_IF into $NETNS"
    fi
    sudo -n ip netns exec "$NETNS" ip addr replace "$RAN_N310_LOCAL" dev "$RAN_N310_IF"
    sudo -n ip netns exec "$NETNS" ip link set "$RAN_N310_IF" up
    for _ in $(seq 1 20); do
        sudo -n ip netns exec "$NETNS" ping -c1 -W1 "$RAN_N310_ADDR" >/dev/null 2>&1 && break
    done
    sudo -n ip netns exec "$NETNS" ping -c1 -W1 "$RAN_N310_ADDR" >/dev/null 2>&1 \
        || die "the N310 does not answer at $RAN_N310_ADDR from $NETNS"
fi

# Optional mbs: parameters. Each is emitted only when it actually has a value: the gNB treats an
# absent key as "use my own default", but an empty one is a parse error, so writing the key
# unconditionally would turn "unset" into a failure to start.
MBS_OPTIONAL_LINES=""
mbs_opt() {  # mbs_opt <yaml key> <value>
    [[ -n "${2:-}" ]] && MBS_OPTIONAL_LINES+="  $1: $2"$'\n'
    return 0
}
mbs_opt window_duration "${MCCH_WINDOW_DURATION:-}"
mbs_opt bcast_session_mrb_lcid "${BCAST_SESSION_MRB_LCID:-}"
mbs_opt intra_fsai "${MBS_INTRA_FSAI:-}"
mbs_opt max_pdcch_alloc_attempts_per_slot "${MBS_MAX_PDCCH_ATTEMPTS_PER_SLOT:-}"
mbs_opt max_crbs_reserved_for_mcch_per_slot "${MBS_MAX_CRBS_RESERVED_FOR_MCCH:-}"

# GNB_PCAP=1 also captures F1AP, E1AP and MAC (with the RRC messages of the broadcast, SIB20 and the MCCH); the files are
# written when the gNB stops, and TShark decodes them (they use the Exported PDU format)
gnb_pcap=false
[[ "${GNB_PCAP:-0}" == 1 ]] && gnb_pcap=true

# AMF2=1: the gNB connects to the second AMF of the AMF set as well, for MBS signalling only (see 01-start-core-nfs.sh)
gnb_extra_amfs=""
if [[ "${AMF2:-0}" == 1 ]]; then
    gnb_extra_amfs="  extra_amfs:
    - addr: $AMF2_NGAP_ADDR
      port: 38412
      bind_addr: $AMF2_NGAP_NS_ADDR
      mbs_only: true
      supported_tracking_areas:
        - tac: $TAC
          plmn_list:
            - plmn: \"${PLMN_MCC}${PLMN_MNC}\"
              tai_slice_support_list:
                - sst: 1
                  sd: 1"
fi

# conf/gnb-pre-rel19.yaml.in, expanded with the variables above.
eval "cat <<__GNB_PRE_REL19_EOF__
$(cat "$(dirname "${BASH_SOURCE[0]}")/conf/gnb-pre-rel19.yaml.in")
__GNB_PRE_REL19_EOF__" > "$GEN_CONF_DIR/gnb_bcast.yaml" || { echo "cannot write the gNB configuration" >&2; exit 1; }

cat > "$GEN_CONF_DIR/ue_bcast.conf" <<EOF
[rf]
freq_offset = 0
tx_gain = ${UE_RF_TX_GAIN}
rx_gain = ${UE_RF_RX_GAIN}
srate = ${UE_RF_SRATE_MHZ}e6
nof_antennas = 1

device_name = ${UE_RF_DEVICE}
device_args = ${UE_RF_ARGS}

[rat.eutra]
dl_earfcn = 2850
nof_carriers = 0

[rat.nr]
bands = 3
nof_carriers = 1
max_nof_prb = ${CELL_NOF_PRB}
nof_prb = ${CELL_NOF_PRB}

[pcap]
enable = none

[log]
all_level = ${UE_LOG_LEVEL:-info}
phy_lib_level = none
all_hex_limit = 32
filename = $LOG_DIR/ue_bcast.log
file_max_size = -1

[usim]
mode = soft
algo = milenage
opc  = ${UE_OPC}
k    = ${UE_KEY}
imsi = ${UE_IMSI}
imei = 353490069873319

[rrc]
release = 15
ue_category = 4

[slicing]
enable = false
nssai-sst = 1
nssai-sd = 1

[nas]
apn = internet
apn_protocol = ipv4

[gw]
ip_devname = tun_bcastue
ip_netmask = 255.255.255.0

[gui]
enable = false

[general]
radio_api_enable = true
radio_api_port = $RADIO_API_PORT
EOF


log "starting gNB in $NETNS"
# The UE must not start before the gNB's DU is up: with the ZeroMQ radio, a UE started early waits
# for samples that never come and never attaches. How long the DU takes depends on the host's load,
# so this waits for the gNB to say so rather than for a fixed time.
log "waiting for the gNB's DU to start (up to ${GNB_READY_WAIT_SECS}s)"
start_gnb "$GNB_BIN" -c "$GEN_CONF_DIR/gnb_bcast.yaml" $GNB_EXTRA_ARGS \
    || die "the gNB's DU did not start within ${GNB_READY_WAIT_SECS}s; see $LOG_DIR/gnb.log"

# The gNB's remote-control socket binds loopback inside $NETNS, so nothing outside the namespace
# can reach it. This relay publishes it on the veth address, the same way the dashboard's own port
# is relayed in 05-start-client-and-app.sh, so the provider (which runs in the root namespace) can
# change MBS scheduler parameters on a running cell. The gNB itself stays bound to loopback.
if [ "${GNB_REMOTE_CONTROL_ENABLED:-true}" = "true" ]; then
    RC_PORT="${GNB_REMOTE_CONTROL_PORT:-8001}"
    log "starting socat relay: $VETH_NS_ADDR:$RC_PORT (in $NETNS) -> loopback:$RC_PORT (in $NETNS)"
    if ! pgrep -f "socat.*TCP-LISTEN:$RC_PORT,bind=$VETH_NS_ADDR" >/dev/null 2>&1; then
        sudo -n ip netns exec "$NETNS" bash -c \
            "nohup socat TCP-LISTEN:$RC_PORT,bind=$VETH_NS_ADDR,fork,reuseaddr TCP:127.0.0.1:$RC_PORT >'$LOG_DIR/socat-rc.log' 2>&1 & echo \$! > '$PID_DIR/socat-rc.pid'; disown"
    fi
fi

log "starting UE in $NETNS"
run_bg_netns_root "UE" ue "$UE_BIN" "$GEN_CONF_DIR/ue_bcast.conf"

log "gNB/UE started -- check $LOG_DIR/gnb.log and $LOG_DIR/ue_bcast.log for RRC_CONNECTED / PDU session establishment"
log "(the UE typically needs 10-30s to attach; 05-start-client-and-app.sh waits for its TUN interface)"
