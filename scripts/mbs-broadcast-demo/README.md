# Tutorial: the whole MBS Broadcast stack

Runs the full 5G MBS Broadcast reference stack from a cold start: network namespace, 5G core,
MBSF/MBSTF, a media server, a gNB and UE pair (ZMQ RF loopback, no SDR hardware needed),
rt-mbs-client, and both web portals.

For the service layer on its own, how an MBS User Service and its Ingest Session are defined and
what the operating mode changes, see `rt-mbs-examples/templates/README.md`, the MBS User Services
tutorial. **Its own RAN-free walkthrough is no longer supported** -- see the note at the top of
that file for why -- so reproduce its steps against a `./start-all.sh` run instead.

## Which script

| Script | What it does | When |
|---|---|---|
| `./start-all.sh` | Everything, gNB and UE included, and provisions a demo service | The full end-to-end |
| `UE_PRE_CONFIGURATION=1 ./start-all.sh` | The same, but the client finds the Service Announcement through the TS 24.575 pre-configuration object instead of a fixed config block | Showing the specified bootstrap |

`./start-all.sh` resets anything already running first, so it is safe to run twice. `./stop-all.sh`
stops everything, the encoder included. `./status.sh` shows what is up.

A RAN-free bring-up (`start-bypass-live.sh`/`start-systems.sh`, gNB and UE skipped, MBSTF sending
straight to loopback) used to exist alongside this. It no longer works: the MBSTF now delivers
content over the MB-UPF's own GTP-U ingress tunnel rather than plain loopback multicast, and that
tunnel has no receiving end without a real gNB/UPF. The scripts were removed rather than left in
place doing nothing -- if you need to test without radio hardware, `./start-all.sh`'s own gNB/UE
pair already runs over a ZMQ software radio loopback, so no RF hardware is needed either way.

### What "it worked" looks like

After `./start-all.sh` returns, give it a minute and check the logs under `run/logs/`. These are the
numbers from a healthy run; the exact counts grow with how long it has been up. The gNB writes its log to
`gnb.log`; what it prints on its standard output and error (start-up warnings, an assertion or sanitizer
message) is in `gnb_console.log`.

| Check | Where | Healthy |
|---|---|---|
| The UE is receiving MCCH | `grep -c 'MCCH received' run/logs/ue_bcast.log` | grows steadily, 2 sessions advertised |
| Broadcast radio bearers wired | `grep -oE 'MRB[0-9]+' run/logs/ue_bcast.log \| sort -u` | two MRBs |
| Transport blocks decoding | `grep -ci 'crc=OK' run/logs/ue_bcast.log` | thousands, and growing |
| Objects reaching the client | `grep -c completed run/logs/rt-mbs-client.log` | grows with the carousel |
| Ingest is healthy | `grep -ciE 'fetch fail\|Not refetching' run/logs/mbstf.log` | `0` |
| The gNB is not starved | `grep -c 'No space in PDCCH' run/logs/gnb.log` | `0`, or a couple at UE attach |

Then open the player at <http://localhost:3050/>.

If the UE never attaches, that is usually machine load rather than a fault: the ZMQ virtual radio
misses its deadlines when the box is busy. `UE_TUN_WAIT_SECS` (default 180) is how long the scripts
wait for the UE's PDU session before giving up.

This is **Broadcast only**. Multicast needs a different gNB/UE test-harness configuration
(dedicated-RRC `test_only_multicast_g_rnti`/`test_only_multicast_mrb_lcid`, not the plain
NGAP Broadcast Session Setup path these scripts drive) and is not covered here.

### Checking the whole chain

`tests/test-e2e-chain.sh` drives the demo the way an Application Provider does and checks what every hop logged: the
provider (`rt-mbs-application-provider`), the MBSF and MBSTF, the MB-SMF, AMF and MB-UPF, the gNB, the UE, the client and
the player. It needs the demo up (`./demo up`) and uses a throwaway MBS User Service of its own, so the demo's service is
not touched; it does restart the gNB, the UE, the client and the AMF while it runs.

```bash
PLAYWRIGHT_MODULE=/path/to/node_modules/playwright ./scripts/mbs-broadcast-demo/tests/test-e2e-chain.sh
```

| Scenario | What it checks |
|---|---|
| 1. create | Ingest Session created at the provider, followed to the MB-SMF, AMF, MB-UPF, gNB (E1AP and F1AP) and the UE's MBS channel |
| restore, gNB | the gNB restarts with the session active: the AMF sets it up again and the UE has the channel again |
| restore, AMF | the AMF restarts with the session active: the MB-SMF creates the context again, the gNB sets the session up again |
| 2. state change | deactivate and activate the distribution session (Nmb10) |
| 3. release | the teardown reaches the AMF, the MB-UPF, the gNB's DU and the UE |
| 4, 5. create and release again | the chain sets up and tears down a second time |
| 6. refused request | a request the chain cannot serve is refused and reaches no hop |
| 7. player | the demo's own service still plays; needs `PLAYWRIGHT_MODULE` (a Playwright install with Chrome, because Playwright's own Chromium has no H.264) |

It prints `PASS` or `FAIL` per check and `passed N, failed M` at the end. `E2E_RESTART=0` leaves out the gNB restart,
`E2E_RESTART_AMF=0` the AMF restart, `E2E_WAIT` (default 20 s) is how long each check waits for a log line. The full set is
50 checks.

Run it on a machine that is not busy. The demo starts one live encoder per channel in `channels.json`; with all four
channels running on a laptop the load can starve the 5G core: the MBSTF then misses an NRF heartbeat, is de-registered,
and every release fails with "No MBSTF was found in the network". Point `CHANNELS_FILE` at a copy of `channels.json` with
the first channel only (`CHANNELS_FILE=/path/to/one-channel.json ./demo up`) when that happens.

With a second AMF of the AMF set, `AMF2=1 AMF2_START=late` for `./demo up` and for the test (51 checks): the demo starts with
the first AMF only, the test starts the second one after the sessions exist, restarts the first, and checks that the
MB-SMF creates the contexts again in the second AMF, that the gNB follows the session to it (TS 23.527 clause 8.3.2.4) and
that the video plays. The second AMF has its own address (`AMF2_NGAP_ADDR`, 10.99.1.1) on NGAP port 38412; the gNB attaches
to it with `mbs_only: true` (MBS signalling only, no UE is routed to it). The test then reads the logs of both AMFs.
`AMF2=1` alone starts both AMFs together; the discovery decides which one a new context goes to.

