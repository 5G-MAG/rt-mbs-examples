<p align="center">
  <img src=".github/banner.svg" width="100%" alt="Reference Tools · 5G Multicast Broadcast Services (MBS): MBS Tools and Examples">
</p>

<p align="center">
  Examples and development tools for the 5G-MAG MBS implementation: an end-to-end MBS Broadcast demo
  from 5G Core to UE, a Docker Compose setup, a media origin, REST API collections, tmux scripts
  and API tests.
</p>

<p align="center">
  <img alt="Status" src="https://img.shields.io/endpoint?url=https%3A%2F%2Fwww.5g-mag.com%2Fbadges%2Fstatus%2Frt-mbs-examples.json">
  <a href="https://github.com/5G-MAG/rt-mbs-examples/releases"><img alt="Version"
    src="https://img.shields.io/github/v/release/5G-MAG/rt-mbs-examples?label=Version"></a>
  <a href="LICENSE.md"><img alt="License: 5G-MAG Public License v1.0"
    src="https://img.shields.io/badge/License-5G--MAG%20PL%20v1.0-blue"></a>
</p>

<p align="center">
  <a href="https://www.5g-mag.com/reference-tools/5g-mbs/">Project page</a> &nbsp;&middot;&nbsp;
  <a href="https://github.com/5G-MAG/rt-mbs-examples/issues">Issues</a> &nbsp;&middot;&nbsp;
  <a href="https://www.5g-mag.com/contributing">Contributing</a>
</p>

---

## At a glance

|  |  |
|---|---|
| **Implements** | No specification of its own: it starts, provisions and tests the other 5G-MAG MBS repositories |
| **Part of** | [5G Multicast Broadcast Services (MBS)](https://www.5g-mag.com/reference-tools/5g-mbs/), alongside [open5gs](https://github.com/5G-MAG/open5gs), [rt-5gc-service-consumers](https://github.com/5G-MAG/rt-5gc-service-consumers), [rt-libflute](https://github.com/5G-MAG/rt-libflute), [rt-mbs-application](https://github.com/5G-MAG/rt-mbs-application), [rt-mbs-application-provider](https://github.com/5G-MAG/rt-mbs-application-provider), [rt-mbs-client](https://github.com/5G-MAG/rt-mbs-client), [rt-mbs-function](https://github.com/5G-MAG/rt-mbs-function), [rt-mbs-transport-function](https://github.com/5G-MAG/rt-mbs-transport-function), [rt-media-origin](https://github.com/5G-MAG/rt-media-origin), [srsRAN_4G_mbs](https://github.com/5G-MAG/srsRAN_4G_mbs), [srsRAN_Project_mbs](https://github.com/5G-MAG/srsRAN_Project_mbs) |

## Introduction

Example projects that use the other 5G-MAG MBS repositories, and tools to implement and test new MBS
features. This repository builds none of them: it starts and provisions what you have built.

**Start here:** the [MBS Broadcast demo](scripts/mbs-broadcast-demo/README.md) brings up the whole stack
from a cold start and plays content end-to-end over the radio interface. Its README lists what to install,
clone and build.

The demo needs no physical radio hardware: a software-based UE connects to the gNodeB via a
[ZeroMQ](https://zeromq.org/)-based Software-Defined Radio interface.

| Folder | What it is |
|---|---|
| [scripts/mbs-broadcast-demo](scripts/mbs-broadcast-demo/README.md) | The whole MBS Broadcast stack, from 5G Core to UE and player |
| [scripts/mbs-rel18-tests](scripts/mbs-rel18-tests/README.md) | Guide to the Rel-18 MBS functions of the core, gNB and UE, with one test per function |
| [templates](templates/README.md) | MBS User Services and Ingest Sessions, provisioned from a template |
| [media-origin](media-origin/) | The configuration of [rt-media-origin](https://github.com/5G-MAG/rt-media-origin) that serves the objects the MBSTF pulls, fixture objects and a test |
| [mbs-docker-setup](mbs-docker-setup/) | The Broadcast demo in Docker containers, every image built from the repositories |
| [insomnia](insomnia/) | Insomnia REST API collections, one per network function |
| [scripts/tmux](scripts/tmux/) | tmux scripts that open several terminals at once |
| [test](test/) | API tests of the MBSF and the MB-SMF service APIs |

More information is on the [project page](https://www.5g-mag.com/reference-tools/5g-mbs/).

## Install dependencies

The demo needs a toolchain (GCC 14 or later, Node.js 18 or later, MongoDB) and nine other components
built first. The `apt` line and the build command for each are in
[the Broadcast demo README](scripts/mbs-broadcast-demo/README.md#prerequisites).

## Downloading

```bash
git clone https://github.com/5G-MAG/rt-mbs-examples.git
cd rt-mbs-examples
```

## Building

There is nothing to build. `./demo` starts components you have already built elsewhere, and fails
with the name of anything it cannot find.

The one exception is the media origin, [rt-media-origin](https://github.com/5G-MAG/rt-media-origin), a
Node application in its own repository:

```bash
cd <your rt-media-origin checkout>        # MEDIA_ORIGIN_DIR in scripts/mbs-broadcast-demo/local.env
npm install
```

`./demo up` does this itself if `node_modules/` is absent.

## Installing

There is no install step. Everything is run from the working copy.

## Running a demo

```bash
./demo doctor              # will it start here? changes nothing
./demo up                  # the Broadcast demo, which is the one to show
./demo status
./demo down                # stops it and verifies nothing of it is left
./demo down --all          # stops all three demos, in every repository it can find
```

`./demo up` with no name starts the Broadcast demo. It runs the checks first and refuses to start on a conflict, naming what to stop (`--force` starts anyway).

Where the demo finds its components, and what content it plays, is described in [the MBS Broadcast demo README](scripts/mbs-broadcast-demo/README.md#4-content).

Note the following:
- The MBS Broadcast demo cannot run at the same time as the MBMS demo (rt-mbms-examples), which uses the same ZMQ radio ports 2100 and 2101.
- The MBS Broadcast demo cannot run at the same time as the DVB-I demo (rt-dvb-i-examples), which uses the same media origin port 3004.

## Acknowledgements

The reference implementation of the MBS features was partially funded by the European Union through the project 6G-SANDBOX (Grant Agreement 101096328) and by the European Space Agency (ESA) through the project "Requirements consolidation and design concepts for future NTN MBS systems" (ESA Contract No. 5001042231).

## Contributing

Contributions are welcome. How to raise an issue, fork the repository and open a pull request, and the Contributor License Agreement required before code can be merged, are described at <https://www.5g-mag.com/contributing>.

## License

Distributed under the 5G-MAG Public License v1.0. See [LICENSE.md](LICENSE.md).
