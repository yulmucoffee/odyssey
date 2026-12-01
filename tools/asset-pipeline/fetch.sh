#!/bin/sh
# Downloads raw open-source inputs into raw/ (gitignored). Resumable.
set -e
cd "$(dirname "$0")" && mkdir -p raw && cd raw
B=https://svs.gsfc.nasa.gov/vis/a000000
get() { for i in 1 2 3 4 5; do curl -sSfL -C - --retry 3 -o "$2" "$1" && return 0; sleep $((i*2)); done; return 1; }
get $B/a004700/a004720/lroc_color_16bit_srgb_4k.tif lroc_color_16bit_srgb_4k.tif
get $B/a004700/a004720/ldem_16.tif ldem_16.tif
get $B/a004800/a004851/starmap_2020_4k.exr starmap_2020_4k.exr
get $B/a004800/a004851/hiptyc_2020_4k.exr hiptyc_2020_4k.exr
get https://raw.githubusercontent.com/astronexus/HYG-Database/main/hyg/CURRENT/hygdata_v41.csv hyg_v41.csv
ls -la
