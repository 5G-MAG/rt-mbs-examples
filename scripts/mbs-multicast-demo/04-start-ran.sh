#!/bin/bash
# Starts the gNB (ocudu) and UE (srsRAN_4G_mbs) inside $NETNS, connected over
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

# SIB21 (TS 38.331 SIB21: the Frequency Selection Areas the cell broadcasts) is scheduled only when MBS_INTRA_FSAI names
# some: the cell then reports them to the CU-CP (F1 setup), and a Broadcast MBS session that carries an MBS FSA ID is set
# up in the cells that broadcast one of them. Without one a session with an MBS FSA ID is refused ("no cell of the DU in
# the MBS service area broadcasts a FSA of the session"). It goes after SIB20, whose window it follows.
# Three SI windows of 160 slots do not fit the 32 frames the two SI messages use, so every period becomes 64 frames.
SI_PERIOD=32
SIB21_SCHED=""
if [ -n "${MBS_INTRA_FSAI:-}" ]; then
    SI_PERIOD=64
    SIB21_SCHED="      - si_period: ${SI_PERIOD}
        sib_mapping: 21
        si_window_position: 3"
fi

cat > "$GEN_CONF_DIR/gnb_bcast.yaml" <<EOF
gnb_id: 1

cu_cp:
  amf:
    addr: $VETH_ROOT_ADDR
    port: 38412
    bind_addr: $VETH_NS_ADDR
    supported_tracking_areas:
      - tac: $TAC
        plmn_list:
          - plmn: "${PLMN_MCC}${PLMN_MNC}"
            tai_slice_support_list:
              - sst: 1
                sd: 1
  inactivity_timer: 7200
${gnb_extra_amfs}
  # TEST-ONLY, NON-STANDARD BRIDGE, and the whole of the Multicast-specific gNB configuration this
  # demo needs. TS 38.401/38.473 define no F1AP field carrying the DU's allocated G-RNTI to the CU-CP,
  # so the value cannot be signalled and is instead mirrored by hand into both halves: here for
  # the CU-CP's RRC Reconfiguration content, and under `mbs:` below for the DU's own allocation.
  # The two MUST hold the same value. See test_only_multicast_g_rnti_bridge.h in the
  # gNB checkout (lib/cu_cp/routines) for the full contract.
  #
  # 45056 is 0xB000, the value the one recorded live run of this chain used. Written in decimal
  # rather than hex so it does not depend on the gNB's YAML reader accepting a 0x prefix.
  #
  # Unset in the Broadcast demo and default-off in the gNB, so nothing changes for Broadcast.
  test_only_mbs:
    test_only_multicast_g_rnti: ${MCAST_G_RNTI:-45056}
    # The Multicast MRB half of the same bridge. Without it the RRC Reconfiguration carries the
    # G-RNTI but no bearer, so the UE monitors the right RNTI and has nothing to receive on. It is
    # a hand-mirrored copy of the LCID the gNB-DU will actually allocate for this session's MRB
    # (du_bearer_resource_manager::find_empty_mrb_lcid(), range 21..32); 21 goes to the broadcast
    # session that carries the Service Announcement, which is created first, so 22 is the one the
    # DU hands out to a single multicast session on a freshly started gNB, and it is wrong if
    # anything else took an MRB LCID first. The "DL LCID=" lines of ue_bcast.log show the one in use.
    test_only_multicast_mrb_lcid: ${MCAST_MRB_LCID:-22}
    # t-Reassembly for that MRB's UM RLC entity (TS 38.331 clause 6.3.2). No clause states a
    # default for a multicast MRB and this fork has no fork-wide one, so it is an operator choice,
    # set here rather than assumed: it must be one of RLC-Config's own t-Reassembly enumeration
    # values. The gNB's own validator requires this and the LCID above together, or neither.
    test_only_multicast_mrb_rlc_t_reassembly_ms: ${MCAST_MRB_T_REASSEMBLY_MS:-50}

cu_up:
  ngu:
    socket:
      - bind_addr: $VETH_NS_ADDR
        multicast_rx: true

