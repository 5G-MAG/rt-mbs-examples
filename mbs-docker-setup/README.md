# The Broadcast demo in Docker

The whole MBS Broadcast demo in containers, with every image built from the sources of the 5G-MAG repositories: the 5G Core
(the open5gs fork), the MBSF, the MBSTF, a media origin, a gNB and a UE over a ZeroMQ software radio (no radio hardware),
the MBS Client and the MBS-aware application in the UE's network namespace, and the application provider. It is the stack of
[the Broadcast demo](../scripts/mbs-broadcast-demo/README.md), one container per component.

## Prerequisites

- Docker with the compose plugin, on Linux with `/dev/net/tun` (the UE and the MB-UPF create TUN devices).
- About 4 GB of free memory to run it, and about 10 GB of free disk to build the images.
- git access to the 5G-MAG repositories, several of which are private: `fetch-sources.sh` clones them with your own
  credentials, so nothing is passed to Docker.

## Build and run

```bash
cd mbs-docker-setup
./fetch-sources.sh          # the release branches: 5mbs on the forks, main on the others
./build.sh                  # about 50 minutes from nothing
docker compose up -d
```

About two and a half minutes later, open <http://localhost:3050/> and press **Play** on the service. The application provider is
at <http://localhost:8091/> (login `admin` / `testtoken123`) and the media origin serves
<http://localhost:3004/tv_1_live/manifest.mpd>. Stop with:

```bash
docker compose down -v
```

Until the development branches are merged into the release branches, build them instead:

```bash
MBS_BRANCHES=development ./fetch-sources.sh
TAG=development ./build.sh
TAG=development docker compose up -d
```

`DEMO_CHANNELS` limits the channels of `channels.json` the media origin encodes (default `mwc-tv-1`).

## What runs

| Container | Image | Built from |
|---|---|---|
| `nrf`, `ausf`, `udm`, `udr`, `pcf`, `nssf`, `bsf`, `smf`, `upf`, `amf` | `open5gs` (one image, one function per container) | open5gs, `5mbs` |
| `mbsf`, `mbstf` | `mbsf`, `mbstf` | rt-mbs-function, rt-mbs-transport-function, `main` |
| `media-origin` | `media-origin` | rt-media-origin, `main`, with the configuration and the live encoders of this repository |
| `gnb`, `ue` | `gnb`, `ue` | srsRAN_Project_mbs, srsRAN_4G_mbs, `5mbs` |
| `client`, `application` | `client`, `application` (in the namespace of `ue`) | rt-mbs-client, rt-mbs-application, `main` |
| `provider` | `provider` | rt-mbs-application-provider, `main` |
| `db`, `subscriber` | `mongo:7.0` | the UE's subscriber is added once, with `open5gs-dbctl` of the open5gs source |
| `provision` | `media-origin` | creates the MBS User Service and its Ingest Session, and asks the client to join it |

The containers share the network `10.44.44.0/24`. The configurations are in `configs/`; they are those the demo generates, with
the addresses of the containers.

## Troubleshooting

- A port is taken (3050, 3004 or 8091): stop what uses it; the Broadcast demo of the host uses the same ports.
- `docker compose logs <service>` shows one container; a container that exited shows why.
- The UE does not attach on a machine that is busy: the ZeroMQ radio misses its deadlines. Stop other work, and run
  `docker compose down -v` and `docker compose up -d` again.
