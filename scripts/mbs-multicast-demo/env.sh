#!/bin/bash
# Shared configuration for the MBS Multicast end-to-end demo scripts.
# Source this file, don't execute it: `source env.sh`.
#
# This is the Multicast sibling of ../mbs-broadcast-demo/env.sh and is deliberately kept
# line-for-line comparable with it: the two demos differ in what the 5GC does with the MBS
# Session, not in how the media, the MBSF/MBSTF or the RAN are brought up. Everything
# Multicast-specific is grouped at the end of this file, under "MBS Multicast".
#
# Every path below is a default, and every one can be overridden. Three ways, in the order
# they are applied:
#
#   1. local.env beside this file, if it exists. Gitignored, so machine-specific paths live
#      there rather than in a tracked script. Copy local.env.example and edit. This is the
#      same convention as scripts/tmux/local.env, which this repository already uses.
#   2. Environment variables, which win over local.env: REPOS_ROOT=/srv/code ./demo up
#   3. Editing the defaults here, which is the option that makes your checkout diverge.
#
# The layout assumed by the defaults is one this project's own development machine happens
# to use ($HOME/Repos, with the MBS repositories grouped under rt-mbs/). Nothing requires
# it: if your checkouts are somewhere else, or scattered, set the roots or the individual
# directories. `./demo doctor` reports which of them it cannot find and names the variable
# that moves each one, so a wrong layout is caught before anything starts rather than deep
# inside a script.

set -a

# Machine-specific overrides, if the operator has written any. Read before every default
# below, so it can set the roots as well as individual directories. Gitignored on purpose.
_DEMO_ENV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$_DEMO_ENV_DIR/local.env" ] && . "$_DEMO_ENV_DIR/local.env"

# ------------------------------------------------------------------------------------
# Repository locations
# ------------------------------------------------------------------------------------
REPOS_ROOT="${REPOS_ROOT:-$HOME/Repos}"
RTMBS_ROOT="${RTMBS_ROOT:-$REPOS_ROOT/rt-mbs}"
RAN_ROOT="${RAN_ROOT:-$REPOS_ROOT}"                 # parent of ocudu / srsRAN_4G_mbs

# Each is overridable on its own, not only through the roots: checkouts are not always all
# in one place, and a contributor working on one component often has that one elsewhere.
OPEN5GS_DIR="${OPEN5GS_DIR:-$REPOS_ROOT/open5gs}"
MBSTF_DIR="${MBSTF_DIR:-$RTMBS_ROOT/rt-mbs-transport-function}"
MBSF_DIR="${MBSF_DIR:-$RTMBS_ROOT/rt-mbs-function}"
CLIENT_DIR="${CLIENT_DIR:-$RTMBS_ROOT/rt-mbs-client}"
APP_DIR="${APP_DIR:-$RTMBS_ROOT/rt-mbs-application}"
PROVIDER_DIR="${PROVIDER_DIR:-$RTMBS_ROOT/rt-mbs-application-provider}"
# The content tree (03-start-media-server.sh's copied VOD package, the carousel manifest, and
# live-encoder.sh's/live-carousel.sh's ffmpeg output) always lives under here, at $MEDIA_DIR/public
# -- true for both values of MEDIA_ORIGIN_BACKEND below, since only the process serving that tree
# differs. express-mock-media-server itself is also still used directly by this repo's own test/
# suite, independent of this demo.
MEDIA_DIR="${MEDIA_DIR:-$RTMBS_ROOT/rt-mbs-examples/express-mock-media-server}"
# rt-media-origin (5G-MAG/rt-media-origin): the generic config-driven origin that
# 03-start-media-server.sh points at $MEDIA_DIR/public when MEDIA_ORIGIN_BACKEND=rt-media-origin.
# A separate top-level checkout, like open5gs/the two srsRAN forks, not one of the six rt-mbs-*
# components: it is a shared reference-tools repository, not MBS-specific. Unused, and its checkout
# not required, when MEDIA_ORIGIN_BACKEND=legacy.
MEDIA_ORIGIN_DIR="${MEDIA_ORIGIN_DIR:-$REPOS_ROOT/rt-media-origin}"
# Which server 03-start-media-server.sh starts to serve $MEDIA_DIR/public:
#   legacy (default)  -- this repository's own express-mock-media-server. No MEDIA_ORIGIN_DIR
#                        checkout needed.
#   rt-media-origin   -- 5G-MAG/rt-media-origin, generic and config-driven (see above). The
#                        default stays legacy while that repository is not yet public, so a
#                        fresh clone of this one runs without it.
# Both serve the same directory the same way at the same $MEDIA_HOST:$MEDIA_PORT, so every other
# script (start-all.sh, status.sh, 06-provision-*.sh, live-encoder.sh, live-carousel.sh) is
# unaffected by which one is running.
MEDIA_ORIGIN_BACKEND="${MEDIA_ORIGIN_BACKEND:-legacy}"
# The gNB repository is 5G-MAG/ocudu (branch 5mbs), so that is the directory a plain
# `git clone` produces and the default here. The srsRAN-based 5G-MAG/srsRAN_Project_mbs is
# deprecated and no longer accepted.
GNB_DIR="${GNB_DIR:-$RAN_ROOT/ocudu}"
UE_DIR="${UE_DIR:-$RAN_ROOT/srsRAN_4G_mbs}"

