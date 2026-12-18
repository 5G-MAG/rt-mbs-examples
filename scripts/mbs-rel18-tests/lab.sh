#!/usr/bin/env bash
# The lab of the tests: 5G core, gNB and UE in one machine, without root.
#
#   ./lab.sh up [gnb-overlay.yaml ...]   start MongoDB, the core and the gNB
#   ./lab.sh ue [UE options]             start the UE
#   ./lab.sh ns [gnb|ue] command ...     run a command in the namespace of the core, the gNB or the UE
#   ./lab.sh status                      what is running
#   ./lab.sh down                        stop everything
#
# Everything runs in its own user namespace:
#   core (AMF 10.91.0.1, UPF 10.91.0.3) <- 10.91.0.0/24 -> gNB 10.91.0.2 / 10.90.0.1 <- 10.90.0.0/24, ZMQ -> UE 10.90.0.3
# The gNB has its own network namespace because its CU-UP and the UPF both use UDP port 2152, and the UE because the IP
# address of its TUN must not be local to the core.
#
# RADIO=usrp uses two USRPs instead of ZMQ (see README.md). RUN=<dir> names the directory of this run.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$HERE/local.env" ] && . "$HERE/local.env"
RUN_ROOT="${RUN_ROOT:-/tmp/mbs-rel18-tests}"
CURRENT="$RUN_ROOT/current"
RADIO="${RADIO:-zmq}"
IMSI=999700000000001; KEY=00000000000000000000000000000000; OPC=$KEY
DB=mongodb://127.0.0.1/open5gs

die() { echo "lab: $*" >&2; exit 1; }
alive() { [ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null; }
holder() { cat "$CURRENT/pid/holder" 2>/dev/null; }

up() {
  alive "$(holder)" && die "a lab is already up; stop it with: $0 down"
  check_tools
  RUN="${RUN:-$RUN_ROOT/$(date +%Y%m%d-%H%M%S)}"
  mkdir -p "$RUN"/{conf,log,pcap,pid} "$RUN_ROOT/mongo"; RUN="$(cd "$RUN" && pwd)"
  ln -sfn "$RUN" "$CURRENT"
  write_conf "$@"
  make_network || { down; die "cannot build the network"; }
  [ "$RADIO" = usrp ] && [ -n "${GNB_USRP_IF:-}" ] && move_usrp_interface
  start_core
  start_gnb
  echo "Lab up: $RUN"
}

check_tools() {
  [ -n "${OPEN5GS_DIR:-}" ] && [ -n "${OPEN5GS_BUILD:-}" ] && [ -n "${GNB_BIN:-}" ] && [ -n "${UE_BIN:-}" ] \
    || die "copy local.env.example to local.env and set the paths"
  local b
  for b in "$GNB_BIN" "$UE_BIN" "$OPEN5GS_BUILD/src/amf/open5gs-amfd" "$OPEN5GS_DIR/misc/db/open5gs-dbctl"; do
    [ -x "$b" ] || die "not found: $b"
  done
  for b in unshare nsenter ip mongod mongosh curl python3 ping; do command -v "$b" > /dev/null || die "install $b"; done
  case "$RADIO" in zmq) ;; usrp) [ -n "${GNB_USRP_ARGS:-}" ] || die "set GNB_USRP_ARGS in local.env" ;; *) die "RADIO is zmq or usrp" ;; esac
}

