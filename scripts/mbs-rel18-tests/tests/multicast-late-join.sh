#!/usr/bin/env bash
# A UE joins a session that is already transmitting: from its first datagram on, none is missing.
. "$(dirname "$0")/../lib.sh"
N="${N_LATE:-2000}" JOIN_DELAY_MS=10000
no_gap_after_join() {
  local rx="$RUN/rx-$tag.json" first last dup
  read -r first last dup <<< "$(json '"%s %s %s" % (j["first"], j["last"], j["duplicates"])' < "$rx")"
  echo "      datagrams $first to $last, $received received, $dup duplicates"
  [ "$received" -gt 0 ] && [ "$first" -gt 0 ] && [ "$last" = $((N - 1)) ] && [ "$received" = $((last - first + 1)) ] && [ "$dup" = 0 ]
}

begin "Join to a session that is transmitting" gnb-harq.yaml
check "the MB-SMF creates the multicast session" create_multicast
start_joining_ue
traffic "$mc_port"
check "the UE joins while the data flow" ue_has_multicast
check "nothing is lost or repeated from the first datagram on" no_gap_after_join
finish