# Binaries (built positions, not an `install/` staging tree -- matches how every one of
# these repos is actually built and run in this project today: in-tree `build/`, no `make
# install` step).
#
# Each is overridable, so an instrumented build can be swapped in for one component without
# touching the others. To run MBSTF under AddressSanitizer, for example:
#   MBSTF_BUILD=.../rt-mbs-transport-function/build-asan \
#   ASAN_OPTIONS=detect_leaks=0:log_path=/tmp/asan ./start-all.sh
#
# An MBSTF built against the Release 19 uplift of Open5GS (Open5GS 2.8) reads the SBI part of its configuration in the
# form the other network functions use, so start it with MBSTF_CONFIG_FORM=uplift (the default, legacy, is the form of
# the earlier builds); see 02-start-mbs-function.sh.
OPEN5GS_BUILD="${OPEN5GS_BUILD:-$OPEN5GS_DIR/build}"
MBSTF_BUILD="${MBSTF_BUILD:-$MBSTF_DIR/build}"
MBSF_BUILD="${MBSF_BUILD:-$MBSF_DIR/build}"
GNB_BIN="${GNB_BIN:-$GNB_DIR/build/apps/gnb/gnb}"
UE_BIN="${UE_BIN:-$UE_DIR/build/srsue/src/srsue}"
CLIENT_BIN="${CLIENT_BIN:-$CLIENT_DIR/build/mbs-client}"

# ------------------------------------------------------------------------------------
# Run-time state: configs, logs, pidfiles, content -- all under this script directory's
# own `run/` subdirectory, not /tmp and not scattered across the source trees.
# ------------------------------------------------------------------------------------
DEMO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUN_DIR="$DEMO_ROOT/run"
CONF_DIR="$DEMO_ROOT/configs"          # static, git-tracked config templates
GEN_CONF_DIR="$RUN_DIR/configs"        # generated, per-run copies (gitignored)
LOG_DIR="$RUN_DIR/logs"
PID_DIR="$RUN_DIR/pids"
MBSF_CACHE_DIR="$RUN_DIR/mbsf-cache"
STATE_DIR="$RUN_DIR/state"             # IDs of the service/session this run created

