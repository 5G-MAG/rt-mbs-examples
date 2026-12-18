# MBS Rel-18 tests: what is new in core, gNB and UE, and how to try it

Guide to the 5G MBS work of the `5mbs-development-jsr` branches of `open5gs`, `ocudu` and `srsRAN_4G_mbs`, with a small
lab and one test per function. The lab runs the 5G core, the gNB and the UE in one machine over ZMQ, without root and
without radio hardware, and can use two USRPs instead.

It complements the [Broadcast demo](../mbs-broadcast-demo/README.md) and the Multicast demo of the
`feature/mbs-multicast` branch, which show the whole service chain (MBSF, MBSTF, client and player). Here the sessions
are created directly in the MB-SMF and the data enter through the ingress tunnel of the MB-UPF, so that each test
exercises one function of the 5GC, the gNB and the UE.

## Components

| Component | Repository and branch | Release | Tested commit |
|---|---|---|---|
| 5G core | `open5gs`, `5mbs-development-jsr` | 19 | `32dc69b6e` |
| gNB | `ocudu`, `5mbs-development-jsr` | 18 | `49ca1d9d13` |
| UE | `srsRAN_4G_mbs`, `5mbs-development-jsr` | 18 | `affc64f2f` |

Use the three together: the gNB now gives the UE its multicast configuration and the UE joins with NAS, so the
`test_only_mbs_join` and G-RNTI bridges of earlier demos are not needed.

## Quick start

1. Build the components, with the dependencies that each repository lists:

   ```bash
   (cd open5gs && meson setup build && ninja -C build)
   (cd ocudu && cmake -S . -B build -DENABLE_ZEROMQ=ON && cmake --build build --target gnb)
   (cd srsRAN_4G_mbs && cmake -S . -B build && cmake --build build --target srsue srsran_rf_zmq)
   ```

   To use USRPs, build the gNB with `-DENABLE_UHD=ON` too. The lab also needs `mongod`, `mongosh`, `curl` with HTTP/2,
   `python3`, `ping`, `iproute2` and `util-linux`, and a kernel that lets a user create user namespaces.

2. Tell the lab where they are:

   ```bash
   cd rt-mbs-examples/scripts/mbs-rel18-tests
   cp local.env.example local.env     # and edit it
   ```

3. Run one test, or all of them:

   ```bash
   tests/multicast.sh
   ./run-all.sh
   ```

Expect every check to pass. Each one prints `PASS` or `FAIL`, and the test ends with the directory of its logs and captures (NGAP, F1AP, E1AP, MAC
and NAS). `N=2000 tests/broadcast.sh` changes the number of datagrams of each step (500).

The subscriber, its keys (all zeros) and the PLMN 999/70 are test values, kept in a database of the lab.

## Tests

| Test | What it shows | gNB option |
|---|---|---|
| `tests/broadcast.sh` | Broadcast session: MCCH, MTCH and release | none |
| `tests/multicast.sh` | NAS join, delivery, deactivation, activation and NAS leave | none |
| `tests/multicast-harq.sh 4_1` | The UE acknowledges the multicast PDSCH on the PUCCH | `conf/gnb-harq.yaml` |
| `tests/multicast-harq.sh 4_2` | The same with DCI format 4_2, which enables the HARQ-ACK per PDSCH | `conf/gnb-harq-dci42.yaml` |
| `tests/multicast-ptp.sh` | The gNB delivers the session by the PTP leg of the UE | `conf/gnb-ptp.yaml` |
| `tests/multicast-late-join.sh` | A UE joins while the session transmits and loses nothing from its first datagram on | `conf/gnb-harq.yaml` |
| `tests/multicast-inactive.sh` | Group paging of a UE in RRC_INACTIVE when the session is activated | `conf/gnb-inactive.yaml` |
| `tests/multicast-release.sh session` | Implicit leave when the network releases the PDU session | `conf/gnb-harq.yaml` |
| `tests/multicast-release.sh deregistration` | Implicit leave when the network deregisters the UE | `conf/gnb-harq.yaml` |

In every multicast test the MB-SMF creates the session with a TMGI that it allocated, and the subscription data of the
UE allow it to join that TMGI.

## What is new

### 5G core (`open5gs`)

| Function | How to use it |
|---|---|
| Deactivation and activation of a multicast session, with group reachability for the UEs in CM-IDLE | `PATCH` of `activityStatus` in the MB-SMF; `tests/multicast.sh` |
| QoS of MBS sessions: ARP, GBR information to the NG-RAN, and MFBR and Session-AMBR enforced by the MB-UPF | `mbsServInfo` of the session; `upf.qer_averaging_window` |
| Joins and leaves with NAS, by TMGI or by SSM | Always on; the subscription data of the UE decide |
| Update of the MBS service area, sent to the NG-RAN and to the joined UEs | `PATCH` of `mbsServiceArea` in the MB-SMF |
| Validity time of the allocated TMGIs | `smf.mbsTmgiValidity`, in seconds |
| Core Network Assistance Information for RRC_INACTIVE | Always on; `tests/multicast-inactive.sh` |

