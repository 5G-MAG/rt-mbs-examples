#!/bin/bash
# Cases for the CFR variables of 04-start-ran.sh (MBS_CFR_SAME_AS_SIB1, MBS_CFR_LOCATION_AND_BW): which lines they add to the
# mbs: block of the gNB configuration, which values the script refuses, and that the configuration the script writes is
# valid YAML with the keys where the gNB reads them. The functions and the configuration template are taken from the script
# itself, so a change to either is what these cases run; nothing is started and no radio, namespace or sudo is touched.
cd "$(dirname "${BASH_SOURCE[0]}")/.." \
  || { echo "cannot find the demo directory" >&2; exit 1; }
PASS=0; FAIL=0
check() { if [ "$2" = "$3" ]; then echo "  PASS  $1"; PASS=$((PASS+1)); else echo "  FAIL  $1"; echo "        expected: $3"; echo "        got:      $2"; FAIL=$((FAIL+1)); fi; }

# The output starts with the given text: the script stopped, and said which variable it stopped on.
check_starts() { if [[ "$2" == "$3"* ]]; then echo "  PASS  $1"; PASS=$((PASS+1)); else echo "  FAIL  $1"; echo "        expected to start with: $3"; echo "        got:                    $2"; FAIL=$((FAIL+1)); fi; }

set -a; source env.sh; set +a; source lib.sh

SCRIPT=04-start-ran.sh
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# The helper functions as the script defines them.
eval "$(sed -n '/^mbs_opt() {/,/^}/p' "$SCRIPT")"
eval "$(sed -n '/^mbs_cfr_opts() {/,/^}/p' "$SCRIPT")"
type mbs_opt >/dev/null 2>&1 && type mbs_cfr_opts >/dev/null 2>&1 \
    || { echo "mbs_opt or mbs_cfr_opts not found in $SCRIPT" >&2; exit 1; }

# The lines the variables add, or "refused" with the script's message when it stops. A subshell, because die exits.
lines_for() {  # lines_for VAR=value ...
    ( unset MBS_CFR_SAME_AS_SIB1 MBS_CFR_LOCATION_AND_BW MCCH_WINDOW_DURATION MBS_INTRA_FSAI
      for kv in "$@"; do export "$kv"; done
      MBS_OPTIONAL_LINES=""
      die() { echo "$*" >&2; exit 1; }
      mbs_cfr_opts 2>"$T/err" && printf '%s' "$MBS_OPTIONAL_LINES" ) 2>/dev/null
    local rc=$?
    [ "$rc" -eq 0 ] || { echo "refused: $(cat "$T/err")"; return 0; }
}
NL=$'\n'

echo "1. neither variable set: the mbs: block gets no CFR key"
check "no lines" "$(lines_for)" ""
check "empty values are the same as unset" "$(lines_for MBS_CFR_SAME_AS_SIB1= MBS_CFR_LOCATION_AND_BW=)" ""

echo "2. sameAsSib1ConfiguredLocationAndBW"
check "true writes use_sib1_conf: true" "$(lines_for MBS_CFR_SAME_AS_SIB1=true)" "  use_sib1_conf: true"
check "false writes nothing" "$(lines_for MBS_CFR_SAME_AS_SIB1=false)" ""
for bad in yes 1 TRUE on; do
    check_starts "'$bad' is refused" "$(lines_for MBS_CFR_SAME_AS_SIB1=$bad)" "refused: MBS_CFR_SAME_AS_SIB1 must be true or false"
done

echo "3. locationAndBandwidth"
check "a RIV is written as given" "$(lines_for MBS_CFR_LOCATION_AND_BW=28875)" "  location_and_bw: 28875"
check "zero is a value, not an absent one" "$(lines_for MBS_CFR_LOCATION_AND_BW=0)" "  location_and_bw: 0"
check "the end of the range" "$(lines_for MBS_CFR_LOCATION_AND_BW=37949)" "  location_and_bw: 37949"
check "leading zeros are not octal" "$(lines_for MBS_CFR_LOCATION_AND_BW=0099)" "  location_and_bw: 99"
for bad in 37950 99999 100000 -1 abc 1.5 "12 3" 0x10; do
    check_starts "'$bad' is refused" "$(lines_for "MBS_CFR_LOCATION_AND_BW=$bad")" "refused: MBS_CFR_LOCATION_AND_BW must be a number from 0 to 37949"
done