# ------------------------------------------------------------------------------------
# Network namespace / RAN-side topology
#
# The gNB, UE, rt-mbs-client and rt-mbs-application all run inside one Linux network
# namespace (`ns-gnb`) so the UE's own PDU-session TUN device (`tun_bcastue`) and the
# ZMQ RF loopback between gNB and UE stay isolated from the host's routing table. The
# 5G core network functions (NRF..UPF, MBSF, MBSTF) run in the *root* namespace on
# 127.0.0.0/8 loopback addresses (no netns needed for them -- the whole 127.0.0.0/8
# range is usable without adding addresses). A veth pair crosses the boundary for N2/N3
# (AMF NGAP + UPF GTP-U).
# ------------------------------------------------------------------------------------
NETNS=ns-gnb
VETH_ROOT=veth-h        # root-namespace end
VETH_NS=veth-g          # ns-gnb end
VETH_ROOT_ADDR=10.99.0.1
VETH_NS_ADDR=10.99.0.2
VETH_PREFIX=30
# AMF2=1 (a second AMF of the AMF set): its NGAP address, on the registered NGAP port 38412, and the gNB's end of it
AMF2_NGAP_ADDR=10.99.1.1
AMF2_NGAP_NS_ADDR=10.99.1.2

# 5GC control-plane addresses (loopback, root namespace)
NRF_ADDR=127.0.0.10
AUSF_ADDR=127.0.0.11
UDM_ADDR=127.0.0.12
PCF_ADDR=127.0.0.13
NSSF_ADDR=127.0.0.14
BSF_ADDR=127.0.0.15
UDR_ADDR=127.0.0.20
AMF_ADDR=127.0.0.5
SMF_ADDR=127.0.0.4
UPF_ADDR=127.0.0.7
MBSF_ADDR=127.0.0.67
MBSAF_ADDR=127.0.0.67    # MBSF's own status-announcement listener shares its host address
MBSTF_SBI_ADDR=127.0.0.59
MBSTF_DISTSESSION_ADDR=127.0.0.62
MBSTF_INGEST_ADDR=127.0.0.61
SBI_PORT=7777

PLMN_MCC=001
PLMN_MNC=01
TAC=1

# rt-mbs-client / rt-mbs-application (inside ns-gnb)
MBS_CLIENT_API_PORT=3031
APP_PORT=3050
RADIO_API_PORT=3011

# rt-mbs-application-provider (root namespace / host)
PROVIDER_PORT=8091
PROVIDER_AUTH_USER=admin
PROVIDER_AUTH_TOKEN=testtoken123

# Media server (root namespace / host -- reached by MBSTF, which also runs in the root
# namespace, over loopback; the UE/client side never talks to it directly, only via
# FLUTE carried over the veth pair once MBSTF has pulled and carouselled the content)
MEDIA_HOST=127.0.0.1
MEDIA_PORT=3004