### gNB (`ocudu`)

| Function | How to use it (section `mbs`, unless it says otherwise) |
|---|---|
| The DU allocates the G-RNTI, the multicast CFR and the MRB bearers, and configures the UE when it joins | Always on |
| MCS of a multicast session from the CSI of its UEs | Always on; broadcast uses `fixed_mcs_index` |
| HARQ-ACK of multicast, with retransmissions by G-RNTI or C-RNTI | `multicast_harq_feedback` |
| DCI format 4_2, with the HARQ-ACK enabled per PDSCH | `multicast_size_dci_4_2`, `multicast_harq_dci_enabler`, `multicast_dci_enabler_*` |
| PTM and PTP legs of each multicast MRB, chosen per UE | `ptp_leg_policy`, `ptp_leg_*` |
| MBS and unicast scheduled together by their QoS, and protection of broadcast for a UE that prioritises MBS | Scheduler policy of the slice; `rrc.mbs_priority` in the UE |
| Multicast kept through RRC_INACTIVE, reestablishment and handover | `cu_cp.enable_rrc_inactive` |
| Implicit leave when the UE is released, and release of the session with its last UE | Always on; `tests/multicast-release.sh` |

### UE (`srsRAN_4G_mbs`)

| Function | How to use it |
|---|---|
| NAS join and leave of multicast sessions | `--nas.test_mbs_join_tmgi=<service ID>:<MCC+MNC>`, `--nas.test_mbs_join_delay_ms`, `--nas.test_mbs_leave_delay_ms` |
| DCI formats 4_1 and 4_2, the multicast CFR and `pdsch-ConfigMulticast` | Configured by the gNB |
| HARQ-ACK of multicast, and the PTP leg | Configured by the gNB |
| RRC_INACTIVE, and resume on group paging | `--rrc.nr_inactive_state=true` |
| MBS Interest Indication with `mbs-Priority` | `--rrc.mbs_priority=true` |

The `nas.test_*` options are test triggers: they take the place of the application that asks the UE to join. The
messages that follow are the standard ones.

## Using the lab by hand

```bash
./lab.sh up gnb-harq.yaml        # core and gNB, with one or more overlays of conf/ or your own YAML files
./lab.sh ue --rrc.mbs_priority=true
./lab.sh status
./lab.sh ns ue ip addr           # run a command in the namespace of the UE; also "gnb", or the core by default
./lab.sh down
```

The logs and captures are in `$RUN_ROOT/current` (`/tmp/mbs-rel18-tests` by default). Stop the lab before starting
another one or one of the demos.

Over ZMQ the slots of the gNB advance only while the UE is running, so a broadcast session created before the UE starts
can fail to be set up in the gNB.

## Over the air with two USRPs

Set the `*_USRP_*` values of `local.env` and run any test with `RADIO=usrp`:

```bash
RADIO=usrp tests/multicast.sh
```

- The cell is 10 MHz wide in band 3 at 15 kHz SCS (`conf/gnb-usrp.yaml`). The radio settings are the ones used with an
  N310 for the gNB and a B210 for the UE in earlier runs. With these scripts, only the start of the gNB with the N310 has
  been tried; the nine tests were run over ZMQ.
- Connect them with cables and attenuators (40 dB in each direction), or use a shielded box: band 3 is licensed
  spectrum.
- A network USRP needs its interface (`GNB_USRP_IF`) in the namespace of the gNB. The lab prints the `sudo` command and
  waits for it.
- Use a fast machine with nothing else running: late samples show as `Late` or `Underflow` in `log/gnb.stdout`, or as a
  lost cell in the UE.

## Known limitations

- One UE: the scripts start a single UE, so they do not show a group with UEs in different conditions.
- One cell per DU for each MBS session; broadcast in several DUs with location dependent areas is not supported.
- Multicast reception in RRC_INACTIVE (Rel-18 `inactivePTM-Config` and multicast MCCH) is not implemented: the UE
  resumes to receive.
- Not implemented: NACK-only feedback, the type-1 HARQ-ACK codebook, DRX for multicast PTM, RLC AM in the PTP leg, and
  resource allocation type 0 in DCI format 4_2.
- Multicast sessions follow the UE on N2 handover but not on Xn handover.
- 5GC Individual MBS traffic delivery and MBS policy control by the PCF (Npcf_MBSPolicyControl) are not implemented.
- `tests/multicast-release.sh session`: the SMF releases the PDU session in the gNB but does not send the PDU Session
  Release Command to the UE. Because of it the AMF does not acknowledge the NG Reset of the gNB, which then takes about
  5 s to stop.
