# Tutorial: the MBS Multicast stack

The Multicast sibling of `../mbs-broadcast-demo/`. Same cold start: network namespace, 5G core,
MBSF/MBSTF, a media server, a gNB and UE pair over ZMQ RF loopback (no SDR hardware), rt-mbs-client
and both web portals. What differs is what the 5GC is asked to build, and it is worth reading the
next two sections before running anything, because this demo does **not** reach decoded video and
the reason is not a fault in these scripts.

## Read this first: what this demo reaches, and where it stops

Multicast is not further along than Broadcast in this stack; it is further along in the *control
plane* and not yet arrived in the *user plane*. Concretely, this demo exercises, all for real:

1. an MBS User Service provisioned as `servType: MULTICAST` through the provider and the MBSF;
2. a Multicast MBS Session created at the MB-SMF, identified by a TMGI the AF chose;
3. the Service Announcement carousel, whose Session Description announces
   `a=mbs-servicetype:multicast <TMGI>`;
4. a UE join, correlated against that real MBS Session;
5. authorization of that join against real MBS subscription data served by the UDM from the UDR;
6. a real `PDUSessionResourceModifyRequestTransfer` relayed to the gNB over NGAP;
7. the gNB creating a CU-CP MBS Session, Distribution Setup, E1AP MC Bearer Context Setup, and
   sending a real RRC Reconfiguration carrying the G-RNTI (and, with the MRB options this demo
   sets, an MRB);
8. the UE accepting that reconfiguration and blind-searching DCI formats 4_1 and 4_2 on that
   G-RNTI.

It stops there. In the one recorded live run of this chain the UE's PDCCH searches came back
`crc=KO` throughout, because the test-only bridge delivers the G-RNTI configuration and not a
scheduled PDSCH grant: the gNB has a separate, already-recorded gap in sourcing the multicast
session's QoS flows, and until that is closed nothing is transmitted on the G-RNTI to decode. So
the player will not show multicast video. Everything up to and including step 8 is checkable, and
that is what this demo is for.

**Status of these scripts themselves: written, not yet run end to end.** They are derived from the
Broadcast demo's scripts, which are exercised routinely; every file here that is unchanged from
that demo is proven, and the changed parts (this README, `env.sh`'s own MBS Multicast section,
`01-start-core-nfs.sh`'s subscription and SMF blocks, `04-start-ran.sh`'s gNB bridge block,
`06-provision-multicast-service.sh`, `start-all.sh`) have been syntax-checked and, for the MongoDB
update, tested directly against the live database, but the whole has not been run as one. Expect to
debug it the first time.

## Read this second: it needs three branches the Broadcast demo does not

This is the part most likely to waste your afternoon. The Broadcast demo runs against each
component's `feature/mbs-compliance-fixes`. This one cannot: three of the binaries it starts need
their `feature/mbs-multicast` branch, because the code it drives exists only there.

| Component | Branch this demo needs | Why |
|---|---|---|
| `open5gs` | `feature/mbs-multicast` | The SMF's `test_only_mbs_join` bridge, the multicast join/leave relay, the UDM/UDR MBS subscription data and the AMF's Distribution Setup receive side are all on that branch only |
| `srsRAN_Project_mbs` | `feature/mbs-multicast` | `test_only_multicast_g_rnti_bridge` and `test_only_multicast_g_rnti_join_reconfig` (CU-CP), and the `test_only_multicast_*` config options this demo sets, exist only there |
| `srsRAN_4G_mbs` | `feature/mbs-multicast` | The UE's multicast RNTI configuration and DCI 4_1/4_2 blind search exist only there |
| everything else | same as Broadcast | MBSF, MBSTF, client, provider, application and the media server need no multicast-specific branch |

`open5gs`'s multicast branch has been rebased onto its Broadcast tip, so a build from it carries
every Broadcast-side fix. The two srsRAN branches have not, and still trail theirs
(`srsRAN_Project_mbs` lacks four Broadcast commits, three of them scheduler behaviour a multicast
run would want; `srsRAN_4G_mbs` lacks three). Rebasing those two is deliberately outstanding work,
not an oversight, and the reasons are recorded in
`Standards2Deployments/projects/rt-mbs/srsRAN_Project_mbs.md` along with exactly what their delta
is. `env.sh` lets you point at any
build directory, so you can keep separate build trees per branch rather than switching in place:

```bash
OPEN5GS_BUILD=~/Repos/open5gs/build-multicast \
GNB_BIN=~/Repos/srsRAN_Project_mbs/build-multicast/apps/gnb/gnb \
UE_BIN=~/Repos/srsRAN_4G_mbs/build-multicast/srsue/src/srsue \
  ./start-all.sh
```

## Which script