The MB-SMF asks an AMF again for a broadcast context that could not be created after `smf.mbsContextRetryDelay` seconds
(set to 2 in the generated `smf.yaml`; the specification gives no time, so the operator sets it).

Environment for more detail in the logs: `GNB_BCAST_LOG=true` turns on the gNB's broadcast log, which the checks for the
gNB read; `UE_LOG_LEVEL` (default `info`) sets the UE's log level, and the UE's MBS channel checks need `info` or a more verbose level.

## Prerequisites

These scripts **run** a deployment; they build nothing. Everything below has to exist before
`./demo up` will get anywhere, and `./demo doctor` checks each one and names what is missing.

### 1. System packages

You need **GCC 14 or later**, which comes from the MBSF and MBSTF: both set `cpp_std=gnu++20` in
their `meson.build`. Check with `gcc --version` rather than going by release number, because a
distribution's default is often older than its newest available compiler. If yours is older, install
a newer one alongside it and point the builds at it:

```bash
sudo apt install g++-14            # or g++-15
CC=gcc-14 CXX=g++-14 <the build command for each component>
```

The UE is not the constraint: `srsRAN_4G_mbs` is verified to build on GCC 13, 14 and
15. Then:

```bash
sudo apt install git ninja-build build-essential meson cmake pkg-config \
  flex bison libsctp-dev libgnutls28-dev libgcrypt-dev libssl-dev libidn11-dev \
  libmongoc-dev libbson-dev libyaml-dev libnghttp2-dev libmicrohttpd-dev \
  libcurl4-gnutls-dev libtins-dev libtalloc-dev libpcre2-dev uuid-dev \
  libcpprest-dev libfftw3-dev libmbedtls-dev libboost-program-options-dev \
  libconfig++-dev libzmq3-dev libspdlog-dev libtinyxml2-dev libgmime-3.0-dev \
  libyaml-cpp-dev libgtest-dev libglibmm-2.4-dev \
  default-jdk curl wget jq util-linux-extra socat iproute2 ffmpeg python3
```

`libspdlog-dev`, `libtinyxml2-dev` and `libgmime-3.0-dev` are the MBS Client's, which asks for them
by name in its `CMakeLists.txt` and fails at configure time without them. `libyaml-cpp-dev` is the
gNB's, and is not the same package as `libyaml-dev` above: that one is the C library, which open5gs
uses, while the gNB (`ocudu`) needs the C++ one. `libglibmm-2.4-dev` is required by the MBSTF's
`libmpdpp` subproject, which asks for `glibmm-2.4` by name; note the 2.4, not the newer 2.68 the
archive also carries.

`libcpprest-dev` (with `libssl-dev`, already above) is for `srsRAN_4G_mbs`, whose `srsue` carries the radio status
API this demo's dashboard reads; it is built by default and fails to link without them. The MBS
Client needs it too. The
`libfftw3-dev`, `libmbedtls-dev`, `libboost-program-options-dev`, `libconfig++-dev` and
`libzmq3-dev` packages are the two srsRAN builds' own, `libzmq3-dev` in particular because both
the gNB and the UE run over the ZeroMQ software radio here rather than real hardware.

**Ubuntu 24.04 needs a newer meson than it packages.** `rt-mbs-function` and
`rt-mbs-transport-function` both declare `meson_version : '>= 1.4.0'`, and 24.04's archive has 1.3.2,
so both fail at configure with `Meson version is 1.3.2 but project requires >= 1.4.0`. Install a
current one alongside the distribution's:

```bash
sudo apt install pipx && pipx install meson     # or: pip install --user meson
```

Ubuntu 26.04 packages 1.10.1 and needs none of this.

