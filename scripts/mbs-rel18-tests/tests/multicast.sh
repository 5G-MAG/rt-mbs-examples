#!/usr/bin/env bash
# Multicast: NAS join, delivery, deactivation, activation and NAS leave.
. "$(dirname "$0")/../lib.sh"
begin "Multicast session: join, deactivation, activation and leave"
check "the MB-SMF creates the multicast session" create_multicast
start_joining_ue --nas.test_mbs_leave_delay_ms="${LEAVE_DELAY_MS:-75000}"
check "the UE joins and sets up the multicast MRB" ue_has_multicast
check "the UE receives the session" delivers "$mc_port"
check "the session is deactivated" set_activity INACTIVE
sleep 2
check "nothing arrives while it is inactive" delivers_none "$mc_port"
check "the session is activated again" set_activity ACTIVE
sleep 2
check "the UE receives the session again" delivers "$mc_port"
check "the UE leaves the session" ue_log 'Left the multicast MBS session' 90
check "the UE releases the multicast MRB" ue_log 'Releasing bearer MRB'
check "nothing arrives after the leave" delivers_none "$mc_port"
finish