# Content: MWC TV/Radio DASH package this demo carousels. Read-only source; scripts copy
# from here, never write into it.
MWC_CONTENT_ROOT="${MWC_CONTENT_ROOT:-$HOME/MWC_TV_RADIO/dash}"
# Source file the looping live encoder (live-encoder.sh) plays on repeat, and the name of the
# presentation it writes under the media server's public directory. Both are named here rather
# than inside that script so the bypass demo's ingest session and its encoder cannot disagree
# about which presentation they mean, and so a deployment holding its content elsewhere overrides
# one variable instead of editing a script.
LIVE_SOURCE_MEDIA="${LIVE_SOURCE_MEDIA:-$HOME/MWC_TV_RADIO/TV_1.mp4}"
LIVE_STREAM_NAME="${LIVE_STREAM_NAME:-tv_1_live}"
# Directory holding the source clips the channel line-up names, and the line-up itself. Every
# channel in it is encoded and served by the origin; the ones marked onAir are also carried over
# the radio as their own MBS User Service. The same four channels, under the same names, are in
# rt-mbms-examples' and rt-dvb-i-examples' own channels.json.
CONTENT_ROOT="${CONTENT_ROOT:-$HOME/MWC_TV_RADIO}"
CHANNELS_FILE="${CHANNELS_FILE:-$DEMO_ROOT/channels.json}"
# The demo distributes the full tv_1 package: 157 objects, ~33 MB.
#
# Trimmed variants (tv_1_short, tv_1_micro) previously stood in for it because the full package
# never achieved full coverage: the FDT was invalidated before it could finish, and the carousel
# starved its own largest objects. Both causes have since been fixed in the transport function
# (FDT instances are retained across a carousel repetition, and the transmit window no longer
# inverts for the largest objects), so the reason for cutting the content down no longer applies.
DEMO_STREAM="${DEMO_STREAM:-tv_1}"
# maxContBitRate governs the Distribution Session's own real on-air transmission-rate
# cap, independent of CAROUSEL_REPETITION_MS (which only controls how often MBSTF
# refetches each object from origin, not the transmitter's own pacing). Found live this
# session: at 10 Mbps, MBSTF handed content to the gNB faster than this test rig's
# ZMQ RF loopback could keep up with in real time, overflowing the RLC queue (tens of
# thousands of dropped SDUs observed) and coinciding with a high PDSCH CRC failure rate.
# 500 Kbps/2 Mbps/800 Kbps were all tried under this fork's own default *adaptive* MCS
# scheduling (greedy, picks the highest MCS/code rate that fits the pending bytes) --
# that scheduling choice itself was the deeper problem: its own content-session CRC
# failure rate ran close to 50% live, independent of bitrate. Fixed properly in
# the gNB (mbs_session_fallback_scheduler.cpp: honouring
# scheduler_mbs_session_expert_config's own mbs_use_fixed_mcs, fixed at MCS 18 -- a
# deliberate middle point, not a table lookup, chosen and verified live rather than
# guessed): CRC success measured at 94% (33/35) with this fix, versus ~50% before.
# MCS 18's own real throughput ceiling was then measured live the same way as before
# (bytes granted / wall time for the content session's own G-RNTI): ~382 Kbps, not
# 800 Kbps -- confirmed by 800 Kbps overflowing the RLC queue again (641 SDUs dropped)
# even with the reliability fix in place. 300 Kbps sits with real margin under that
# measured ceiling.
# NOTE: the ~382 Kbps ceiling recorded above was measured on a build where the MBS session
# scheduler progressively starved itself of grants (per-slot mbs_session_grants list was never
# reset, so each slot became permanently unschedulable once it filled). With that fixed, the
# real ceiling needs re-measuring before this value can be treated as the rig's actual limit.
# Overridable so it can be measured without editing this file.
INGEST_MAX_BITRATE="${INGEST_MAX_BITRATE:-2 Mbps}"
# What actually paces a carousel is this interval, not the bit-rate ceiling: the whole object set
# is re-sent once per interval, so the delivered rate is (total carousel bytes / interval) and the
# ceiling only bounds it. tv_1 is ~33 MB, so 300 s asks for about 880 kbps and 150 s for about
# 1.76 Mbps; the ceiling above leaves headroom over the former without inviting the latter.
# A receiver joining at an arbitrary moment needs one full interval to reach complete coverage,
# which is the cost of carouselling a package this size. Both values are overridable so the rate
# this rig actually sustains can be measured rather than assumed.
CAROUSEL_REPETITION_MS="${CAROUSEL_REPETITION_MS:-300000}"