| Script | What it does | When |
|---|---|---|
| `./start-all.sh` | Everything, gNB and UE included, and provisions a MULTICAST service | The full end-to-end |
| `./start-systems.sh` | The same bring-up, creating no service at all | Provisioning it yourself from the provider |

There is deliberately **no RAN-free path** here, unlike the Broadcast demo's `start-bypass-live.sh`.
Bypassing the gNB and UE would remove the join, the NGAP relay and the MRB, which is the whole of
what makes this Multicast rather than a FLUTE stream over loopback. If you want to watch video
without the radio, use the Broadcast demo's bypass path: the media, the operating mode and the
announcement channel are identical.

Both scripts reset anything already running first, so they are safe to run twice. `./stop-all.sh`
stops everything, the encoder included. `./status.sh` shows what is up.

The two demos cannot run at the same time: they share the network namespace, the 5GC addresses, the
ports and the MBSF. Run `./stop-all.sh` in one before starting the other.

### What "it worked" looks like

After `./start-all.sh` returns, give it a minute. These are the checks that matter for Multicast,
in the order the chain happens, so the first one that fails tells you where it stopped.

| Check | Where | Healthy |
|---|---|---|
| The session was created as multicast | `grep -i 'MULTICAST' run/logs/mbsf.log` | the service type reaching the MB-SMF |
| The announcement says multicast | `grep mbs-servicetype run/mbsf-cache/*/*.sdp` | `multicast <TMGI in decimal>` |
| The join fired and was authorized | `grep -i 'test_only\|multicast' run/logs/smf.log` | a join, then an authorization from subscription data, not a refusal |
| The AMF relayed Distribution Setup | `grep -i 'MBS Multicast gNB Context' run/logs/amf.log` | `ContextUpdate succeeded` |
| The gNB built the session and MRB | `grep -i 'multicast\|G-RNTI\|MRB' run/logs/gnb.log` | an MBS Session, an MRB, the G-RNTI you configured |
| The UE accepted the reconfiguration | `grep -i 'reconfiguration successful' run/logs/ue_bcast.log` | present |
| The UE is searching that G-RNTI | `grep -ci '4_1\|4_2' run/logs/ue_bcast.log` | grows steadily |
| Media decoding on the G-RNTI | `grep -ci 'crc=OK' run/logs/ue_bcast.log` | **expected to stay 0** — see the first section |

The last row is the honest one: it is the step this stack has not reached, and a run that gets every
other row right is a successful run of this demo.

### One UE, one RRC state

This demo drives a single UE which is in RRC_CONNECTED from attach onward and never leaves it, and
that is the only state any of this has been exercised in. The table above says nothing about the
others, because the code paths are not there to exercise:

- **CM-IDLE.** TS 23.247 V18.8.0 clause 7.2.5.2 step 3 is how an activating session reaches a UE that
  is not already connected: "The SMF invokes Namf_MT_EnableGroupReachability Request". It is absent
  from open5gs entirely, as is the Multicast Group Paging of step 5. In the gNB, the paging IE exists
  in the generated NGAP/F1AP codecs and nothing calls it.
- **RRC_INACTIVE.** Clause 7.2.3.8's whole family of procedures for delivering multicast data to UEs
  in RRC_INACTIVE has no implementation on either side, and the Rel-18 IE that carries it,
  `MRB-InfoMulticast-r18`, is not in the gNB tree.

So a second UE, a UE left to go idle, or a UE allowed into RRC_INACTIVE would all reach paths that do
not exist. Do not read a green run of this demo as multicast working in general.

### The TMGI, and why it is fixed rather than allocated

The SMF's test-only join bridge is configured with a TMGI before the SMF process starts, so the
TMGI cannot be one the MB-SMF allocates when the session is created. The AF supplies it instead,
which TS 23.247 V18.8.0 clause 6.5.1 allows for a multicast session: *"-TMGI (for broadcast and
multicast MBS sessions);"* alongside *"-source specific IP multicast address (for multicast MBS
sessions)."*

One value therefore has to agree in four places, and `env.sh` is the only place it is written:

- `MCAST_TMGI_MBS_SERVICE_ID` / `MCAST_TMGI_MCC` / `MCAST_TMGI_MNC` in `env.sh`;
- the SMF's `test_only_mbs_join.tmgi` block, generated by `01-start-core-nfs.sh`;
- the subscriber's `mbs_allowed_session_id`, written by `01-start-core-nfs.sh`;
- the Distribution Session's `mbsSessionId.tmgi`, sent by `06-provision-multicast-service.sh`.

Change it in `env.sh` and all of them follow.

### The G-RNTI and MRB LCID, and why they are configured by hand