echo "4. both at once: the gNB would keep the one it reads last, so the script refuses"
check_starts "refused" "$(lines_for MBS_CFR_SAME_AS_SIB1=true MBS_CFR_LOCATION_AND_BW=28875)" "refused: MBS_CFR_SAME_AS_SIB1 and MBS_CFR_LOCATION_AND_BW are alternatives"
check "same false with a RIV is the RIV alone" "$(lines_for MBS_CFR_SAME_AS_SIB1=false MBS_CFR_LOCATION_AND_BW=28875)" "  location_and_bw: 28875"

echo "5. the generated gNB configuration"
# The part of the script from the optional mbs: parameters to the end of the gNB configuration, with the variables the
# script has set by then. The RF settings are those of the zmq radio.
gen_conf() {  # gen_conf VAR=value ... ; writes $T/gnb_bcast.yaml
    ( unset MBS_CFR_SAME_AS_SIB1 MBS_CFR_LOCATION_AND_BW MCCH_WINDOW_DURATION MBS_INTRA_FSAI
      for kv in "$@"; do export "$kv"; done
      GEN_CONF_DIR="$T"; LOG_DIR="$T"
      CELL_BW_MHZ=10; CELL_SRATE_MHZ=11.52; CELL_NOF_PRB=52; CELL_CORESET0_IDX=6; CELL_CSI_ENABLED=false
      CELL_CSI_RESOURCES=0; CELL_MBS_MCS_INDEX=20
      GNB_RF_DRIVER=zmq; GNB_RF_ARGS="tx_port=tcp://127.0.0.1:2100,rx_port=tcp://127.0.0.1:2101,base_srate=11.52e6"
      GNB_RF_SRATE_MHZ=11.52; GNB_RF_TX_GAIN=0; GNB_RF_RX_GAIN=0
      eval "$(sed -n '/^# Optional mbs: parameters/,/^cat > "\$GEN_CONF_DIR\/gnb_bcast.yaml" <<EOF/p' "$SCRIPT" | sed '$d')"
      eval "$(sed -n '/^cat > "\$GEN_CONF_DIR\/gnb_bcast.yaml" <<EOF/,/^EOF$/p' "$SCRIPT")" )
}
mbs_keys() {  # mbs_keys <yaml file>: the keys of the mbs: block, sorted, one line
    python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
print(" ".join(sorted(d["mbs"])))' "$1"
}
mbs_value() {  # mbs_value <yaml file> <key>
    python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
print(d["mbs"].get(sys.argv[2], "<absent>"))' "$1" "$2"
}

gen_conf; rc=$?
check "the default configuration is generated" "$rc" "0"
check "valid YAML with a cell and an mbs block" "$(python3 -I -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1])); print(sorted(d)[:3], "cell_cfg" in d, "mbs" in d)' "$T/gnb_bcast.yaml")" "['cell_cfg', 'cu_cp', 'cu_up'] True True"
check "no use_sib1_conf by default" "$(mbs_value "$T/gnb_bcast.yaml" use_sib1_conf)" "<absent>"
check "no location_and_bw by default" "$(mbs_value "$T/gnb_bcast.yaml" location_and_bw)" "<absent>"
DEFAULT_KEYS=$(mbs_keys "$T/gnb_bcast.yaml")
check "SIB20 is still scheduled" "$(python3 -I -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1])); print([s["sib_mapping"] for s in d["cell_cfg"]["sib"]["si_sched_info"]])' "$T/gnb_bcast.yaml")" "[2, 20]"

gen_conf MBS_CFR_SAME_AS_SIB1=true
check "use_sib1_conf is true under mbs:" "$(mbs_value "$T/gnb_bcast.yaml" use_sib1_conf)" "True"
check "location_and_bw is absent" "$(mbs_value "$T/gnb_bcast.yaml" location_and_bw)" "<absent>"
check "the other mbs keys are the default ones and use_sib1_conf" "$(mbs_keys "$T/gnb_bcast.yaml")" "$(python3 -I -c 'import sys; print(" ".join(sorted(sys.argv[1].split())))' "$DEFAULT_KEYS use_sib1_conf")"

gen_conf MBS_CFR_LOCATION_AND_BW=28875
check "location_and_bw is 28875 under mbs:" "$(mbs_value "$T/gnb_bcast.yaml" location_and_bw)" "28875"
check "use_sib1_conf is absent" "$(mbs_value "$T/gnb_bcast.yaml" use_sib1_conf)" "<absent>"

gen_conf MBS_CFR_SAME_AS_SIB1=true MCCH_WINDOW_DURATION=20
check "the CFR key and another optional key together: use_sib1_conf" "$(mbs_value "$T/gnb_bcast.yaml" use_sib1_conf)" "True"
check "the CFR key and another optional key together: window_duration" "$(mbs_value "$T/gnb_bcast.yaml" window_duration)" "20"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
