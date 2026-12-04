# Tutorial: the whole MBS Broadcast stack

Runs the 5G MBS Broadcast reference stack on one machine, from a cold start: 5G core, MBSF and MBSTF,
a media origin, a gNB and UE pair over a ZeroMQ software radio (no radio hardware needed),
rt-mbs-client and two web portals. Broadcast only; multicast is not covered. The gNB and UE cannot be
left out: the MBSTF sends through the MB-UPF's GTP-U tunnel, which only a gNB ends.

When everything below is installed and built, from the root of this repository:

```bash
./demo up        # starts everything
./demo down      # stops it and verifies nothing is left
```

Then open <http://localhost:3050/> and press **Play** on the service.

For the service layer on its own (what an MBS User Service and an Ingest Session are), see
[MBS User Services](../../templates/README.md).

## Prerequisites

These scripts **run** a deployment; they build nothing. `./demo doctor` checks for the commands,
checkouts, binaries and content below, and names what is missing.

### 1. System packages

```bash
sudo apt install git ninja-build build-essential meson cmake pkg-config \
  flex bison libsctp-dev libgnutls28-dev libgcrypt-dev libssl-dev libidn11-dev \
  libmongoc-dev libbson-dev libyaml-dev libnghttp2-dev libmicrohttpd-dev \
  libcurl4-gnutls-dev libtins-dev libtalloc-dev libpcre2-dev uuid-dev \
  libcpprest-dev libfftw3-dev libmbedtls-dev libboost-program-options-dev \
  libconfig++-dev libzmq3-dev libspdlog-dev libtinyxml2-dev libgmime-3.0-dev \
  libyaml-cpp-dev libgtest-dev libglibmm-2.4-dev \
  default-jdk curl wget jq util-linux-extra socat iproute2 ffmpeg python3 git-lfs
```

Also needed:

- **GCC 14.1 or later** for the MBSF and MBSTF (`std::chrono::parse`). Check with `gcc --version`. If yours
  is older, install a newer one alongside it and point the builds at it:

  ```bash
  sudo apt install g++-14            # or g++-15
  CC=gcc-14 CXX=g++-14 <the build command for each component>
  ```

- **Meson 1.4 or later** for the MBSF and MBSTF. Check with `meson --version`. Ubuntu 24.04 packages 1.3.2;
  Ubuntu 26.04 needs nothing:

  ```bash
  sudo apt install pipx && pipx install meson     # or: pip install --user meson
  ```

  pipx installs into `~/.local/bin`, which has to come before `/usr/bin` in `PATH` (`pipx ensurepath`, then a
  new shell); otherwise `meson --version` still prints the apt version and the MBSF build stops.

- **Node.js 18 or later** (`node --version`), from `nodejs npm`. A per-user install such as nvm's works too:
  the demo resolves `node` as you and passes its path to the portal it starts through sudo.