TS 38.401 and TS 38.473 define no F1AP field that carries the DU's allocated G-RNTI to the CU-CP,
and none that carries the MRB's LCID either. The gNB fork therefore has a clearly-labelled
test-only bridge: the same values are set on both halves by hand, and `04-start-ran.sh` writes them
from `MCAST_G_RNTI` (default `45056`, which is `0xB000`, the value the one recorded live run used), `MCAST_MRB_LCID` (default `21`) and
`MCAST_MRB_T_REASSEMBLY_MS` (default `50`).

`21` is the first MRB LCID the gNB-DU hands out, so it is correct for one multicast session on a
freshly started gNB and wrong if anything else took an MRB LCID first. If the UE reports no MRB,
check what the DU actually allocated in `run/logs/gnb.log` and set `MCAST_MRB_LCID` to match.
`t-Reassembly` has no clause-mandated default for a multicast MRB, so it is an operator choice,
stated here rather than assumed, and must be one of RLC-Config's own enumeration values.

### Why `restrictedFlag` is true

`06-provision-multicast-service.sh` sets `restrictedFlag: true`. TS 29.580 V18.8.0 table
6.2.6.2.3-1, row `restrictedFlag`: *"Represents an indication that this MBS Distribution Session is
not open to any UE, i.e. restricted to a set of UEs according to their MBS related subscription
information."* That is exactly this demo's case: the join is authorized from the subscriber's own
MBS subscription data. Setting it false would ask the network to admit any UE and make the
subscription data the demo provisions irrelevant. The attribute is applicable only to a MULTICAST
service, and the MBSF rejects it on a BROADCAST one, which is why it appears in this demo's
provisioning script and not the Broadcast demo's.

### The subscriber

Unlike Broadcast, Multicast needs a subscription: the SMF authorizes the join against MBS
subscription data the UDM serves from the UDR. `01-start-core-nfs.sh` adds `mbs_allowed` and
`mbs_allowed_session_id` to the subscriber idempotently, and fails with instructions if that
subscriber does not exist. It does **not** create the subscriber: that is the one the UE attaches
with (`MCAST_UE_IMSI`, default `001011234567892`), the same one the Broadcast demo relies on, and
its K/OPc must match what `04-start-ran.sh` writes into the UE config. Create it with the open5gs
WebUI or `open5gs-dbctl` first.

### The two joins, which are not the same thing

Two things in this demo are called a join and they are at different layers. Do not confuse them
when reading logs:

- the **NAS-level join** is the UE joining the Multicast MBS Session in the 5GC. Here it is fired
  by the SMF's test-only bridge at PDU Session Establishment, standing in for TS 23.247 clause
  7.2.1.3 step 1, which no UE in this project can send. It happens during `04-start-ran.sh`.
- the **application-level join** is the MBS Client starting FLUTE reception on the announced
  session, at the end of `06-provision-multicast-service.sh`. It is the same call the Broadcast
  demo makes and has nothing to do with the 5GC.

## What is real and what is not

Two clearly-labelled test-only bridges are in the path, and nothing else about this demo is
substituted:

| Bridge | Where | Stands in for |
|---|---|---|
| `smf.test_only_mbs_join` | open5gs SMF | TS 23.247 clause 7.2.1.3 step 1, the UE-originated NAS multicast join |
| `test_only_multicast_g_rnti` / `_mrb_lcid` | srsRAN gNB CU-CP and DU | The F1AP fields TS 38.401/38.473 never defined for conveying a DU-allocated G-RNTI and MRB LCID to the CU-CP |

Both are default-off in their own components, config-driven, and prefixed `test_only_` so they
cannot be mistaken for standardised behaviour. Every step downstream of each substitution is real,
standards-compliant code. Neither may be used outside test and development.

## Prerequisites

Identical to the Broadcast demo's, plus the branch requirements in the second section above and
`mongosh` (used to grant the subscriber its MBS subscription data). See
`../mbs-broadcast-demo/README.md` for the full list: passwordless or cached `sudo`, built binaries
for every component in `env.sh`, `node`/`npm`, `python3`, `curl`, a running `mongod`, `ffmpeg`, and
`rt-mbs-client`'s `rt-libflute` submodule.

## Layout

Every script not listed as changed below is a copy of the Broadcast demo's, unmodified, so the
parts that must behave identically do. The changed ones are:

| File | What is Multicast about it |
|---|---|
| `env.sh` | An `MBS Multicast` section at the end: the TMGI, the subscriber IMSI and the service identity |
| `01-start-core-nfs.sh` | Grants the subscriber MBS subscription data; adds `test_only_mbs_join` to the SMF config |
| `04-start-ran.sh` | Adds the gNB's `test_only_mbs` G-RNTI and MRB bridge configuration |
| `06-provision-multicast-service.sh` | Provisions `servType: MULTICAST` with an AF-chosen TMGI and `restrictedFlag` |
| `start-all.sh` | Calls the multicast provisioning script; no RAN-free path |
| `README.md` | This file |
