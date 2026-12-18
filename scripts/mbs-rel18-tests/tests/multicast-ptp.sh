#!/usr/bin/env bash
# The gNB gives the session to the UE by its PTP leg: the data go with the C-RNTI and the G-RNTI falls silent.
. "$(dirname "$0")/../lib.sh"
ptp_leg_used() {
  local lcid; lcid=$(sed -nE 's/.*The logical channel of LCID ([0-9]+) has no uplink.*/\1/p' "$RUN/log/ue.log" | head -1)
  local sdus; sdus=$(grep -oE "lcid=${lcid:-none} nof_sdus=[0-9]+" "$RUN/log/gnb.log" | awk -F= '{n += $3} END {print n + 0}')
  echo "      $sdus SDUs in LCID ${lcid:-?}, the PTP leg"
  check "the data go through the PTP leg" [ "$sdus" -ge "$N" ]
}

begin "Multicast by the PTP leg" gnb-ptp.yaml
check "the MB-SMF creates the multicast session" create_multicast
start_joining_ue
check "the UE joins and sets up the multicast MRB" ue_has_multicast
check "the UE receives the session" delivers "$mc_port"
finish ptp_leg_used
