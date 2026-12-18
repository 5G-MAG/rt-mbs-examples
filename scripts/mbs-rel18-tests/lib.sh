# Helpers shared by the tests. Each test sources this file and calls begin, its steps, and finish.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$HERE/local.env" ] && . "$HERE/local.env"
RUN_ROOT="${RUN_ROOT:-/tmp/mbs-rel18-tests}"
LAB="$HERE/lab.sh"
SMF=http://127.0.0.4:7777 AMF=http://127.0.0.5:7777 INGRESS=127.0.0.7
IMSI=999700000000001 MCC=999 MNC=70
SNSSAI='{"sst":1,"sd":"000001"}'
N="${N:-500}"          # datagrams of each traffic step
tag=0

# === Test ============================================================

begin() {  # title [gnb-overlay.yaml ...]: core and gNB up, without the UE
  echo "== $1"; shift
  export RUN="$RUN_ROOT/$(basename "$0" .sh)-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$RUN"
  trap '"$LAB" down > /dev/null 2>&1' EXIT
  "$LAB" up "$@" > "$RUN/up.txt" 2>&1 || { cat "$RUN/up.txt"; exit 1; }
}

check() {  # description command ...: PASS when the command succeeds
  local what=$1 result=PASS; shift
  "$@" || result=FAIL
  echo "$result  $what" | tee -a "$RUN/results.txt"
  [ $result = PASS ]
}

finish() {  # [gNB checks]: the gNB writes its log in blocks, so a function given here reads it with the lab down
  check "every process is still running" all_running
  "$LAB" down > /dev/null 2>&1
  local f; for f in "$@"; do "$f"; done
  local failed; failed=$(grep -c '^FAIL' "$RUN/results.txt")
  echo "== $([ "$failed" = 0 ] && echo "all passed" || echo "$failed failed"); logs and captures in $RUN"
  exit $((failed > 0))
}

all_running() { ! "$LAB" status | grep -q DEAD; }
ue_log() { wait_log ue.log "$1" "${2:-30}"; }                       # pattern [timeout_s]
gnb_log() { grep -qE -- "$1" "$RUN/log/gnb.log"; }                  # pattern
wait_log() {  # file pattern timeout_s
  local t=0
  while [ $t -lt $(($3 * 10)) ]; do grep -qE -- "$2" "$RUN/log/$1" 2>/dev/null && return 0; sleep 0.1; t=$((t + 1)); done
  return 1
}

# === MBS sessions (Nmbsmf) ===========================================

sbi() {  # method url [json] [content type]: prints the body and, in the last line, the HTTP status
  "$LAB" ns curl -sS -m 15 --http2-prior-knowledge -w '\n%{http_code}' -X "$1" "$2" \
    -H "Content-Type: ${4:-application/json}" ${3:+-d "$3"}
}
status_is() { local want=$1; shift; [ "$(sbi "$@" | tail -1)" = "$want" ]; }
json() {  # expression on j, the JSON document in the first line of stdin
  python3 -I -c 'import json,sys
try: print(eval(sys.argv[1], {"j": json.loads(sys.stdin.readline())}))
except Exception: print("")' "$1"
}

create_broadcast() {  # sets bc_port and bc_ref
  local area='{"taiList":[{"plmnId":{"mcc":"999","mnc":"70"},"tac":"000001"}]}'
  create_session "{\"tmgiAllocReq\":true,\"serviceType\":\"BROADCAST\",\"ingressTunAddrReq\":true,\"snssai\":$SNSSAI,\"mbsServiceArea\":$area}"
  bc_port=$port bc_ref=$ref; [ -n "$bc_port" ]
}

create_multicast() {  # sets mc_port, mc_ref and service_id, and lets the subscriber join
  service_id=$(sbi POST $SMF/nmbsmf-tmgi/v1/tmgi '{"tmgiNumber":1}' | json 'j["tmgiList"][0]["mbsServiceId"]')
  local id="{\"tmgi\":{\"mbsServiceId\":\"$service_id\",\"plmnId\":{\"mcc\":\"$MCC\",\"mnc\":\"$MNC\"}}}"
  create_session "{\"mbsSessionId\":$id,\"serviceType\":\"MULTICAST\",\"activityStatus\":\"ACTIVE\",\"ingressTunAddrReq\":true,\"snssai\":$SNSSAI}"
  mc_port=$port mc_ref=$ref
  "$LAB" ns "$OPEN5GS_DIR/misc/db/open5gs-dbctl" --db_uri=mongodb://127.0.0.1/open5gs \
    mbs_subscription_data $IMSI 1 "$service_id/$MCC/$MNC" > "$RUN/log/dbctl-mbs.log" 2>&1
  [ -n "$mc_port" ]
}

create_session() {  # MbsSession: sets port (N6mb ingress tunnel) and ref
  local out
  out=$("$LAB" ns curl -sS -m 15 --http2-prior-knowledge -D "$RUN/headers.txt" -X POST \
    $SMF/nmbsmf-mbssession/v1/mbs-sessions -H 'Content-Type: application/json' -d "{\"mbsSession\":$1}")
  port=$(json 'j["mbsSession"]["ingressTunAddr"][0]["portNumber"]' <<< "$out")
  ref=$(tr -d '\r' < "$RUN/headers.txt" | sed -nE 's#^location:.*/##Ip')
}

set_activity() {  # ACTIVE|INACTIVE
  status_is 204 PATCH "$SMF/nmbsmf-mbssession/v1/mbs-sessions/$mc_ref" \
    "[{\"op\":\"replace\",\"path\":\"/activityStatus\",\"value\":\"$1\"}]" application/json-patch+json
}
delete_session() { status_is 204 DELETE "$SMF/nmbsmf-mbssession/v1/mbs-sessions/$1"; }

# === UE ==============================================================

start_ue() {  # [UE options]
  "$LAB" ue "$@"
  check "the UE registers and gets a PDU session" wait_log ue.stdout 'PDU Session Establishment successful' 120
}
start_joining_ue() {  # [UE options]: it joins the multicast session with NAS, 3 s after its PDU session
  start_ue --nas.test_mbs_join_tmgi="$service_id:$MCC$MNC" --nas.test_mbs_join_delay_ms="${JOIN_DELAY_MS:-3000}" "$@"
}
ue_has_multicast() { ue_log 'Joined the multicast MBS session' 40 && ue_log 'multicast MRB ID' 20 && sleep 2; }

# === Traffic =========================================================

traffic() {  # port: sends N datagrams to the ingress tunnel of a session and sets received (unique, at the UE)
  tag=$((tag + 1))
  "$LAB" ns ue python3 -I "$HERE/traffic.py" receive tun_srsue $((N / 100 + 10)) --tag $tag --count "$N" > "$RUN/rx-$tag.json" &
  local rx=$!; sleep 2
  "$LAB" ns python3 -I "$HERE/traffic.py" send $INGRESS "$1" "$N" --tag $tag > "$RUN/tx-$tag.json"
  wait $rx
  received=$(json 'j["received"]' < "$RUN/rx-$tag.json"); received=${received:-0}
}
delivers() { traffic "$1"; echo "      $received of $N datagrams received"; [ "$received" = "$N" ]; }
delivers_none() { traffic "$1"; echo "      $received of $N datagrams received"; [ "$received" = 0 ]; }
