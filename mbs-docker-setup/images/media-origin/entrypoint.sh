#!/bin/bash
# Starts the media origin of the Broadcast demo in a container: the DASH package the carousel is built from, rt-media-origin
# serving it, and one looping live encoder per channel (DEMO_CHANNELS limits them, as in the demo).
set -euo pipefail
cd "$REPOS_ROOT/rt-mbs/rt-mbs-examples/scripts/mbs-broadcast-demo"
source ./env.sh
source ./lib.sh
ensure_dirs

# A generated test pattern, unless a package is mounted at $MWC_CONTENT_ROOT/$DEMO_STREAM (the README, section 4)
if [[ ! -d "$MWC_CONTENT_ROOT/$DEMO_STREAM" ]]; then
    log "no DASH package at $MWC_CONTENT_ROOT/$DEMO_STREAM, generating a test pattern"
    mkdir -p "$MWC_CONTENT_ROOT/$DEMO_STREAM"
    (cd "$MWC_CONTENT_ROOT/$DEMO_STREAM" && ffmpeg -y -loglevel error -f lavfi -i testsrc2=size=1280x720:rate=25 \
        -f lavfi -i sine=frequency=440:sample_rate=48000 -t 30 \
        -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 50 -keyint_min 50 -sc_threshold 0 \
        -c:a aac -b:a 128k -shortest \
        -f dash -seg_duration 2 -use_template 1 -use_timeline 1 manifest.mpd)
fi

./03-start-media-server.sh

while IFS=$'\t' read -r ch_id ch_stream ch_source ch_type ch_vbr; do
    log "encoder $ch_id -> $ch_stream"
    LIVE_SOURCE_MEDIA="$CONTENT_ROOT/$ch_source" LIVE_STREAM_NAME="$ch_stream" \
        LIVE_TYPE="$ch_type" LIVE_VIDEO_BITRATE="$ch_vbr" LIVE_SEG_DURATION="${LIVE_SEG_DURATION:-5}" \
        nohup ./live-encoder.sh > "$LOG_DIR/live-encoder-$ch_id.log" 2>&1 &
done < <(channel_rows)

exec tail -n +1 -F "$LOG_DIR"/media-server.log "$LOG_DIR"/live-encoder-*.log
