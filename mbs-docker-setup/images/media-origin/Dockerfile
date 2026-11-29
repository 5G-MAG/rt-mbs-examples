# syntax=docker/dockerfile:1
# The media origin of the Broadcast demo: rt-media-origin with the configuration, the scripts and the looping live
# encoders of this repository (private; the sources are in src/ and examples/, put there by fetch-sources.sh).

FROM node:22-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl jq python3 ffmpeg fontconfig fonts-freefont-ttf procps socat tini \
    && rm -rf /var/lib/apt/lists/*
# The layout the demo scripts expect (README, section 2): REPOS_ROOT=/opt/repos
COPY src /opt/repos/rt-media-origin
WORKDIR /opt/repos/rt-media-origin
RUN npm install --omit=dev --no-audit --no-fund
COPY examples/media-origin /opt/repos/rt-mbs/rt-mbs-examples/media-origin
COPY examples/scripts/mbs-broadcast-demo /opt/repos/rt-mbs/rt-mbs-examples/scripts/mbs-broadcast-demo
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY docker-provision.sh /usr/local/bin/docker-provision.sh
ENV REPOS_ROOT=/opt/repos MEDIA_HOST=media-origin MEDIA_PORT=3004
EXPOSE 3004
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