- **MongoDB** from [MongoDB's repository](https://www.mongodb.com/docs/manual/administration/install-on-linux/):
  `mongodb-org-server` and `mongodb-mongosh`. Take the series the repository publishes for your release: 7.0 is
  published for Ubuntu 22.04 only, and on 24.04 the 7.0 repository fails with `does not have a Release file`,
  so use 8.0 there (8.0.38 was run). Ubuntu's own `mongodb` package is not what Open5GS expects. The demo
  starts `mongod` and adds the UE's subscriber itself.
- **sudo**, for the network namespace and the UPF's TUN device. It need not be passwordless: the demo
  runs `sudo -v` once at the start. That asks on a terminal: where there is none (a CI job, a script, an
  agent) and sudo would ask for a password, the demo stops with "sudo needs a password and there is no
  terminal to ask on", so run `sudo -v` in that session first or allow the user to run sudo without a password.
- At least 2.5 GB of free memory (`DEMO_MIN_FREE_MB` changes the floor).

Optional, for maintainers of the package list above, and not a step of this tutorial:
`scripts/check-build-from-clean.sh --quick` clones the components and builds them in a stock Ubuntu
container with only these packages (about 20 minutes; `--quick` leaves out the two srsRAN builds,
`--image ubuntu:24.04` picks the release), to check the list on a clean machine.

### 2. The components

#### 2.1 Clone the repositories

Clone each component in this layout, which the scripts expect without any configuration. The branches are
the release branches: `5mbs` on the forks (`open5gs` and `srsRAN_Project_mbs` also have a `main`, a snapshot of upstream
without MBS work; `srsRAN_4G_mbs` has no `main`, and `5mbs` is its default branch), and `main`, the default, on the
others. They carry the work of the development branches once it is merged; until then,
[Release pins and the pins for testing](#5-release-pins-and-the-pins-for-testing) says how to run the
development branches instead.

```bash
mkdir -p ~/Repos/rt-mbs

cd ~/Repos
git clone -b 5mbs https://github.com/5G-MAG/open5gs.git
git clone -b 5mbs https://github.com/5G-MAG/srsRAN_Project_mbs.git
git clone -b 5mbs https://github.com/5G-MAG/srsRAN_4G_mbs.git
git clone https://github.com/5G-MAG/rt-media-origin.git

cd ~/Repos/rt-mbs
git clone --recurse-submodules https://github.com/5G-MAG/rt-mbs-function.git
git clone --recurse-submodules https://github.com/5G-MAG/rt-mbs-transport-function.git
git clone --recurse-submodules https://github.com/5G-MAG/rt-mbs-client.git
git clone https://github.com/5G-MAG/rt-mbs-application.git
git clone https://github.com/5G-MAG/rt-mbs-application-provider.git
git clone https://github.com/5G-MAG/rt-mbs-examples.git
```

The `-b 5mbs` on `open5gs` and `srsRAN_Project_mbs` is not optional: their `main` tracks upstream and carries
no MBS work.

#### 2.2 Access to private repositories

Several of these repositories are private; a clone that fails with a 404 means your account cannot see it
(GitHub reports a private repository you cannot see as absent). Use an account with access to the 5G-MAG
organisation, with an SSH key (`git@github.com:5G-MAG/<repo>.git`) or a token.

#### 2.3 Build the components

Build each one:

| Component | Repository | Build |
|---|---|---|
| 5G Core (MB-SMF, MB-UPF, AMF, NRF, …) | `open5gs` | `meson setup build && ninja -C build` |
| MBSF | `rt-mbs-function` | `git submodule update --init --recursive && meson subprojects update && meson setup build && ninja -C build` |
| MBSTF | `rt-mbs-transport-function` | `git submodule update --init --recursive && meson subprojects update && meson setup build && ninja -C build` |
| MBS Client | `rt-mbs-client` | `git submodule update --init --recursive && mkdir -p build && cd build && cmake -GNinja .. && ninja` |
| MBS-Aware Application | `rt-mbs-application` | `npm install` |
| Application Provider | `rt-mbs-application-provider` | `npm install` |
| Media Origin | `rt-media-origin` | `npm install` |
| gNB | `srsRAN_Project_mbs` | `cmake -S . -B build -DENABLE_ZEROMQ=ON && cmake --build build -j$(nproc)` |
| UE | `srsRAN_4G_mbs` | `cmake -S . -B build && cmake --build build -j$(nproc)` |

Do not build while the demo runs: a loaded machine keeps the UE from attaching.

Meson takes a library that is already installed over the wrap subproject. An older `libmpd++` or
`libxml++-5.0` under `/usr/local`, left by an earlier `ninja install` of the MBSTF or of its subprojects, is
linked silently, and the demo then runs stale code: a stale `libmpd++` held every segment back by two minutes
and the player never started, while everything else passed. `./demo doctor` warns when the MBSTF links from
`/usr/local`; to check by hand:

```bash
ldd ~/Repos/rt-mbs/rt-mbs-transport-function/build/src/mbstf/open5gs-mbstfd | grep /usr/local
```

If it prints a library that is older than the wrap names, build with the wrap forced:

```bash
cd ~/Repos/rt-mbs/rt-mbs-transport-function && rm -rf build && \
meson setup build --force-fallback-for=mpd++ && ninja -C build
```

### 3. Telling the scripts where everything is

The defaults are the layout above: `REPOS_ROOT` is `$HOME/Repos` and `RTMBS_ROOT` is
`$REPOS_ROOT/rt-mbs`. To keep the components elsewhere:

```bash
cp local.env.example local.env     # in this directory; it is gitignored
```

and set `REPOS_ROOT`, or an individual variable (`MBSF_DIR`, `GNB_BIN`, and so on) for a component that
sits somewhere else. Environment variables work too and win over `local.env`:

```bash
REPOS_ROOT=/srv/code ./demo up
```

`./demo doctor` lists every checkout and binary it cannot find, and names the variable that moves it.

### 4. Content

Nothing is downloadable. `./demo up` needs one thing and can use another.

**Required: a DASH package at `$MWC_CONTENT_ROOT/$DEMO_STREAM`**, by default `~/MWC_TV_RADIO/dash/tv_1`.
Without it `./demo up` stops with `content not found`. Generate a test pattern:

```bash
mkdir -p ~/MWC_TV_RADIO/dash/tv_1 && cd ~/MWC_TV_RADIO/dash/tv_1
ffmpeg -y -f lavfi -i testsrc2=size=1280x720:rate=25 \
       -f lavfi -i sine=frequency=440:sample_rate=48000 -t 30 \
       -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 50 -keyint_min 50 -sc_threshold 0 \
       -c:a aac -b:a 128k -shortest \
       -f dash -seg_duration 2 -use_template 1 -use_timeline 1 manifest.mpd
```

To use your own video, replace the two `-f lavfi -i ...` inputs with `-i /path/to/your-video.mp4`, and set
`MWC_CONTENT_ROOT` and `DEMO_STREAM` (or put both in `local.env`). Keep the package short: the carousel
built from it must fit `INGEST_MAX_BITRATE` (see Troubleshooting).

**Optional: source clips at `$CONTENT_ROOT`**, by default `~/MWC_TV_RADIO`, named as the `source` fields of
`channels.json` say: `TV_1.mp4`, `TV_2.mp4`, `TV_3.mp4`, `RADIO.mp4`. They feed the looping live encoders;
without them each encoder generates a test pattern with a tone. rt-media-origin ships the same four clips in
its `content-sources/` (Git LFS, about 570 MB): `CONTENT_ROOT="$MEDIA_ORIGIN_DIR/content-sources"`. They
arrive only with `git-lfs` installed before the clone, or with `git lfs install && git lfs pull` run in the
checkout afterwards; without it each clip is a 133-byte pointer file and the encoders fall back to the test
pattern, which `./demo doctor` reports as a warning. To generate test clips instead:

```bash
mkdir -p ~/MWC_TV_RADIO && cd ~/MWC_TV_RADIO
for f in TV_1 TV_2 TV_3 RADIO; do
  ffmpeg -y -f lavfi -i testsrc2=size=1280x720:rate=25 \
         -f lavfi -i sine=frequency=440:sample_rate=48000 \
         -t 60 -c:v libx264 -preset veryfast -pix_fmt yuv420p \
         -c:a aac -b:a 128k -shortest "$f.mp4"
done
```

`channels.json` is the line-up: four channels, all encoded and served by the origin; `onAir` decides which
are carried over the radio as their own MBS User Service, and one is by default. `DEMO_CHANNELS` limits the
run to the channel ids it names, which helps where the UE struggles to attach:

```bash
DEMO_CHANNELS=mwc-tv-1 ./demo up
```

### 5. Release pins and the pins for testing

The wraps committed in the MBSF and the MBSTF name the release branches (`5mbs` on the forks, `main` on the
`rt-*` components), which is what [the clone block](#21-clone-the-repositories) gets: nothing is edited. The work this demo
needs is on the development branches and not yet on the release ones, so until it is merged the MBSF and the
MBSTF do not compile that way (`'kDefaultFecRedundancyLevel' is not a member of 'LibFlute'` for the MBSTF,
`has no member named 'red_mbs_service_area'` for the MBSF). To run the development branches instead, clone
them (`-b 5mbs-development` on the forks, `-b development` on the others) and, before the build, point three
wraps at them:

```bash
cd ~/Repos/rt-mbs/rt-mbs-function && \
sed -i 's/^revision = 5mbs$/revision = 5mbs-development/' subprojects/open5gs.wrap && \
sed -i 's/^revision = main$/revision = development/' subprojects/rt-5gc-service-consumers.wrap
cd ~/Repos/rt-mbs/rt-mbs-transport-function && \
sed -i 's/^revision = main$/revision = development/' subprojects/rt-libflute.wrap
```

`scripts/development-pins.sh` makes the same three edits for the test scripts, which clone the development
branches ([What was tested together](#6-what-was-tested-together)). When the release branches carry the
work, delete this section.

### 6. What was tested together

The development branches, which the release branches take over when they are merged, were tested with
`scripts/test-development-branches.sh`:

- **Tested on:** 2026-11-30, Ubuntu 26.04.1 LTS, GCC 15.2, one machine, one AMF, the default line-up of
  four channels.
- **Procedure:** every component cloned fresh from GitHub at the commits below, the three wrap edits of
  [Release pins and the pins for testing](#5-release-pins-and-the-pins-for-testing), the build commands of
  [Build the components](#23-build-the-components), then `./demo up`.
- **Result:** the chain test passed, 50 of 50, including its last check, which plays the video.
- **Not run:** the soak test.
- **Also passed:** a second installation by hand on 2026-12-04, Ubuntu 24.04.4 LTS, GCC 14.2, Meson 1.11,
  MongoDB 8.0.38, rt-mbs-function on `fix/serv-ann-modes-per-path`: chain test 50 of 50.

The package list of [System packages](#1-system-packages) was checked on 2026-11-29 with
`scripts/check-build-from-clean.sh`, before the gNB commit below, and not again on these commits: on Ubuntu
26.04 every component built in a stock container (45 minutes), on Ubuntu 24.04 every component but the gNB
and the UE (`--quick`, 20 minutes).

| Repository | Branch | Commit |
|---|---|---|
| open5gs | `5mbs-development` | `50ba8ccb24` |
| srsRAN_Project_mbs (gNB) | `5mbs-development` | `bc3f1435ea` |
| srsRAN_4G_mbs (UE) | `5mbs-development` | `ad983eeefd` |
| rt-media-origin | `development` | `9dda36b088` |
| rt-mbs-function | `development`, wraps edited | `87bed08e80` |
| rt-mbs-transport-function | `development`, wraps edited | `e07c16740e` |
| rt-mbs-client | `development` | `5650448770` |
| rt-mbs-application | `development` | `5518aa224d` |
| rt-mbs-application-provider | `development` | `8610dbd64f` |
| rt-mbs-examples | `development` | `2972b817df` |

A different combination may work; this is the one that was run.

## Running it

```bash
./demo doctor      # will it start here? changes nothing
./demo up          # about a minute; runs the seven steps of scripts/mbs-broadcast-demo/start-all.sh
./demo status      # what is up
./demo logs        # lists the logs; ./demo logs <name> tails one
./demo down        # stops everything and verifies nothing is left
```

`./demo up` ends by printing the URLs:

- **Player and dashboard:** <http://localhost:3050/>. The service, *5G-MAG.TV 1*, is listed under the
  **MBS Client** tab; press **Play** and the **MBS Application** tab plays it.
- **Application provider:** <http://127.0.0.1:8091/>, login `admin` / `testtoken123`.
- **Media origin:** <http://127.0.0.1:3004/tv_1_live/manifest.mpd>.

The logs are in `scripts/mbs-broadcast-demo/run/logs/`. Each step can also be run alone from
`scripts/mbs-broadcast-demo/`, for example `./04-start-ran.sh` to restart the gNB and UE.

### What "it worked" looks like

Give it a minute after `./demo up`, then, from `scripts/mbs-broadcast-demo/`, check the logs. These are the
numbers of a healthy plain run; the counts grow with uptime, and the chain test restarts the gNB and adds
sessions, so they differ after it.

| Check | Where | Healthy |
|---|---|---|
| The UE is receiving MCCH | `grep -c 'MCCH received' run/logs/ue_bcast.log` | grows steadily, 2 sessions advertised |
| Broadcast radio bearers wired | `grep -oE 'MRB[0-9]+' run/logs/ue_bcast.log \| sort -u` | two MRBs |
| Transport blocks decoding | `grep -ci 'crc=OK' run/logs/ue_bcast.log` | thousands, and growing |
| Objects reaching the client | `grep -c completed run/logs/rt-mbs-client.log` | grows with the carousel |
| Ingest is healthy | `grep -ciE 'fetch fail\|Not refetching' run/logs/mbstf.log` | `0` |
| The gNB is not starved | `grep -c 'No space in PDCCH' run/logs/gnb.log` | `0`, or a couple at UE attach |

If the UE never attaches, that is usually machine load rather than a fault (see Troubleshooting).

### Checking the whole chain

`tests/test-e2e-chain.sh` drives the demo the way an Application Provider does, with a throwaway MBS User
Service of its own (create, restart the gNB and the AMF, deactivate and activate, release, a refused
request), and checks what every hop logged, from the provider to the player. With the demo up, from the
root of this repository:

```bash
PLAYWRIGHT_MODULE=/path/to/node_modules/playwright ./scripts/mbs-broadcast-demo/tests/test-e2e-chain.sh
```

`PLAYWRIGHT_MODULE` is a Playwright install with Google Chrome (Playwright's own Chromium has no H.264),
used by the last check, which plays the video. The test prints `PASS` or `FAIL` per check and
`passed N, failed M`; the full set is 50 checks. `E2E_RESTART=0` leaves out the gNB restart,
`E2E_RESTART_AMF=0` the AMF restart, and `E2E_WAIT` (default 20 s) is how long each check waits for a log
line. Run it on a machine that is not busy, and leave `UE_LOG_LEVEL` at its default, `info`: the UE's
checks read its `info` lines.

`tests/test-soak.sh [MINUTES [INTERVAL]]` leaves the demo up and plays the video again every `INTERVAL`
minutes (default 5) for `MINUTES` (default 110). A machine suspended during the run ends it with status 2
and the line `VOID`.

To clone, build, run and test all of it from nothing, on the development branches
([Release pins and the pins for testing](#5-release-pins-and-the-pins-for-testing)), in one command:

```bash
PLAYWRIGHT_MODULE=/path/to/node_modules/playwright ./scripts/test-development-branches.sh --root ~/mbs-development-test
```

## UE pre-configuration for 5MBS (TS 24.575)

By default the client learns the Service Announcement channel from a block fixed in its generated
config. The specified way is a UE pre-configuration object, which the demo can use instead:

TS 24.575 V18.3.0 clause 4: "If the UE is pre-configured with information related to services using MBS, the UE can discover and receive data for services by using the provisioned configuration."

To run the demo that way:

```bash
UE_PRE_CONFIGURATION=1 ./demo up
```

The demo writes the object to `scripts/mbs-broadcast-demo/run/configs/ue-pre-configuration.json`, removes
the fixed `announcement_channel` block from the client's config and points the client at the object.
`rt-mbs-client.log` then says `acquired the service announcement for service ... from the UE
pre-configuration`. The dashboard now lists the Service Announcement Channel as a service too: press
**Play** on *5G-MAG.TV 1*. The TMGI in the object is illustrative: a real deployment fixes it in advance,
while this demo's MBSF allocates it when it creates the session. The object can be read while the client
runs, and **UE Pre-configuration** in the dashboard shows it:

```bash
sudo ip netns exec ns-gnb curl -s http://127.0.0.1:3031/mbs-client-api/x-5gmag-ue-pre-configuration
```

## Troubleshooting

Logs are in `scripts/mbs-broadcast-demo/run/logs/`.

- **`./demo up` stops with `content not found`.** The DASH package of [Content](#4-content) is missing.
- **cmake for the gNB reports that `yaml-cpp` is not found.** The gNB requires it (`pkg_check_modules(... REQUIRED yaml-cpp)`
  in its `FindYAMLCPP.cmake`) and `libyaml-cpp-dev` provides it (`yaml-cpp.pc`).
- **cmake does not stop when ZeroMQ is missing.** `-DENABLE_ZEROMQ=ON` only searches for it (`find_package(ZeroMQ)`
  without `REQUIRED` in `srsRAN_Project_mbs`), so install `libzmq3-dev` before configuring the gNB. The configure output
  says `Found libZEROMQ: ...` when it was found and `libZEROMQ not found.` when it was not, and goes on in both cases.
- **`upf.log` shows `Invalid packet [IP version:6]` and a few `ogs_write() failed (5:Input/output error)`
  in the seconds after the UE attaches.** The UE's IPv6 neighbour discovery arriving on an IPv4 tunnel, and
  the TUN device not yet ready for the first packets. Nothing downstream is affected; a healthy run shows
  them too.
- **The player never starts, and every segment reaches the client about two minutes after the origin wrote
  it** (`rt-mbs-client.log` stores segment N while the origin writes N+24; `mbstf.log` polls the manifest with
  `MEDIA SEGS: 0` for minutes after the start). The MBSTF links a stale `libmpd++` from `/usr/local` instead
  of its wrap: see the end of [Build the components](#23-build-the-components).
- **The UE does not attach** (`tun_bcastue got no address within Ns`; `ue_bcast.log` stays empty and
  `gnb.log` shows no RACH). The ZeroMQ radio misses its deadlines on a busy machine: stop other work, never
  build while the demo runs, let the load settle, and run one channel (`DEMO_CHANNELS=mwc-tv-1 ./demo up`).
  If `ue.log` shows `PDU Session Establishment successful`, the UE only attached late: raise
  `UE_TUN_WAIT_SECS` (default 180).
- **Releases fail with `No MBSTF was found in the network`.** On a loaded machine the MBSTF missed an NRF
  heartbeat and was de-registered. Same cure as above.
- **The player says `dash error: 32 No streams to play` after the machine was suspended.** The encoders
  stop while it sleeps and the video does not recover: `./demo down`, `./demo up`, and do not suspend
  the machine while the demo runs.
- **The radio is fine but the client receives nothing** (`rt-mbs-client.log` stays short; `ue_bcast.log`
  shows MCCH and thousands of `crc=OK`). Look at what is on the wire:

  ```bash
  sudo timeout 10 ip netns exec ns-gnb tcpdump -i tun_bcastue -n udp
  ```

  A healthy run carries traffic to both `232.0.0.1:3000`, the Service Announcement, and `232.0.0.2`, the
  content. With the content only, the announcement is not being sent: start again from a clean state, as
  in the next item.
- **`SSM 232.0.0.2 is already used by another Distribution Session`, `Maximum number of MBS Sessions[20]
  reached` in `upf.log`, or a dashboard that lists an old service.** A previous run left state behind:

  ```bash
  ./demo down
  sudo rm -rf scripts/mbs-broadcast-demo/run/state scripts/mbs-broadcast-demo/run/mbsf-cache
  ./demo up
  ```

- **`Carousel maximum bit rate exceeded` in `mbstf.log`.** The content is too large for
  `CAROUSEL_REPETITION_MS` and `INGEST_MAX_BITRATE` (`env.sh`; for example you pointed `DEMO_STREAM` at a
  longer package). Raise either and run `./03-start-media-server.sh` again from `scripts/mbs-broadcast-demo/`.
- **The AMF cannot bind `10.99.0.1:38412`.** NetworkManager took the host end of the veth pair.
  `00-setup-netns.sh` tells it to leave `veth-h` alone; if yours did not, run
  `sudo nmcli device set veth-h managed no` and then `./00-setup-netns.sh`.
- **`meson setup` of the MBSF stops with `Failed to fetch branch TSG111-Rel18`.** Its configure step
  downloads from `repo1.maven.org` and clones `forge.3gpp.org/rep/all/5G_APIs.git`, so it needs both hosts.
  A connection reset there once went away on a second attempt: run the build command again.
- **The MBSF or the MBSTF fails to build after you switched branches, with errors that read as a broken
  component** (`has no member named 'red_mbs_service_area'`). Meson does not update a subproject
  directory that exists. Delete the wrap subprojects so it clones them again at the revision of the wrap:

  ```bash
  cd ~/Repos/rt-mbs/rt-mbs-function && \
  git submodule update --init --recursive && \
  rm -rf build subprojects/open5gs subprojects/rt-5gc-service-consumers && \
  meson setup build && ninja -C build
  ```
