#!/usr/bin/env bash
# Multicast HARQ-ACK: the UE acknowledges the PDSCH of the G-RNTI on the PUCCH.
#   tests/multicast-harq.sh [4_1|4_2]   DCI format 4_1 (default), or 4_2 with the HARQ-ACK enabled in the DCI
. "$(dirname "$0")/../lib.sh"
dci="${1:-4_1}"
case "$dci" in 4_1) overlay=gnb-harq.yaml ;; 4_2) overlay=gnb-harq-dci42.yaml ;; *) echo "4_1 or 4_2" >&2; exit 2 ;; esac
multicast_pdschs() { grep -cE 'PDSCH: .*g-multicast-rnti=.*CRC=OK.*ack_tti_tx=' "$RUN/log/ue.log"; }
pucch_acks() { grep -cE 'PUCCH: .*ack=[01]' "$RUN/log/ue.log"; }

begin "Multicast HARQ-ACK with DCI format $dci" $overlay
check "the MB-SMF creates the multicast session" create_multicast
start_joining_ue
check "the UE joins and sets up the multicast MRB" ue_has_multicast
before=$(pucch_acks)
check "the UE receives the session" delivers "$mc_port"
check "the PDSCHs of the session come with DCI format $dci" grep -q "g-multicast-rnti=.*dci=$dci" "$RUN/log/ue.log"
pdschs=$(multicast_pdschs) acks=$(($(pucch_acks) - before))
echo "      $pdschs multicast PDSCHs decoded, $acks PUCCHs with HARQ-ACK"
check "the UE acknowledges them on the PUCCH" [ "$acks" -gt 0 -a "$acks" -ge $((pdschs * 9 / 10)) ]
finish
