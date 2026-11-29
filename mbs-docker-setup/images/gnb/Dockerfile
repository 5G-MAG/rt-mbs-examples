# syntax=docker/dockerfile:1
# The gNB, built from srsRAN_Project_mbs (private; the source is in src/, put there by fetch-sources.sh).

ARG UBUNTU_VERSION=24.04

FROM ubuntu:${UBUNTU_VERSION} AS build
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git cmake make gcc g++ pkg-config libfftw3-dev libmbedtls-dev libsctp-dev \
      libyaml-cpp-dev libzmq3-dev \
    && rm -rf /var/lib/apt/lists/*
COPY src /src/srsRAN_Project_mbs
WORKDIR /src/srsRAN_Project_mbs
RUN cmake -S . -B build -DENABLE_ZEROMQ=ON -DCMAKE_BUILD_TYPE=Release \
    && cmake --build build -j"$(nproc)" --target gnb

FROM ubuntu:${UBUNTU_VERSION} AS runtime
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      libfftw3-single3 libfftw3-double3 libmbedtls14t64 libmbedx509-1t64 libmbedcrypto7t64 libsctp1 libyaml-cpp0.8 libzmq5 \
      iproute2 dnsutils tini \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /src/srsRAN_Project_mbs/build/apps/gnb/gnb /usr/local/bin/gnb
RUN ! ldd /usr/local/bin/gnb | grep 'not found'
ENTRYPOINT ["/usr/bin/tini", "--", "gnb"]