# Live-looping demo content (07-live-carousel-regen.sh plus an ffmpeg live-DASH encoder, following
# the pattern in rt-mbms-examples/flute-ffmpeg/files/ffmpeg-dash.sh). The encode is ~400 Kbps video
# plus 64 Kbps audio, ~464 Kbps native. Unlike the static content above, this path is the loopback
# bypass, so no RAN throughput ceiling constrains it and the 300 Kbps budget used there does not
# apply.
#
# This is the ceiling declared as the ingest session's maxContBitRate, and it has to hold against a
# rate that is not the native encode rate: 07-live-carousel-regen.sh derives one repetitionInterval
# per cycle from the window's byte total at that moment, while MBSTF re-reads that value only on its
# next manifest poll (ObjectCarouselPackager.cc computes total_bit_rate from whichever value it
# currently holds). Between the two, a growing live window makes the interval it holds too short for
# the bytes now present, so the implied rate can exceed what the interval was computed for.
# Exceeding the declared ceiling makes ObjectCarouselPackager reject each cycle, and the resulting
# notification rate can exhaust the SBI message pool.
#
# No spec clause governs this value: it is an engineering choice, set far enough above any
# total this encode's window (10+5 segments at ~464 Kbps native) can imply that the drift above
# cannot reach it, rather than close enough to need re-tuning whenever the window changes shape.
LIVE_INGEST_MAX_BITRATE="12 Mbps"

# The addressing the MBSF nominates for a Distribution Session that supplies no SSM of its own,
# carried into mbsf.yaml's broadcastDistribution block by 02-start-mbs-function.sh.
#
# This demo's session is identified by a TMGI, not an SSM (see the MBS Multicast section at the end
# of this file), so unlike the Broadcast demo nothing here sends mbsSessionId.ssm. The MBSF then
# nominates its own transport addressing from these values instead of deriving it from an AF-
# supplied pair, which is the same code path a TMGI-only Broadcast session takes -- TS 26.502
# V18.6.0 clause 4.5.6 and Annex B.3.1 put that nomination on the MBSF. They still have to be set,
# and they still have to be free: the MBSF refuses a second session on an address already in use.
#
# The destination differs from the Broadcast demo's on purpose, so both demos can be provisioned
# against one MBSF without colliding.
BCAST_SSM_SOURCE=127.0.0.68
BCAST_SSM_DEST=232.0.0.69

# Extra gNB CLI arguments. `cu_cp` selects the CU-CP subcommand.
#
# The multicast test/dev subcommand `test_only_mbs` is deliberately NOT in this default. Every option
# under it is multicast (--test_only_multicast_g_rnti, the five --multicast_drx_*,
# --test_only_multicast_mrb_lcid and its RLC t-Reassembly) and each is translated into
# mbs.multicast_cfg.*, which nothing on the broadcast path reads. A broadcast-only gNB does not define
# the subcommand at all and refuses to start when given it ("The following argument was not expected:
# test_only_mbs"), which is what this demo runs against.
#
# For a multicast-capable gNB that expects the subcommand, override:
#   GNB_EXTRA_ARGS="cu_cp test_only_mbs" ./start-all.sh
GNB_EXTRA_ARGS="${GNB_EXTRA_ARGS:-cu_cp}"

# How long 05-start-client-and-app.sh waits for the UE's tun_bcastue interface to get an address,
# i.e. for RRC attach plus PDU session establishment. The README quotes 10-30s as typical; a machine
# that is busy, or one whose ZMQ virtual radio is competing for CPU, can take considerably longer, so
# this is a configuration option rather than a fixed bound.
UE_TUN_WAIT_SECS="${UE_TUN_WAIT_SECS:-180}"
# The NR cell the gNB serves, and the frequency the MBSF announces for it (mbsf.nrParameters, TS 26.517
# V18.6.0 table 5.2.9-2: freqBandIndicator and aRFCNValue). One value, used by both.
NR_BAND="${NR_BAND:-3}"
NR_DL_ARFCN="${NR_DL_ARFCN:-368500}"
# How long 04-start-ran.sh waits for the gNB's DU to report it has started before starting the UE.
GNB_READY_WAIT_SECS="${GNB_READY_WAIT_SECS:-60}"

# The UE's subscriber identity. These three are written into the generated ue_bcast.conf AND used to
# provision the subscriber in the UDR's MongoDB, so a single definition keeps the two from drifting:
# a UE whose IMSI is not in the database is rejected at registration with "PLMN not allowed", which
# reads as a radio or PLMN misconfiguration rather than as a missing database row.
# Test credentials only. All-zero K/OPc is what the soft USIM in ue_bcast.conf has always used.
UE_IMSI="${UE_IMSI:-001011234567892}"
UE_KEY="${UE_KEY:-00000000000000000000000000000000}"
UE_OPC="${UE_OPC:-00000000000000000000000000000000}"

