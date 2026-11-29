#!/bin/bash
# Puts the source of every image in images/<image>/src, from the 5G-MAG repositories, with your own git credentials (several of
# the repositories are private). The release branches by default: 5mbs on the forks, main on the others.
#
#   ./fetch-sources.sh                          the release branches
#   MBS_BRANCHES=development ./fetch-sources.sh   the development branches, until they are merged (README of the Broadcast demo,
#                                               section 5): the three wraps of the MBSF and the MBSTF are pointed at them too
#   GITHUB_BASE=git@github.com:5G-MAG ./fetch-sources.sh   to clone over SSH
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
BASE="${GITHUB_BASE:-https://github.com/5G-MAG}"
if [ "${MBS_BRANCHES:-release}" = development ]; then FORK=5mbs-development RT=development PINS=1; else FORK=5mbs RT=main PINS=0; fi
export GIT_TERMINAL_PROMPT=0 GIT_LFS_SKIP_SMUDGE=1

fetch() { # image repository branch
    rm -rf "images/$1/src"
    git clone --quiet --depth 1 --recurse-submodules --shallow-submodules --branch "$3" "$BASE/$2.git" "images/$1/src"
    echo "$1: $2 $3 $(git -C "images/$1/src" rev-parse --short=10 HEAD)"
}
fetch open5gs     open5gs                     "$FORK"
fetch gnb         srsRAN_Project_mbs          "$FORK"
fetch ue          srsRAN_4G_mbs               "$FORK"
fetch mbsf        rt-mbs-function             "$RT"
fetch mbstf       rt-mbs-transport-function   "$RT"
fetch client      rt-mbs-client               "$RT"
fetch application rt-mbs-application          "$RT"
fetch provider    rt-mbs-application-provider "$RT"
fetch media-origin rt-media-origin            "$RT"

if [ "$PINS" = 1 ]; then
    sed -i 's/^revision = 5mbs$/revision = 5mbs-development/' images/mbsf/src/subprojects/open5gs.wrap
    sed -i 's/^revision = main$/revision = development/'      images/mbsf/src/subprojects/rt-5gc-service-consumers.wrap
    sed -i 's/^revision = main$/revision = development/'      images/mbstf/src/subprojects/rt-libflute.wrap
fi

# The media origin image also carries the configuration and the scripts of the demo, from this repository
rm -rf images/media-origin/examples
mkdir -p images/media-origin/examples/scripts
cp -rL ../media-origin images/media-origin/examples/media-origin
cp -rL ../scripts/mbs-broadcast-demo images/media-origin/examples/scripts/mbs-broadcast-demo
rm -rf images/media-origin/examples/scripts/mbs-broadcast-demo/run images/media-origin/examples/scripts/mbs-broadcast-demo/local.env
# what a demo run generated under public/ is not part of the image
find images/media-origin/examples/media-origin/public -mindepth 1 -type d -prune -exec rm -rf {} +
