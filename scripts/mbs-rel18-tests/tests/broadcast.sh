#!/usr/bin/env bash
# Broadcast: the MB-SMF starts the session in the gNB, the UE finds it in the MCCH and receives it without joining.
. "$(dirname "$0")/../lib.sh"
begin "Broadcast session"
start_ue
check "the MB-SMF creates the broadcast session" create_broadcast
check "the UE sets up the broadcast MRB from the MCCH" ue_log 'Added MRB \(MBS\)'
sleep 2
check "the UE receives the session" delivers "$bc_port"
check "the MB-SMF deletes the session" delete_session "$bc_ref"
check "the UE removes the MRB after the MCCH change" ue_log 'Removed MRB \(MBS\)'
finish