cell_cfg:
  sib:
    # SIB20 is a Release 17 SIB, scheduled through schedulingInfoList2 (TS 38.331 SchedulingInfo2-r17): it needs a
    # si-WindowPosition after the SI messages of schedulingInfoList, so SIB2 goes first.
    sib2:
      q_rx_lev_min: -70
    si_sched_info:
      - si_period: ${SI_PERIOD}
        sib_mapping: 2
      - si_period: ${SI_PERIOD}
        sib_mapping: 20
        si_window_position: 2
${SIB21_SCHED}
  dl_arfcn: ${NR_DL_ARFCN}
  band: ${NR_BAND}
  channel_bandwidth_MHz: ${CELL_BW_MHZ}
  common_scs: 15
  plmn: "${PLMN_MCC}${PLMN_MNC}"
  tac: $TAC
  pci: 1
  slicing:
    - sst: 1
      sd: 1
  pdcch:
    common:
      ss0_index: 0
      coreset0_index: ${CELL_CORESET0_IDX}
    dedicated:
      ss2_type: common
      dci_format_0_1_and_1_1: false
  prach:
    prach_config_index: 1
  pdsch:
    mcs_table: qam64
  pusch:
    mcs_table: qam64
  # Periodic CSI reporting makes the UE transmit PUCCH format 2 on a fixed cadence. This UE loses its
  # own MBS PDSCH reception in any slot it transmits in: measured over one run, broadcast blocks in a
  # slot carrying a periodic PUCCH failed 6795 times out of 6795, against 1 failure in 127513 blocks
  # in every other slot. Broadcast has no HARQ retransmission (TS 38.212 clause 7.3.1.5.1 gives DCI
  # format 4_0 no HARQ process number and no new data indicator), so each of those blocks is lost
  # outright and any object spanning one is unrecoverable.
  #
  # A receiver of a broadcast service reports no channel state: there is no link being adapted to it.
  # Disabling it here removes the transmissions rather than working around their effect. Set
  # CELL_CSI_ENABLED=true to restore the stock behaviour; nof_cell_csi_resources must be 0 whenever it
  # is false, which the gNB's own config validator enforces.
  csi:
    csi_rs_enabled: ${CELL_CSI_ENABLED}
  pucch:
    # The gNB's own config validator requires this to be 0 when csi_rs_enabled is false and non-zero
    # when it is true, so it is derived from the same setting rather than set independently.
    nof_cell_csi_res: ${CELL_CSI_RESOURCES}

ru_sdr:
  device_driver: ${GNB_RF_DRIVER}
  device_args: ${GNB_RF_ARGS}
  srate: ${GNB_RF_SRATE_MHZ}
  tx_gain: ${GNB_RF_TX_GAIN}
  rx_gain: ${GNB_RF_RX_GAIN}

# The gNB's own remote control server. Off in the stock configuration; needed for the provider's RAN
# tab to change anything while the gNB is running, rather than only writing what it will read next
# time it starts. Bound to loopback inside the namespace, so nothing outside it can reach the control
# surface.
remote_control:
  enabled: ${GNB_REMOTE_CONTROL_ENABLED:-true}
  bind_addr: 127.0.0.1
  port: ${GNB_REMOTE_CONTROL_PORT:-8001}

expert_execution:
  threads:
    main_pool:
      nof_threads: 2

