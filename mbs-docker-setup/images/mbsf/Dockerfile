# syntax=docker/dockerfile:1
# The MBS Function, built from rt-mbs-function.

ARG UBUNTU_VERSION=24.04

FROM ubuntu:${UBUNTU_VERSION} AS build
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git ninja-build build-essential meson cmake pkg-config flex bison python3 python3-pip pipx \
      g++-14 gcc-14 default-jdk curl wget jq util-linux-extra mm-common \
      libsctp-dev libgnutls28-dev libgcrypt-dev libssl-dev libidn11-dev libmongoc-dev libbson-dev libyaml-dev \
      libnghttp2-dev libmicrohttpd-dev libcurl4-gnutls-dev libtins-dev libtalloc-dev libpcre2-dev uuid-dev \
      libglibmm-2.4-dev libspdlog-dev libtinyxml2-dev libconfig++-dev libboost-program-options-dev libxml2-dev \
    && rm -rf /var/lib/apt/lists/*
# The MBSF needs GCC 14 (std::chrono::parse) and Meson 1.4 or later; Ubuntu 24.04 has GCC 13 and Meson 1.3.2.
RUN PIPX_HOME=/opt/pipx PIPX_BIN_DIR=/usr/local/bin pipx install meson
ENV CC=gcc-14 CXX=g++-14
COPY src /src/rt-mbs-function
WORKDIR /src/rt-mbs-function
RUN meson setup build --prefix /usr --sysconfdir /etc --localstatedir /var && meson compile -C build \
    && DESTDIR=/install meson install -C build \
    && mkdir -p /install/etc/open5gs && cp build/src/mbsf/mbsf.yaml /install/etc/open5gs/mbsf.yaml \
    && rm -f /install/usr/bin/open5gs-[a-ln-z]*

FROM ubuntu:${UBUNTU_VERSION} AS runtime
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      libglibmm-2.4-1t64 libsctp1 libgnutls30t64 libgcrypt20 libssl3t64 libidn12 libmongoc-1.0-0t64 libbson-1.0-0t64 \
      libyaml-0-2 libnghttp2-14 libmicrohttpd12t64 libcurl3t64-gnutls libtins4.5 libtalloc2 libpcre2-16-0 \
      libboost-program-options1.83.0 libspdlog1.12 libtinyxml2-10 libconfig++9v5 libxml2 iproute2 dnsutils tini \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /install/ /
RUN ldconfig && ! ldd /usr/bin/open5gs-mbsfd | grep 'not found'
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/bin/open5gs-mbsfd"]
