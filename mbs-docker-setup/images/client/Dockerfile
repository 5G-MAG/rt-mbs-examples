# syntax=docker/dockerfile:1
# The MBS Client, built from rt-mbs-client (private; the source is in src/, put there by fetch-sources.sh).

ARG UBUNTU_VERSION=24.04

FROM ubuntu:${UBUNTU_VERSION} AS build
ARG DEBIAN_FRONTEND=noninteractive
# The packages of the demo README, section 1 (rt-mbs-client needs several that only another package pulls in)
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git ninja-build build-essential meson cmake pkg-config flex bison libsctp-dev libgnutls28-dev \
      libgcrypt-dev libssl-dev libidn11-dev libmongoc-dev libbson-dev libyaml-dev libnghttp2-dev libmicrohttpd-dev \
      libcurl4-gnutls-dev libtins-dev libtalloc-dev libpcre2-dev uuid-dev libcpprest-dev libfftw3-dev libmbedtls-dev \
      libboost-program-options-dev libconfig++-dev libzmq3-dev libspdlog-dev libtinyxml2-dev libgmime-3.0-dev \
      libyaml-cpp-dev libglibmm-2.4-dev python3 \
    && rm -rf /var/lib/apt/lists/*
COPY src /src/rt-mbs-client
WORKDIR /src/rt-mbs-client
RUN mkdir -p build && cd build && cmake -GNinja .. && ninja

FROM ubuntu:${UBUNTU_VERSION} AS runtime
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      libssl3t64 libcpprest2.10 libspdlog1.12 libtinyxml2-10 libgmime-3.0-0t64 libyaml-cpp0.8 libboost-program-options1.83.0 \
      libconfig++9v5 libnl-3-200 iproute2 curl libcurl3t64-gnutls tini \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /src/rt-mbs-client/build/mbs-client /usr/local/bin/mbs-client
RUN ! ldd /usr/local/bin/mbs-client | grep 'not found'
ENTRYPOINT ["/usr/bin/tini", "--", "mbs-client"]
