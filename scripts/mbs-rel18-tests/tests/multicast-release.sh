#!/usr/bin/env bash
# Implicit leave: the network releases the PDU session of the only joined UE, or deregisters the UE, and the multicast
# session is released in the gNB and the core.
#   tests/multicast-release.sh [session|deregistration]
. "$(dirname "$0")/../lib.sh"
cause="${1:-session}"
case "$cause" in session|deregistration) ;; *) echo "session or deregistration" >&2; exit 2 ;; esac
release() {
  case "$cause" in
    # As the PCF does when it terminates the SM policy of the PDU session
    session) status_is 204 POST $SMF/nsmf-callback/v1/sm-policy-notify/1/terminate \
      '{"resourceUri":"http://127.0.0.13:7777/npcf-smpolicycontrol/v1/sm-policies/1","cause":"UNSPECIFIED"}' ;;
    # As the UDM does when the subscription is withdrawn
    deregistration) status_is 204 POST "$AMF/namf-callback/v1/imsi-$IMSI/dereg-notify" \
      '{"deregReason":"SUBSCRIPTION_WITHDRAWN","accessType":"3GPP_ACCESS"}' ;;
  esac
}
gnb_released_session() {
  check "the gNB takes the last UE out of the session" gnb_log 'last UE left'
  check "the DU releases the multicast context" gnb_log 'Rx PDU.*: MulticastContextReleaseComplete'
  check "the core confirms the release of the shared delivery" gnb_log 'Rx PDU: DistributionReleaseResponse'
}

begin "Implicit leave: $cause" gnb-harq.yaml
check "the MB-SMF creates the multicast session" create_multicast
start_joining_ue
check "the UE joins and sets up the multicast MRB" ue_has_multicast
check "the UE receives the session" delivers "$mc_port"
check "the network starts it ($cause)" release
check "the MB-SMF forgets the NG-RAN node" wait_log smf.log 'left the context, 1 NG-RAN node' 20
check "nothing arrives any more" delivers_none "$mc_port"
finish gnb_released_session