write_conf() {  # [overlay ...]: the gNB keeps the last value of each option, so the overlays go after gnb.yaml
  local f
  for f in "$HERE"/conf/*; do
    sed -e "s#@RUN@#$RUN#g" -e "s#@HNET@#$OPEN5GS_DIR/configs/open5gs/hnet#g" \
        -e "s#@GNB_USRP_ARGS@#${GNB_USRP_ARGS:-}#g" "$f" > "$RUN/conf/$(basename "$f")"
  done
  local args=(-c "$RUN/conf/gnb.yaml")
  [ "$RADIO" = usrp ] && args+=(-c "$RUN/conf/gnb-usrp.yaml")
  for f in "$@"; do
    [ -f "$f" ] && cp "$f" "$RUN/conf/" || [ -f "$RUN/conf/$f" ] || die "no such overlay: $f"
    args+=(-c "$RUN/conf/$(basename "$f")")
  done
  printf '%s\0' "${args[@]}" > "$RUN/conf/gnb.args"
}

make_network() {
  setsid unshare -rnm --propagation private -- sleep infinity < /dev/null > /dev/null 2>&1 &
  echo $! > "$RUN/pid/holder"; sleep 0.3
  in_ns core sh -e -c '
    mount -t tmpfs tmpfs /run; mkdir -p /run/netns
    ip link set lo up
    for a in 4 5 7 10 11 12 13 14 15 20 200; do ip addr add 127.0.0.$a/32 dev lo; done
    ip tuntap add name ogstun mode tun; ip addr add 10.45.0.1/16 dev ogstun; ip link set ogstun up
    sysctl -qw net.ipv4.ip_forward=1
    ip netns add gnb; ip netns add ue
    ip link add veth-core type veth peer name veth-n2 netns gnb
    ip addr add 10.91.0.1/24 dev veth-core; ip addr add 10.91.0.3/24 dev veth-core; ip link set veth-core up
    ip netns exec gnb sh -e -c "ip link set lo up; ip addr add 10.91.0.2/24 dev veth-n2; ip link set veth-n2 up"
    ip netns exec gnb ip link add veth-rf type veth peer name veth-rf netns ue
    ip netns exec gnb sh -e -c "ip addr add 10.90.0.1/24 dev veth-rf; ip link set veth-rf up"
    ip netns exec ue sh -e -c "ip link set lo up; ip addr add 10.90.0.3/24 dev veth-rf; ip link set veth-rf up"
  '
}

move_usrp_interface() {  # needs root: the interface comes back by itself when the lab goes down
  spawn anchor gnb sleep infinity; sleep 0.5
  local t=0
  echo "Run this in another terminal, to give the USRP to the gNB:"
  echo "  sudo ip link set $GNB_USRP_IF netns $(cat "$RUN/pid/anchor")"
  until in_ns gnb ip link show "$GNB_USRP_IF" > /dev/null 2>&1; do
    t=$((t + 1)); [ $t -gt 600 ] && { down; die "$GNB_USRP_IF did not arrive"; }; sleep 0.5
  done
  in_ns gnb sh -e -c "ip addr add $GNB_USRP_IF_ADDR dev $GNB_USRP_IF; ip link set $GNB_USRP_IF up"
  sleep 3
}

start_core() {
  spawn mongod core mongod --dbpath "$RUN_ROOT/mongo" --bind_ip 127.0.0.1 --port 27017 --nounixsocket \
    --logpath "$RUN/log/mongod.log"
  local t=0 nf
  until in_ns core mongosh --quiet $DB --eval 1 > /dev/null 2>&1; do
    t=$((t + 1)); [ $t -gt 60 ] && { down; die "MongoDB does not start, see $RUN/log/mongod.log"; }; sleep 0.5
  done
  if [ "$(in_ns core mongosh --quiet $DB --eval "db.subscribers.countDocuments({imsi:'$IMSI'})")" = 0 ]; then
    in_ns core "$OPEN5GS_DIR/misc/db/open5gs-dbctl" --db_uri=$DB add $IMSI $KEY $OPC > "$RUN/log/dbctl.log" 2>&1
  fi
  for nf in nrf scp ausf udm udr pcf nssf bsf upf smf amf; do
    spawn $nf core "$OPEN5GS_BUILD/src/$nf/open5gs-${nf}d" -c "$RUN/conf/$nf.yaml"; sleep 0.7
  done
  wait_log amf.log 'ngap_server() \[10.91.0.1\]' 15 || { down; die "the AMF does not start, see $RUN/log"; }
  sleep 2
}

start_gnb() {
  local args=(); mapfile -d '' args < "$RUN/conf/gnb.args"
  spawn gnb gnb "$GNB_BIN" "${args[@]}"
  wait_log amf.log 'gNB-N2 accepted' 40 || { tail -5 "$RUN/log/gnb.stdout"; down; die "no NG Setup, see $RUN/log/gnb.stdout"; }
  sleep 2
}

start_ue() {
  alive "$(holder)" || die "the lab is not up"
  RUN="$(readlink -f "$CURRENT")"
  alive "$(cat "$RUN/pid/ue" 2>/dev/null)" && die "the UE is already running"
  local rf=()
  [ "$RADIO" = usrp ] && rf=(--rf.device_name=uhd --rf.srate=11.52e6 --rat.nr.nof_prb=52 --rat.nr.max_nof_prb=52
    --rf.device_args="${UE_USRP_ARGS:-type=b200,clock=internal,num_recv_frames=512}"
    --rf.tx_gain="${UE_USRP_TX_GAIN:-70}" --phy.nof_phy_threads=1)
  spawn ue ue "$UE_BIN" "$RUN/conf/ue.conf" "${rf[@]}" "$@"
}

status() {
  alive "$(holder)" || { echo "The lab is down."; return 1; }
  echo "Run: $(readlink -f "$CURRENT")"
  local f
  for f in "$CURRENT"/pid/*; do
    printf '  %-8s %s\n' "$(basename "$f")" "$(alive "$(cat "$f")" && echo running || echo DEAD)"
  done
}

down() {
  local f p h; h=$(holder)
  stop ue 20; stop gnb 20   # with time to close their logs and captures
  for f in "$CURRENT"/pid/*; do
    [ -f "$f" ] && [ "$(basename "$f")" != holder ] && p=$(cat "$f") && alive "$p" && kill "$p" 2>/dev/null
  done
  sleep 2
  for f in "$CURRENT"/pid/*; do [ -f "$f" ] && p=$(cat "$f") && alive "$p" && kill -9 "$p" 2>/dev/null; done
  rm -f "$CURRENT"/pid/*
  echo "Lab down."
}

stop() {  # name timeout_s
  local p t=0; p=$(cat "$CURRENT/pid/$1" 2>/dev/null); alive "$p" || return 0
  kill "$p" 2>/dev/null
  while alive "$p" && [ $t -lt $(($2 * 10)) ]; do sleep 0.1; t=$((t + 1)); done
}

# === Shared ==========================================================

in_ns() {  # core|gnb|ue command ...
  local h ns=$1 x=""; shift; h=$(holder); alive "$h" || die "the lab is not up"
  [ "${IN_NS_EXEC:-0}" = 1 ] && x=exec   # the PID that spawn keeps is then the one of the program
  if [ "$ns" = core ]; then $x nsenter -t "$h" -U -n -m --preserve-credentials -- "$@"
  else $x nsenter -t "$h" -U -n -m --preserve-credentials -- ip netns exec "$ns" "$@"; fi
}

spawn() {  # name namespace command ...: in the background, output in log/<name>.stdout
  local name=$1; shift
  setsid "$HERE/lab.sh" ns "$@" < /dev/null > "$RUN/log/$name.stdout" 2>&1 &
  echo $! > "$RUN/pid/$name"
}

wait_log() {  # file pattern timeout_s
  local t=0
  while [ $t -lt $(($3 * 10)) ]; do grep -q -- "$2" "$RUN/log/$1" 2>/dev/null && return 0; sleep 0.1; t=$((t + 1)); done
  return 1
}

case "${1:-}" in
  up) shift; up "$@" ;;
  ue) shift; start_ue "$@" ;;
  ns) shift; case "${1:-}" in core|gnb|ue) n=$1; shift ;; *) n=core ;; esac; IN_NS_EXEC=1 in_ns "$n" "$@" ;;
  status) status ;;
  down) down ;;
  *) sed -n '2,10p' "$0"; exit 2 ;;
esac