# The S-NSSAI the subscriber is provisioned with. It must match what 01-start-core-nfs.sh writes
# into the AMF, SMF and NSSF configurations and what 04-start-ran.sh writes into the gNB, all of
# which are sst 1 / sd 1 here. A subscriber whose slice does not match is authenticated and then
# rejected with "No Allowed-NSSAI" (5GMM cause #62), which reads as a slicing problem rather than a
# provisioning one.
UE_SLICE_SST="${UE_SLICE_SST:-1}"
UE_SLICE_SD="${UE_SLICE_SD:-000001}"

# MBS User Service / Ingest Session identity for this demo
DEMO_SERVICE_EXT_ID="https://mwc-tv-radio.ebu.io/services/${DEMO_STREAM}"
DEMO_SERVICE_NAME="5G-MAG.tv 1"
DEMO_SERVICE_DESC="5G-MAG demo TV channel, carouselled from the demo's media origin"

# UE pre-configuration for 5MBS (3GPP TS 24.575). When 1, the client is given the
# pre-configuration object instead of the deployment-fixed announcement_channel block, and
# acquires the Service Announcement from it. Clause 4 of that specification makes the object
# optional, so the default is off and the demo behaves as it always has.
UE_PRE_CONFIGURATION="${UE_PRE_CONFIGURATION:-0}"

# ------------------------------------------------------------------------------------
# MBS Multicast
#
# Everything below this line is what makes this demo Multicast rather than Broadcast.
# ------------------------------------------------------------------------------------

# The MBS Session ID this Multicast session is provisioned with, as a TMGI.
#
# TS 23.247 V18.8.0 clause 6.5.1 allows a multicast MBS session to be identified by either
# form -- "-TMGI (for broadcast and multicast MBS sessions);" and "-source specific IP
# multicast address (for multicast MBS sessions)." -- and this demo uses the TMGI form
# deliberately, for a reason particular to how the join is triggered here: the SMF's
# test-only join bridge has to be configured with the TMGI before the SMF process starts,
# so the TMGI cannot be one the MB-SMF allocates at session-creation time. The AF (the
# provider, through the MBSF) therefore supplies it.
#
# The same value has to appear in three places, which is why it lives here and nothing
# hardcodes it: the SMF's own test_only_mbs_join config (01-start-core-nfs.sh), the
# subscriber's MBS subscription data in MongoDB (01-start-core-nfs.sh), and the
# Distribution Session the provider creates (06-provision-multicast-service.sh).
MCAST_TMGI_MBS_SERVICE_ID="${MCAST_TMGI_MBS_SERVICE_ID:-AF0ECE}"
MCAST_TMGI_MCC="${MCAST_TMGI_MCC:-$PLMN_MCC}"
MCAST_TMGI_MNC="${MCAST_TMGI_MNC:-$PLMN_MNC}"

# The subscriber whose PDU Session Establishment fires the test-only join trigger. Must be
# the IMSI the UE in 04-start-ran.sh attaches with, because the trigger fires on that UE's
# own PDU session.
MCAST_UE_IMSI="${MCAST_UE_IMSI:-001011234567892}"

# Service identity for the Multicast service, kept distinct from the Broadcast demo's so
# both can be provisioned against one MBSF without colliding on extServiceIds.
MCAST_SERVICE_ID="${MCAST_SERVICE_ID:-https://mwc-tv-radio.ebu.io/services/tv_1_multicast}"
MCAST_SERVICE_NAME="${MCAST_SERVICE_NAME:-MWC TV 1 multicast}"
MCAST_SERVICE_DESC="${MCAST_SERVICE_DESC:-Looping live DASH over a Multicast MBS Session}"

set +a

