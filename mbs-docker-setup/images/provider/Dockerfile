# syntax=docker/dockerfile:1
# rt-mbs-application-provider, built from its repository (private; the source is in src/, put there by fetch-sources.sh).

FROM node:22-bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl tini \
    && rm -rf /var/lib/apt/lists/*
COPY src /opt/rt-mbs-application-provider
WORKDIR /opt/rt-mbs-application-provider
RUN npm install --omit=dev --no-audit --no-fund
ENTRYPOINT ["/usr/bin/tini", "--", "npm", "start"]