mbs:
  # The MCCH content is left entirely to the sessions live NGAP/F1AP Broadcast Session Setup
  # establishes, which is what this demo actually provisions: one Distribution Session for the
  # User Service Announcement Channel and one for the media.
  #
  # 0 disables the config-provisioned MCCH entry (the CLI's own documented meaning of 0). It is
  # off because a static entry and a dynamic session collide: both take a G-RNTI from the same
  # space, so MCCH ends up advertising two MBS-SessionInfo-r17 entries carrying the SAME g-RNTI,
  # which the UE cannot disambiguate. Observed with the static entry enabled: MCCH advertised
  # three sessions, two of them on 0xCACA, and the gNB then scheduled only one of the two real
  # sessions -- 4580 transmissions on one G-RNTI against 5 on the other, all of those from setup.
  # The announcement channel was the starved one, so the client never discovered the service.
  #
  # Keeping it off also removes a maintenance trap: bcast_session_tmgi_service_id below had to be
  # edited to match whatever TMGI the MB-SMF happened to allocate on the last provisioning run,
  # and the gNB restarted, or MCCH advertised a session with the wrong TMGI. Nothing needs to
  # track a live-allocated TMGI when every session comes from live signalling.
  #
  # Set BCAST_SESSION_G_RNTI to a non-zero value to re-enable the static entry, and then keep
  # BCAST_TMGI_SERVICE_ID in step with the TMGI actually allocated that run.
  bcast_session_tmgi_service_id: ${BCAST_TMGI_SERVICE_ID:-7972906}
  bcast_session_g_rnti: ${BCAST_SESSION_G_RNTI:-0}

  # MCCH scheduling (MCCH-Config-r17). Defaults match the gNB's own, so an untouched config behaves
  # exactly as before; they are named here so the provider's RAN tab has somewhere to write them.
  repetition_period: ${MCCH_REPETITION_PERIOD:-1}
  repetition_offset: ${MCCH_REPETITION_OFFSET:-0}
  window_start_slot: ${MCCH_WINDOW_START_SLOT:-0}
  mcch_modification_period: ${MCCH_MODIFICATION_PERIOD:-2}

  # The DU half of the test-only G-RNTI bridge above: overrides the DU's own free G-RNTI
  # allocation for every multicast session on this cell with this fixed value, so the CU-CP's
  # mirrored copy is correct. Must equal cu_cp.test_only_mbs.test_only_multicast_g_rnti, and the
  # UE's own g-multicast-rnti below.
  test_only_multicast_g_rnti: ${MCAST_G_RNTI:-45056}
${MBS_OPTIONAL_LINES}

  # Broadcast carries no channel-state feedback (DCI format 4_0 has no HARQ process number and no
  # PDSCH-to-HARQ_feedback timing indicator, TS 38.212 V17.13.0 clause 7.3.1.5.1), so the gNB has nothing
  # to adapt this to and it is an operator choice: a lower index reaches further and carries less. It is an
  # index into the table mcs-Table in pdsch-ConfigMTCH selects (TS 38.214 V17.5.0 clause 5.1.3.1); qam64 is
  # the default table, giving 0..28.
  #
  # This rig is a ZMQ loopback with no radio channel between the two ends, so nothing here is limited by
  # propagation and no coverage margin is being bought by a low index. The value is set high enough that the
  # transport block carries the demo's content rather than being the bottleneck; a deployment over real
  # radio must choose its own from its own coverage target, which is why this is a variable and not a
  # constant in the scheduler.
  fixed_mcs_index: ${CELL_MBS_MCS_INDEX}

log:
  filename: $LOG_DIR/gnb.log
  all_level: ${GNB_LOG_LEVEL:-info}
  # The MBS scheduler explains its per-session decisions at debug level (which session it skipped
  # and why), and those are the only record of a session being suppressed rather than starved. The
  # scheduler shares its logger level with the MAC ("MAC" and "SCHED" are registered together), so
  # this is the key that reaches it. Settable so it can be captured without editing this file.
  mac_level: ${GNB_SCHED_LOG_LEVEL:-info}
  rlc_level: ${GNB_RLC_LOG_LEVEL:-info}
  phy_level: warning
  gtpu_level: ${GNB_GTPU_LOG_LEVEL:-warning}
  pdcp_level: ${GNB_PDCP_LOG_LEVEL:-info}
  f1u_level: ${GNB_F1U_LOG_LEVEL:-warning}
  rrc_level: info
  cu_level: info
  hex_max_size: 0
  broadcast_enabled: ${GNB_BCAST_LOG:-false}

pcap:
  mac_enable: $gnb_pcap
  mac_filename: $LOG_DIR/gnb_mac.pcap
  f1ap_enable: $gnb_pcap
  f1ap_filename: $LOG_DIR/gnb_f1ap.pcap
  e1ap_enable: $gnb_pcap
  e1ap_filename: $LOG_DIR/gnb_e1ap.pcap
  ngap_enable: true
  ngap_filename: $LOG_DIR/gnb_ngap.pcap
EOF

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
# The gNB writes its own log to $LOG_DIR/gnb.log (the log: filename above). Its console output (start-up warnings, an
# assertion or sanitizer message) goes to its own file.
BG_CONSOLE_LOG="$LOG_DIR/gnb_console.log" start_gnb "$GNB_BIN" -c "$GEN_CONF_DIR/gnb_bcast.yaml" $GNB_EXTRA_ARGS \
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