You also need **Node.js 18 or later** (`node --version`), installed with `nodejs npm`. Ubuntu 26.04
ships v22, which is new enough; on an older distribution whose package is not, use
[NodeSource](https://github.com/nodesource/distributions) or [nvm](https://github.com/nvm-sh/nvm).

**MongoDB** is needed separately: the NRF and UDR store their state in it. Ubuntu's own
`mongodb` package is not what Open5GS expects; install from
[MongoDB's repository](https://www.mongodb.com/docs/manual/administration/install-on-linux/),
which provides `mongod` via `mongodb-org-server` and the `mongosh` shell via `mongodb-mongosh`.
Both are needed: `mongod` to hold the state, `mongosh` because the demo provisions the UE's
subscriber through it. The scripts start `mongod` if it is installed but inactive, and fail with a
clear message if either is absent.

The UE's subscriber is provisioned automatically, in `01-start-core-nfs.sh`, using Open5GS's own
`misc/db/open5gs-dbctl`. There is no manual database step. It is idempotent, so an existing row is
left untouched and re-running the demo never disturbs a database you have already populated. The
identity comes from `UE_IMSI`, `UE_KEY` and `UE_OPC` in `env.sh`, which are the same three values
written into the generated `ue_bcast.conf`, so the USIM and the database cannot drift apart.

The subscriber is provisioned with the S-NSSAI this deployment serves, `UE_SLICE_SST` and
`UE_SLICE_SD` in `env.sh`, both `1`, matching the AMF, SMF, NSSF and gNB configurations the scripts
generate. That is checked rather than assumed: a row carrying the right IMSI but a different slice,
or no `sd` at all, is removed and rewritten. It has to be, because `open5gs-dbctl add` without a
slice argument produces exactly that row, and a subscriber whose S-NSSAI does not match is
authenticated and then rejected with `No Allowed-NSSAI` (5GMM cause #62), which reads as a slicing
misconfiguration rather than a provisioning one.

`sudo` is required, for network-namespace management and the UPF's TUN device. You do **not** need
passwordless sudo: each entry point calls `sudo -v` once at the start and prompts there if it has
to, so that the many privileged calls that follow can use `sudo -n` and no component start stalls
on a password prompt hidden behind tmux. If you already have a cached timestamp, or sudo is
passwordless, nothing is asked. Running non-interactively with no cached timestamp fails
immediately with a message saying to run `sudo -v` first, rather than part-way through.

### Checking the build the way someone else will see it

`scripts/check-build-from-clean.sh` clones every component fresh and builds it in a stock container
with only the packages listed above, so the answer to "can anyone else build this" does not depend on
what happens to be installed on the machine asking.

```bash
./scripts/check-build-from-clean.sh --quick      # skips the two srsRAN builds, ~15 min
./scripts/check-build-from-clean.sh              # everything, ~45 min
```

It takes the package list out of this README rather than restating it, so a package added above is
picked up with no edit. Cloning happens outside the container, so a private-repo permission failure
cannot be mistaken for a missing dependency.

Worth running before telling anyone the stack builds. A local rebuild cannot find an incomplete
package list, and the list above grew from 38 entries to 43 the first time this was run.

### 2. The components

Clone and build each of these. They are independent repositories with their own READMEs; the
build command is repeated here only so you can see the whole job at once.

| Component | Repository | Build |
|---|---|---|
| 5G Core (MB-SMF, MB-UPF, AMF, NRF, …) | `open5gs` | `meson setup build && ninja -C build` |
| MBSF | `rt-mbs-function` | `git submodule update --init --recursive && meson subprojects update && meson setup build && ninja -C build` |
| MBSTF | `rt-mbs-transport-function` | `git submodule update --init --recursive && meson subprojects update && meson setup build && ninja -C build` |
| MBS Client | `rt-mbs-client` | `git submodule update --init --recursive && mkdir -p build && cd build && cmake -GNinja .. && ninja` |
| MBS-Aware Application | `rt-mbs-application` | `npm install` |
| Application Provider | `rt-mbs-application-provider` | `npm install` |
| Media Origin (optional) | `rt-media-origin` | `npm install` |
| gNB | `ocudu` | `cmake -S . -B build -DENABLE_ZEROMQ=ON && cmake --build build -j$(nproc)` |
| UE | `srsRAN_4G_mbs` | `cmake -S . -B build && cmake --build build -j$(nproc)` |

`rt-media-origin` is optional. By default `03-start-media-server.sh` serves the content with this
repository's own `express-mock-media-server`; set `MEDIA_ORIGIN_BACKEND=rt-media-origin` (`env.sh`, or on
the command line) to serve it with `rt-media-origin` instead. Both serve `express-mock-media-server/public/`
the same way at the same address, so nothing else in this demo needs to know which one is running.

The `git submodule update` and `meson subprojects update` steps on the three components that carry
dependencies of their own are there so a rebuild is correct after changing branches, without anyone
having to remember a cleanup step.

They are needed because **meson does not update a subproject directory that already exists**: an
existing checkout silently wins over the `.wrap` file. So a tree built once on one branch keeps that
subproject when you switch, the `.wrap` is ignored, and the build then fails with errors that read as
though the component itself is broken. A real example: `rt-5gc-service-consumers` on one branch uses
`red_mbs_service_area` and `UpdateRspData`, which exist only in the open5gs revision its sibling wrap
names, so a stale `subprojects/open5gs` produces `has no member named 'red_mbs_service_area'` from
code that is perfectly consistent with the wrap it was meant to build against. Git submodules go stale
across a branch switch in the same way.

`meson subprojects update` checks each subproject out at the revision its wrap names. It is a no-op on
a fresh clone, reporting `Not used.` before `meson setup` clones them itself, so the same command is
correct whether you are building for the first time or the tenth. If you have local changes inside a
subproject it stashes them rather than discarding them, recoverable with `git stash pop` in that
directory; `--reset` would throw them away, which is why it is not used here.

`ENABLE_ZEROMQ=ON` on the gNB is what lets it use the `device_driver: zmq` in this demo's
`gnb.yaml`. It is the default in `ocudu` and in `srsRAN_4G_mbs`; the flag is spelled out so that the
command stays correct if the default changes, and the ZeroMQ radio is compiled only when it is on, so
having `libzmq3-dev` installed does not cover it.

`srsRAN_4G_mbs`'s own README covers its two extra dependencies, cpprestsdk and OpenSSL, in more
detail.

Clone each at its release branch: `5mbs` on `open5gs`, `ocudu` and `srsRAN_4G_mbs`, whose `main` tracks upstream, and `main`, the default, on the others. They carry the Release 19 work once it is merged; until then, section 5 says how to run the branches that hold it. The radio side, `ocudu`, stays on Release 18 (the one part of the chain that is not Release 19). **Where you put them matters**: the scripts expect open5gs and
the two srsRAN forks directly under one root, and the six MBS components one level deeper in
`rt-mbs/`. Cloning them all side by side gives a layout the defaults do not describe, so from a
machine with nothing on it:

```bash
mkdir -p ~/Repos/rt-mbs

cd ~/Repos
git clone -b 5mbs https://github.com/5G-MAG/open5gs.git
git clone -b 5mbs https://github.com/5G-MAG/ocudu.git
git clone -b 5mbs https://github.com/5G-MAG/srsRAN_4G_mbs.git
git clone https://github.com/5G-MAG/rt-media-origin.git   # only for MEDIA_ORIGIN_BACKEND=rt-media-origin

cd ~/Repos/rt-mbs
git clone --recurse-submodules https://github.com/5G-MAG/rt-mbs-function.git
git clone --recurse-submodules https://github.com/5G-MAG/rt-mbs-transport-function.git
git clone --recurse-submodules https://github.com/5G-MAG/rt-mbs-client.git
git clone https://github.com/5G-MAG/rt-mbs-application.git
git clone https://github.com/5G-MAG/rt-mbs-application-provider.git
git clone https://github.com/5G-MAG/rt-mbs-examples.git
```

That produces exactly the tree in section 3, so no variable needs setting. Only the three repositories
shown with `--recurse-submodules` have any: MBSF, MBSTF and the MBS Client. If you already cloned one
of those without it, run `git submodule update --init --recursive` in it before building.

**The `-b 5mbs` is not optional.** `open5gs`, `ocudu` and `srsRAN_4G_mbs` are forks whose `main` tracks upstream and carries no MBS work: the
Release 19 broadcast chain runs on `5mbs` in `open5gs` (Open5GS 2.8, with the AMF, MB-SMF and MB-UPF fixes the end-to-end check below
depends on), in `ocudu` and in `srsRAN_4G_mbs`, so a plain `git clone` produces a gNB that builds and then cannot do MBS. Section 6 lists the
exact branches and commits that were tested together.

**Several of these repositories are private.** If a clone fails with a 404 rather than a permission
message, that is what it means: GitHub reports a repository you cannot see as absent, not as
forbidden. It is not a wrong URL. You need an account with access to the 5G-MAG organisation and
either an SSH key, in which case use the `git@github.com:5G-MAG/<repo>.git` form, or a credential
helper holding a token with `repo` scope.

Put them somewhere else if you prefer, and set `REPOS_ROOT`, or the individual variables, as section 3
describes.

The two Node components also need their configuration in place: `cp .env.example .env` in each,
and set `AUTH_TOKEN` in the provider's, which refuses to start without one. `05-start-client-and-app.sh`
writes both `.env` files itself when it runs, so for the demo alone `npm install` is enough.

### 3. Telling the scripts where everything is

The defaults assume the repositories are checked out under `$HOME/Repos`, with the MBS ones
grouped in a `rt-mbs/` sub-directory and the rest beside it. That grouping is the one part of the
layout that is not obvious, so the whole expected tree is below. It is one machine's habit, not a
requirement: every path here has a variable that moves it.

```
$HOME/Repos/                                REPOS_ROOT
├── open5gs/                                OPEN5GS_DIR
├── rt-media-origin/                        MEDIA_ORIGIN_DIR  (MEDIA_ORIGIN_BACKEND=rt-media-origin only)
├── ocudu/                                  GNB_DIR      (RAN_ROOT, defaults to REPOS_ROOT)
│   └── build/apps/gnb/gnb                  GNB_BIN
├── srsRAN_4G_mbs/                          UE_DIR
│   └── build/srsue/src/srsue               UE_BIN
└── rt-mbs/                                 RTMBS_ROOT   (note the extra level)
    ├── rt-mbs-function/                    MBSF_DIR
    ├── rt-mbs-transport-function/          MBSTF_DIR
    ├── rt-mbs-client/                      CLIENT_DIR
    │   └── build/mbs-client                CLIENT_BIN
    ├── rt-mbs-application/                 APP_DIR
    ├── rt-mbs-application-provider/        PROVIDER_DIR
    └── rt-mbs-examples/                    this repository
        └── express-mock-media-server/      MEDIA_DIR
```

`./demo doctor` checks those directories (`rt-media-origin` only when it is the selected backend) and three binaries. The other components are
run from inside their own checkouts, so they need no separate binary path.

Content lives outside this tree and is covered in section 4: `$MWC_CONTENT_ROOT/$DEMO_STREAM`
(required) and `$CONTENT_ROOT` (optional), both defaulting under `$HOME/MWC_TV_RADIO`.

If yours are elsewhere:

```bash
cp local.env.example local.env     # in this directory; it is gitignored
```

and set what differs. `REPOS_ROOT` alone is enough when they are grouped; individual variables
(`MBSF_DIR`, `GNB_BIN`, and so on) cover a component that sits somewhere the roots do not
explain. Environment variables work too, and win over `local.env`:

```bash
REPOS_ROOT=/srv/code ./demo up
```

`./demo doctor` lists every checkout and binary it cannot find, and names the variable that moves
each one, so a wrong layout is caught before anything starts.

An MBSTF built against the Release 19 uplift of Open5GS (Open5GS 2.8) reads the SBI part of its
configuration as the other network functions do (`mbstf.sbi.server` and `mbstf.sbi.client.nrf`),
not as the earlier builds do. Start the demo with `MBSTF_CONFIG_FORM=uplift` for that build; the
default, `legacy`, is the form of the earlier ones. Choosing the wrong one makes the MBSTF stop at
start-up while it reads its configuration.

A Broadcast MBS session can carry an MBS Frequency Selection Area identifier (`mbsFSAId` in the Application Provider), and the
gNB sets such a session up only in a cell that broadcasts that identifier. The demo cell broadcasts none, so such a session is
refused (the gNB log says which identifiers the session and the cells have). Start the demo with `MBS_INTRA_FSAI=<number>` (for
example `MBS_INTRA_FSAI=7`, which a session with `mbsFSAId` `000007` then matches) to have the cell broadcast it in SIB21; that
schedules a third SI message, so the SI periods become 64 frames instead of 32.

The MCCH and the MTCH are sent in CORESET#0 unless SIB20 gives them a common frequency resource (CFR).
TS 38.331 V18.10.0 clause 6.3.2, cfr-ConfigMCCH-MTCH-r17: "If the field is absent, the CFR for broadcast or multicast has the same location and size as CORESET#0."
The demo cell signals none. Start the demo with `MBS_CFR_SAME_AS_SIB1=true` to signal
`sameAsSib1ConfiguredLocationAndBW`, which makes the CFR the initial DL BWP of SIB1 (the 52 PRBs of the 10 MHz cell, where
CORESET#0 has 48), or with `MBS_CFR_LOCATION_AND_BW=<RIV>` to signal `locationAndBandwidth` (an integer from 0 to 37949). Set
only one of them. The gNB refuses to start with a location that does not contain the initial DL BWP or that leaves the carrier.
Both need an `ocudu` gNB that has the CFR support, which its `feature/mbs-broadcast-rel19` branch has; a gNB built before it refuses the configuration.
`tests/test-cfr-config.sh` checks the two variables and the configuration the script writes.

The PACKET distribution method (Application Provider, `distrMethod` PACKET) delivers each datagram to the UE as an IP packet on
`tun_bcastue`, with the source address the MBSTF uses for the session (`BCAST_SSM_SOURCE`, a loopback address in this demo). Linux
discards multicast with a loopback source that arrives on another interface, so a UDP socket of an application in the UE namespace
receives nothing unless `route_localnet` is set on that interface. Start the demo with `UE_ROUTE_LOCALNET=1` to set it. The
client's FLUTE path does not need it, it reads the packets before that check, and the client discards the duplicate FLUTE packets
the setting makes it see.

`CLIENT_PACKET_FORWARD_PORT=<port>` makes the MBS Client forward the payload of each datagram of a Packet Distribution
Method session to `127.0.0.1:<port>` in the UE namespace (`mbstf_client.packet_forward_port` of the client's configuration).
It is off by default, and the client then receives and counts those datagrams and delivers them nowhere. No document
opened says how received packets reach the MBS-Aware Application, so this is an operator setting.

### 4. Content

**Nothing here is downloadable and nothing is assumed to be on the machine already.** The directory
name is historical, after the event the line-up was first shown at; it does not name a content pack you
are missing.

What matters is what `./demo up` does with it. `up` runs the numbered scripts in order, and content
enters at two different points: `03-start-media-server.sh` **requires** a DASH package and stops the
run without one, while the live encoders started later **do not** require anything and generate a test
pattern if their source is absent. So of the two things under this directory, only the first is a
prerequisite for `./demo up`.

**Required: a DASH package at `$MWC_CONTENT_ROOT/$DEMO_STREAM`**, which defaults to
`~/MWC_TV_RADIO/dash/tv_1`. `03-start-media-server.sh` copies it into the origin and builds the
carousel manifest from what it finds, so without it `./demo up` stops at that step with
`content not found: <path>`. Any MP4 will do as the input; the demo does not care what the picture
shows:

```bash
mkdir -p ~/MWC_TV_RADIO/dash/tv_1 && cd ~/MWC_TV_RADIO/dash/tv_1
ffmpeg -y -f lavfi -i testsrc2=size=1280x720:rate=25 \
       -f lavfi -i sine=frequency=440:sample_rate=48000 -t 30 \
       -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 50 -keyint_min 50 -sc_threshold 0 \
       -c:a aac -b:a 128k -shortest \
       -f dash -seg_duration 2 -use_template 1 -use_timeline 1 manifest.mpd
```

That produces `manifest.mpd`, `init-stream*.m4s` and `chunk-stream*.m4s`, which is the shape the media
server expects. Substitute `-i your-file.mp4` for the two `lavfi` inputs to use your own media.

**Optional: source clips at `$CONTENT_ROOT`**, which defaults to `~/MWC_TV_RADIO`, named `TV_1.mp4`,
`TV_2.mp4`, `TV_3.mp4` and `RADIO.mp4` after the `source` fields in `channels.json`. These feed the
looping live encoder, and **they are genuinely optional**: `live-encoder.sh` falls back to a generated
test pattern with a tone when the file is absent, logging `source: none at <path>, generating a test
pattern instead`. `./demo up` therefore starts and runs without them. Provide them only if you want specific content on
the live channels rather than a test pattern, or point `LIVE_SOURCE_MEDIA` at your own file. A radio
channel discards the video track either way.

To provide them anyway:

```bash
mkdir -p ~/MWC_TV_RADIO && cd ~/MWC_TV_RADIO
for f in TV_1 TV_2 TV_3 RADIO; do
  ffmpeg -y -f lavfi -i testsrc2=size=1280x720:rate=25 \
         -f lavfi -i sine=frequency=440:sample_rate=48000 \
         -t 60 -c:v libx264 -preset veryfast -pix_fmt yuv420p \
         -c:a aac -b:a 128k -shortest "$f.mp4"
done
```

`channels.json` is the line-up itself: four channels, all of them encoded and served by the
origin, and the `onAir` flag decides which are carried over the radio as their own MBS User
Service. One is on air here; `channels.json`'s own comment records why, and what happens if you
set a second.

Encoding four channels at once is the demo's heaviest steady-state cost. `DEMO_CHANNELS` limits
the run to the channel ids it names, space or comma separated, which is worth doing on a machine
where the UE struggles to attach:

```bash
DEMO_CHANNELS=mwc-tv-1 ./start-all.sh      # or: DEMO_CHANNELS=mwc-tv-1 ./demo up
```

### 5. Testing work that has not merged yet

Everything above describes the **Release 19** layout as it is once the work is merged: the release branches (`5mbs` on the forks, the default branch of the `rt-mbs-*` components).
Until then the work is on the `feature/mbs-broadcast-rel19` branches, `ocudu` included (it starts from the tip of `5mbs-development` and adds the CFR support); the release branches do not hold it yet. While a change is still
under review, the branch these instructions name may not be the branch under test, and the two will disagree.

To test unmerged work, check the relevant branch out in **every** repository that has it, not just the
one whose change you are interested in. The components are built against each other, so a mixture of
branches produces failures that read as defects in whichever component happens to compile first.

Taking the branches of section 6 as the example, since the same branch name does not exist in every repository:

```bash
for pair in open5gs:feature/mbs-broadcast-rel19 ocudu:feature/mbs-broadcast-rel19 srsRAN_4G_mbs:feature/mbs-broadcast-rel19 \
            rt-mbs/rt-mbs-function:feature/mbs-broadcast-rel19 rt-mbs/rt-mbs-transport-function:feature/mbs-broadcast-rel19 \
            rt-mbs/rt-mbs-client:feature/mbs-broadcast-rel19 rt-mbs/rt-mbs-application:feature/mbs-broadcast-rel19 \
            rt-mbs/rt-mbs-application-provider:feature/mbs-broadcast-rel19 \
            rt-mbs/rt-mbs-examples:feature/mbs-broadcast-rel19; do
    git -C ~/Repos/"${pair%%:*}" checkout "${pair#*:}" && git -C ~/Repos/"${pair%%:*}" pull || break
done
```

`rt-5gc-service-consumers` and `rt-common-shared` are not in that list because you do not clone them:
they arrive as a meson subproject and a git submodule respectively, and follow from the wraps once you
do the next step.

**Then rebuild, and do not skip the refresh.** Switching branches changes the `.wrap` files but not the
subproject directories already on disk, and meson will not touch a subproject directory that exists, so
the old revision silently stays. The build commands in section 2 already begin with
`git submodule update --init --recursive` and, for MBSF and MBSTF, `meson subprojects update`, which is
exactly why. Use them rather than calling `meson setup` directly:

```bash
cd ~/Repos/rt-mbs/rt-mbs-function && \
git submodule update --init --recursive && \
meson subprojects update && \
rm -rf build && meson setup build && ninja -C build
```

Every line is chained with `&&` on purpose. Pasted as separate lines, a shell can run some and not
others, and the failure is easy to miss: if `ninja` begins part-way through, at something like
`[4057/4342]` rather than near `[1/...]`, then `rm -rf build` did not take effect and the build will
reproduce whatever it failed on before.

Skipping it produces errors that look like a broken component and are not. A real example: MBSF with
`subprojects/open5gs` left on `5mbs`, while its wrap names a revision that has the attribute, fails with
`'OpenAPI_ext_mbs_session_t' has no member named 'red_mbs_service_area'`, from
`rt-5gc-service-consumers` code that is correct against the open5gs revision its wrap names.

**If that error survives the refresh, delete the subprojects instead.** `meson subprojects update`
only works on a subproject that is still a clean git checkout tracking its wrap. Where one has lost
that, it prints `Cannot update subproject with no wrap file`, warns that the subproject "could have
been left in conflict state", changes nothing, and the build fails exactly as before. Deleting the
wrap subprojects makes meson clone them again at the revision the wrap names, which does not depend on
the state they were in:

```bash
cd ~/Repos/rt-mbs/rt-mbs-function && \
git submodule update --init --recursive && \
rm -rf build subprojects/open5gs subprojects/rt-5gc-service-consumers && \
meson setup build && ninja -C build
```

Only the wrap subprojects are deleted. `subprojects/rt-common-shared` is a git submodule rather than a
wrap, so the first line is what handles it and it must not be removed. This costs a re-clone of
open5gs, which is why it is the fallback rather than the everyday command.


This section exists only while work is outstanding. When the branches merge it should be deleted, not
updated to name the next one.

### 6. What was tested together

The table below is the Release 19 line, the one this README describes. The Release 18 line it replaces follows it.

### The Release 19 line (tested 2026-11-30)

`scripts/mbs-broadcast-demo/tests/test-e2e-chain.sh` gave 50 of 50 on 2026-11-30 (Ubuntu 26.04.1 LTS, GCC 15.2, one machine, one AMF), the last check
playing the video in Chrome. The trees were fresh clones of the branches below, each built with the commands of section 2 (with the two differences listed
after the table) and started with `MBSTF_CONFIG_FORM=uplift ./demo up`. The MBSF and the MBSTF fetched `rt-5gc-service-consumers` and `rt-libflute` through their
wraps, at the commits in the table. The chain test was run once on these trees:

| Repository | Branch | Commit |
|---|---|---|
| open5gs | `feature/mbs-broadcast-rel19` | `7d4cdebecb` |
| rt-5gc-service-consumers (fetched by the MBSF wrap) | `feature/mbs-broadcast-rel19` | `4a89cf60e7` |
| rt-mbs-function | `feature/mbs-broadcast-rel19` | `5273315122` |
| rt-mbs-transport-function | `feature/mbs-broadcast-rel19` | `a055b1a48f` |
| rt-libflute (fetched by the MBSTF wrap, and recorded by the client's submodule) | `feature/mbs-broadcast-rel19` | `3e1860fa1c` |
| rt-mbs-client | `feature/mbs-broadcast-rel19` | `7e38ec9c65` |
| ocudu (gNB), Release 18 radio | `5mbs-development` | `6f048c3028` |
| srsRAN_4G_mbs (UE) | `feature/mbs-broadcast-rel19` | `76cbfcba63` |
| rt-mbs-application | `feature/mbs-broadcast-rel19` | `ac2dab189d` |
| rt-mbs-application-provider | `feature/mbs-broadcast-rel19` | `37f52fb564` |
| rt-mbs-examples | `feature/mbs-broadcast-rel19` | `ac65a568da` |

`6f048c3028` was the tip of `5mbs-development` then. The `feature/mbs-broadcast-rel19` branch of `ocudu` starts from it and is the gNB branch of this line from now on.

`./demo up` was run seven times on these trees: in the run above, once right after it, and then five times in a row, each followed by `./demo down` (with the two
commits that follow `ac65a568da` on this branch). Six of the seven brought the UE's PDU session up, in 53 to 60 seconds, and `./demo down` returned 0 in all five
of its runs with those commits. In the seventh, the one right after the run above, the UE did not answer the NAS Security Mode Command of its registration, and
`./demo up` gave up after 180 seconds waiting for the address of the PDU session. The cause was not found; `./demo down` and a new `./demo up` brought it up.

Two commands differ from the table in section 2 for this line:

- Build the UE with `cmake -S . -B build -DENABLE_SRSENB=OFF -DENABLE_SRSEPC=OFF && cmake --build build -j$(nproc)`. The demo needs only `srsue`; without
  the two flags the build also compiles `srsenb`, and GCC 15 stops on `-Werror=stringop-overflow` in the upstream file `srsenb/src/stack/upper/gtpu.cc`
  (the unmodified `release_26_10` tag fails the same way).
- Start the demo with `MBSTF_CONFIG_FORM=uplift ./demo up`: the Release 19 MBSTF reads its configuration in the form of Open5GS 2.8 (see section 3).

Geographical target service areas are not supported on this line: `extTgtServAreas` is for an untrusted AF over N33 only (TS 29.580 V19.6.0), and TS 23.247 V19.3.0
has the NEF/MBSF translate such an area to a TAI or cell list before the MB-SMF sees it, which the MBSF does not do (it has no cell locations); it forwards the areas to the MB-SMF
in `extMbsServiceArea`, which TS 29.571 V19.8.0 allows only over N33. The demo's Application Provider is a trusted AF and gives its target service area in `tgtServAreas`
(`taiList`, and `intendedServAreaList` for an NR NTN Intended Service Area), which is the supported way and the one the tests use.

The radio side of this line stays Release 18; the NR NTN Intended Service Area is carried through the core and NGAP and the gNB accepts it, but no SIB27 or
`mbs-SessionAreaList-r19` is broadcast.

### The Release 18 line (tested 2026-11-13)

The end-to-end check above gave 50 of 50 on one run (2026-11-13, Ubuntu 26.04.1 LTS, one machine, one AMF), on the trees these
commits hold. `rt-mbs-function` and `rt-mbs-transport-function` were run with the local `subprojects/*.wrap` edits that
point their `open5gs`, `rt-5gc-service-consumers` and `libflute` subprojects at the branches under test.

| Repository | Branch | Commit |
|---|---|---|
| open5gs | `5mbs-development` | `19149433f` |
| ocudu (gNB) | `5mbs-development` | `61bcd3e80` |
| srsRAN_4G_mbs (UE) | `feature/mbs-compliance-fixes` | `b23040496` |
| rt-media-origin | `main` | `9f94d50` |
| rt-mbs-function | `development` | `87bed08` |
| rt-mbs-transport-function | `development` | `e33b245` |
| rt-mbs-client | `feature/mbs-compliance-fixes` | `6f448ce` |
| rt-mbs-application | `feature/mbs-compliance-fixes` | `7b75b26` |
| rt-mbs-application-provider | `feature/mbs-compliance-fixes` | `9630ddb` |

A different combination may work; this is the one that was run.

## Running it

```bash
cd rt-mbs-examples/scripts/mbs-broadcast-demo
./start-all.sh
```

This runs, in order:

| # | Script | What it does |
|---|---|---|
| 00 | `00-setup-netns.sh` | Creates the `ns-gnb` network namespace + veth pair (idempotent; `--teardown` removes it) |
| 01 | `01-start-core-nfs.sh` | NRF, AUSF, UDM, UDR, PCF, NSSF, BSF, then UPF, SMF, AMF |
| 02 | `02-start-mbs-function.sh` | MBSTF, then MBSF |
| 03 | `03-start-media-server.sh` | Copies the demo DASH content into `express-mock-media-server/public/`, (re)generates its object-manifest carousel, starts the origin serving that tree -- the repository's own `express-mock-media-server` by default, or `rt-media-origin` with `MEDIA_ORIGIN_BACKEND=rt-media-origin` |
| 04 | `04-start-ran.sh` | gNB and UE, both inside `ns-gnb`, over a ZMQ RF loopback |
| 05 | `05-start-client-and-app.sh` | rt-mbs-client + rt-mbs-application (both inside `ns-gnb`) + a socat relay so the dashboard is reachable from outside the namespace, and rt-mbs-application-provider on the host |
| 06 | `06-provision-live-service.sh` | What `start-all.sh` calls per on-air channel: creates the live DASH MBS User Service and its Ingest Session through the application provider (OBJECT_STREAMING, the presentation manifest as entry point), then asks the MBS Client to join it |
| 06 | `06-provision-broadcast-service.sh` | The alternative, run on its own: a `servType: BROADCAST` User Service with a CAROUSEL/PULL Ingest Session from the media server, TMGI auto-allocated, through MBSF's own API |

Each script can also be run on its own (e.g. `./04-start-ran.sh` to restart just the RAN
after editing a config) -- they're idempotent about already-running components and check
their own prerequisites (`wait_for_tcp`/`wait_for_http` on the thing they depend on) rather
than assuming a fixed startup order was followed.

When it finishes, `start-all.sh` prints the URLs. The dashboard needs a few minutes after
step 06 before the service shows up -- the announcement carousel repeats every 10s, but a
small object still needs two source symbols to complete, and on a software-radio loopback
(no real RF, no HARQ retransmission for broadcast) that can take several repetitions before
both land cleanly. Give it 3-5 minutes before concluding something's wrong, watching
`run/logs/rt-mbs-client.log` for `"ingested announcement bundle"`.

Once the service shows up under the dashboard's own Services list, it is not played
automatically -- activate it once (this is the same thing the dashboard's own "Play" button
does):

```bash
curl "http://localhost:3050/api/services/activate?external-service-id=<the service's own extServiceId, URL-encoded>"
```

This joins the actual content Distribution Session; give it several more minutes for the
carousel (157 objects at this demo's own conservative bitrate, see Troubleshooting below) to
deliver the manifest and enough segments for playback to start. Watch progress with:

```bash
watch -n5 'curl -s http://localhost:3050/api/content | python3 -m json.tool'
```

```bash
./status.sh      # health check of every component + the provisioned session's own state
./stop-all.sh    # stop everything (add --netns to also remove the network namespace)
```

## UE pre-configuration for 5MBS (TS 24.575)

By default the client learns the Service Announcement channel from a deployment-fixed block in its
generated config: the address, port and TSI are written straight into `rt-mbs-client.conf`. That
works, but it is not how a UE is meant to find out.

3GPP TS 24.575 defines a pre-configuration object for exactly this. Clause 4: *"If the UE is
pre-configured with information related to services using MBS, the UE can discover and receive data
for services by using the provisioned configuration."* Per PLMN it carries the TMGIs on which the
service announcement is available, each with its USD, the TMGIs carrying the services themselves,
NR-ARFCNs, and a default DNN and S-NSSAI pair.

To run the demo that way instead:

```bash
UE_PRE_CONFIGURATION=1 ./start-all.sh
```

That makes `05-start-client-and-app.sh` write the object to `run/configs/ue-pre-configuration.json`,
**remove** the deployment-fixed `announcement_channel` block from the client's config, and point the
client at the object. The client then acquires the announcement from the object alone. In the log:

```
rt-mbs-client: UE pre-configuration loaded from .../ue-pre-configuration.json: 1 PLMN(s)
rt-mbs-client: UE pre-configuration provisions the service announcement on TMGI ... (PLMN 00101)
DistributionSessionReceiver: announcement-channel.sdp activating FLUTE session 232.0.0.1:3000 tsi=1
rt-mbs-client: acquired the service announcement for service ... from the UE pre-configuration
```

Two things about the generated object are worth knowing:

- **The USD is a real bundle entity.** TS 26.517 clause 5.3.1A requires that *"The Content-Type
  header of the entity shall be multipart/related"*, so the object's `usd` leaf carries a
  multipart/related entity whose root part is the User Service Descriptions document and whose
  second part is the SDP for this deployment's announcement channel. That is the same channel the
  fallback block describes, written the way the specification expects to find it.
- **The TMGI is illustrative here.** A real deployment fixes the TMGI in advance, which is the whole
  point of pre-configuration. This demo's MBSF allocates TMGIs when it creates the session, so no
  fixed value can be the real one, and the client acquires the announcement from the USD beside it.
  The value is written in `05-start-client-and-app.sh`; it has the structure TS 23.003 clause 30.2
  gives for an MBS TMGI, six hexadecimal digits of MBS Service ID, a three-digit MCC, then a two- or
  three-digit MNC.

Both paths are exercised: `./start-all.sh` runs the fallback path, `UE_PRE_CONFIGURATION=1
./start-all.sh` runs the specified one, and either delivers the same content.

The object can also be read and replaced while the client runs, which is what TS 24.575 clause 6.4's
*"Access Types: Get, Replace"* on `PLMNList` allows:

```bash
sudo ip netns exec ns-gnb curl -s http://127.0.0.1:3031/mbs-client-api/x-5gmag-ue-pre-configuration
```

`rt-mbs-application` shows the same object under its **UE Pre-configuration** tab.

## Why this exists, not the older `scripts/tmux/` tutorial scripts

`scripts/tmux/mbs-function-tutorial/mbs-function-tutorial.sh` covers only the backend NFs
(NRF..AMF, MBSTF, MBSF) with hardcoded paths from a different machine's checkout, and
assumes the gNB/UE/RAN side, the network namespace, and both web portals are started some
other way. This demo needed all of that scripted and reproducible from nothing, so it's a
separate, self-contained set of scripts rather than an edit to that one -- see this
project's own commit discipline on confining a diff to what an item actually needs.

## Why `INGEST_MAX_BITRATE` defaults to 500 Kbps, not this content's own ~9 Mbps requirement

`env.sh`'s `INGEST_MAX_BITRATE` governs the Distribution Session's own real on-air
transmission rate -- independently of `CAROUSEL_REPETITION_MS`, which only controls how
often each object gets refetched from the media server, not how fast MBSTF actually hands
data to the gNB. Measured on this rig: at `10 Mbps` (this content's own naive
"repeat everything every 30s" requirement), the gNB's own RLC queue backed up by several
megabytes within seconds and PDSCH CRC failures climbed above 90% -- **not because of a
decode bug, but because this demo's own software-radio loopback (no real RF, ordinary
development hardware) cannot keep up with that much real-time MBS scheduling.** Lowering
the cap to `500 Kbps` (and `CAROUSEL_REPETITION_MS` to a matching, much slower refetch
cadence) eliminated the drops and CRC failures entirely, repeatably. If you raise this value for a beefier
host or real RF hardware, watch `run/logs/gnb.log` for `"Dropped SDU"` and back off if you
see it.

## Troubleshooting

- **The core stops answering on the loaded machine (`No MBSTF was found in the network`, or releases that fail).** See
  "Checking the whole chain": the NRF de-registers an NF that misses its heartbeat, and the encoders can starve it. Stop
  the other work or run one channel (`CHANNELS_FILE`).
- **The AMF cannot bind `10.99.0.1:38412`.** NetworkManager can take the host end of the veth pair (`veth-h`) for its own
  and give it a LAN address. `00-setup-netns.sh` marks it unmanaged (`nmcli device set veth-h managed no`) when NetworkManager
  runs; on a checkout without that, run the command by hand and then `./00-setup-netns.sh`.
- **A restarted gNB or AMF does not get the session back.** The gNB's DU and CU-UP must be connected before it can take the
  session, so the AMF repeats the request after `amf.mbs.reestablish_after` seconds (3 in the generated `amf.yaml`).
  The UE needs a restart after the gNB (the ZeroMQ radio), the client after the UE, and the client has to be asked for the
  service again (`GET /api/services/activate?external-service-id=...` on port 3050); `tests/test-e2e-chain.sh` does all of
  this itself.
- **The radio is fine but the client receives nothing.** The symptom is
  `run/logs/rt-mbs-client.log` staying short with no `Received new FDT` lines, while
  `run/logs/ue_bcast.log` shows MCCH receptions and thousands of CRC-OK decodes, and the
  provisioning step ends with `no cached service with external service id ...`.

  The one diagnostic that settles it is what is actually on the wire:

  ```bash
  sudo timeout 10 ip netns exec ns-gnb tcpdump -i tun_bcastue -n udp
  ```

  A healthy run carries traffic to **both** `232.0.0.1:3000`, the Service Announcement, and
  `232.0.0.2`, the content. Seeing only the content means the announcement channel is not
  transmitting, so the client has nothing to learn the service from however healthy the radio is.
  Restart from a clean state:

  ```bash
  ./stop-all.sh
  sudo rm -rf run/state run/mbsf-cache
  ./start-all.sh
  ```

  Do **not** use `run/logs/mbsf.log`'s `MBS User Data Ingest Session [USER SERVICE ANNOUNCEMENT
  CHANNEL] does not exist` as the tell. That line appears in healthy runs too, and mistaking it for
  the cause sends you after the wrong thing.

- **"SSM 232.0.0.2 is already used by another Distribution Session"** during provisioning: a
  previous run's session is still registered. Same fix as above.

- **"tun_bcastue never got an address"** (`04-start-ran.sh`/`05-start-client-and-app.sh`):
  the UE didn't attach. Check `run/logs/ue_bcast.log` for NAS/RRC failures and
  `run/logs/gnb.log` for the corresponding cell-side view. A stale gNB or UPF process left
  running from a previous, differently-configured run is the most common cause -- run
  `./stop-all.sh` first.
- **`tun_bcastue got no address within Ns`** but `run/logs/ue.log` shows `PDU Session Establishment
  successful`: the UE attached, just later than the wait allowed. Raise `UE_TUN_WAIT_SECS` in
  `env.sh` (default 180) and re-run, or continue from `./05-start-client-and-app.sh` by hand, since
  the earlier steps are still up.
- **The UE never reaches random access at all** -- `run/logs/ue_bcast.log` stays empty, the
  UE's own `run/logs/ue.log` stops at `Attaching UE...`, and `run/logs/gnb.log` shows no RACH:
  check the machine's load average before looking at anything else. The gNB and UE are joined
  by a ZMQ virtual radio and both sides must keep up with the sample rate in real time, so on
  a loaded machine the link simply never carries a preamble. Observed on an 8-core machine: at
  a load average of 16-21 (a parallel `ninja` build alongside the demo) the UE never attached
  across three consecutive attempts; with the same binaries at a load average of about 3 it
  attached first time. Do not build and run the demo at once, and give the machine a moment to
  settle after a build before starting. If the machine is simply small, cut the encoder load with
  `DEMO_CHANNELS` (see Content above) rather than retrying.
- **UPF "Maximum number of MBS Sessions[20] reached"** (`run/logs/upf.log`): the UPF was
  never restarted across many test sessions and accumulated stale MBS session contexts.
  `./stop-all.sh` followed by `./start-all.sh` gives it a clean slate; there is no live
  "forget old sessions" API for this today.
- **Ingest Session creation returns no `Location` header** (`06-provision-broadcast-service.sh`):
  read `run/logs/mbsf.log` around the request time. A TMGI collision or a stuck previous
  session (SMF doesn't restart when MBSF/MBSTF do) both show here; a full `./stop-all.sh &&
  ./start-all.sh` clears both.
- **"Carousel maximum bit rate exceeded"** (`run/logs/mbstf.log`): the content's real byte
  total no longer fits `CAROUSEL_REPETITION_MS`/`INGEST_MAX_BITRATE` in `env.sh` (e.g. you
  pointed `DEMO_STREAM` at larger content). `03-start-media-server.sh` computes and checks
  this bound itself before writing the carousel file and refuses to write one that would
  overrun it -- raise `CAROUSEL_REPETITION_MS` (slower repetition) or `INGEST_MAX_BITRATE`
  (and pass the same higher value through to `06-provision-broadcast-service.sh`) and
  re-run `03-start-media-server.sh`.
- **Dashboard shows the old/wrong service, or nothing**: give it the ~10-15s carousel
  repetition window mentioned above first. If it's still stale, the announcement carousel
  may be serving a *different*, older ingest session's announcement that never got cleaned
  up -- check `run/mbsf-cache/` for more than one entry, and prefer a full restart over
  trying to delete just one stale session live.

## Running without the RAN: no longer supported

This demo used to offer a RAN-free bring-up (`start-bypass-live.sh`/`start-systems.sh`): the same
service chain with no gNB or UE, MBSTF sending the content straight to its SSM group on loopback
for rt-mbs-client to join there. It was useful for testing the service layer -- provider, MBSF,
MBSTF, client, application -- without needing the radio stack up at all.

It has been removed, not fixed, because the mechanism it relied on no longer exists: MBSTF now
delivers content over the MB-UPF's own GTP-U ingress tunnel rather than sending a second,
plain-multicast copy on loopback. That tunnel is only terminated by a real UPF/gNB pair, so a
run with no RAN component receives nothing -- confirmed with a packet capture on loopback during
a bypass run, showing only the tunnelled (GTP-U, port 2152) traffic and no plain multicast copy.

If you want to test the service layer without radio *hardware*, `./start-all.sh` already covers
that: its gNB and UE run over a ZMQ software-radio loopback, not real RF, so no SDR or antenna is
needed either way -- only the RAN-free option (skipping the gNB/UE processes entirely) is gone.
