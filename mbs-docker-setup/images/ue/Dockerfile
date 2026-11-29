# syntax=docker/dockerfile:1
# The UE, built from srsRAN_4G_mbs (private; the source is in src/, put there by fetch-sources.sh).

ARG UBUNTU_VERSION=24.04

FROM ubuntu:${UBUNTU_VERSION} AS build
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git build-essential cmake pkg-config libfftw3-dev libmbedtls-dev libboost-program-options-dev \
      libconfig++-dev libsctp-dev libzmq3-dev libcpprest-dev libssl-dev \
    && rm -rf /var/lib/apt/lists/*
COPY src /src/srsRAN_4G_mbs
WORKDIR /src/srsRAN_4G_mbs
RUN cmake -S . -B build -DENABLE_SRSEPC=OFF -DENABLE_SRSENB=OFF -DENABLE_GUI=OFF -DCMAKE_CXX_FLAGS="-Wno-error=array-bounds" \
    && cmake --build build -j"$(nproc)" --target srsue srsran_rf_zmq

FROM ubuntu:${UBUNTU_VERSION} AS runtime
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      libfftw3-single3 libfftw3-double3 libmbedtls14t64 libmbedx509-1t64 libmbedcrypto7t64 libboost-program-options1.83.0 \
      libconfig++9v5 libsctp1 libzmq5 libcpprest2.10 libssl3t64 iproute2 iputils-ping dnsutils tini \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /src/srsRAN_4G_mbs/build/srsue/src/srsue /usr/local/bin/srsue
COPY --from=build /src/srsRAN_4G_mbs/build/lib/src/phy/rf/libsrsran_rf.so.0 /src/srsRAN_4G_mbs/build/lib/src/phy/rf/libsrsran_rf_zmq.so /usr/local/lib/
RUN ldconfig && ! ldd /usr/local/bin/srsue | grep 'not found'
ENTRYPOINT ["/usr/bin/tini", "--", "srsue"]
