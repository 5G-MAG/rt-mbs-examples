#!/bin/bash
# Brings up every system the Multicast demo needs, and stops there: no MBS User Service and no
# Ingest Session are created. Those are the content provider's own act, so they are made in the
# rt-mbs-application-provider UI, by loading a template -- see templates/README.md.
#
# Use this when you want to drive provisioning yourself, try different content, or demonstrate
# what the provider does. ./start-all.sh is the same bring-up with the service and session created
# for you.
#
# One Multicast-specific caveat, which does not arise in the Broadcast demo: the UE's NAS-level
# join has already been fired by the time this returns, against the TMGI in env.sh. A session
# provisioned afterwards has to carry that same TMGI, or it is not the session the UE joined.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
MCAST_PROVISION=0 exec ./start-all.sh "$@"
