#!/usr/bin/env bash
# A joined UE is in RRC_INACTIVE when the session is activated: group paging brings it back and it receives the data.
. "$(dirname "$0")/../lib.sh"
group_paging() { check "the gNB pages the group of the session" gnb_log 'MulticastGroupPaging'; }

begin "Activation with the UE in RRC_INACTIVE" gnb-inactive.yaml
check "the MB-SMF creates the multicast session" create_multicast
start_joining_ue --rrc.nr_inactive_state=true
check "the UE joins and sets up the multicast MRB" ue_has_multicast
check "the session is deactivated" set_activity INACTIVE
check "the UE goes to RRC_INACTIVE" ue_log 'entering RRC_INACTIVE' 60
sleep 2
check "the session is activated" set_activity ACTIVE
check "the UE resumes on the group paging" ue_log 'RRCResume received' 30
sleep 2
check "the UE receives the session" delivers "$mc_port"
finish group_paging
