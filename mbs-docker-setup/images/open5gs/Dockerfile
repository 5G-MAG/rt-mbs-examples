# syntax=docker/dockerfile:1
# Every network function of the 5G Core, built from the 5G-MAG open5gs fork (the MB-SMF, the MB-UPF and the
# MBS-aware AMF are in it). One image: a container runs one function, chosen by its entrypoint, for example
# `open5gs-amfd`. The source is in src/, put there by fetch-sources.sh.

ARG UBUNTU_VERSION=24.04

FROM ubuntu:${UBUNTU_VERSION} AS build
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git ninja-build build-essential meson cmake pkg-config flex bison python3 \
      libsctp-dev libgnutls28-dev libgcrypt-dev libssl-dev libidn11-dev libmongoc-dev libbson-dev libyaml-dev \
      libnghttp2-dev libmicrohttpd-dev libcurl4-gnutls-dev libtins-dev libtalloc-dev libpcre2-dev uuid-dev \
    && rm -rf /var/lib/apt/lists/*
COPY src /src/open5gs
WORKDIR /src/open5gs
RUN meson setup build --prefix=/opt/open5gs --sysconfdir=/etc \
    && ninja -C build && ninja -C build install

FROM ubuntu:${UBUNTU_VERSION} AS runtime
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      libsctp1 libgnutls30t64 libgcrypt20 libssl3t64 libidn12 libmongoc-1.0-0t64 libbson-1.0-0t64 libyaml-0-2 \
      libnghttp2-14 libmicrohttpd12t64 libcurl3t64-gnutls libtins4.5 libtalloc2 libpcre2-8-0 libuuid1 \
      iproute2 iptables ethtool iputils-ping dnsutils tini \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /opt/open5gs /opt/open5gs
# the home network keys of the UDM (the demo's udm.yaml points at them)
COPY --from=build /src/open5gs/build/configs/open5gs/hnet /etc/open5gs/hnet
ENV PATH=/opt/open5gs/bin:$PATH
RUN echo /opt/open5gs/lib/x86_64-linux-gnu > /etc/ld.so.conf.d/open5gs.conf && ldconfig \
    && ! ldd /opt/open5gs/bin/open5gs-*d | grep 'not found'
ENTRYPOINT ["/usr/bin/tini", "--"]
