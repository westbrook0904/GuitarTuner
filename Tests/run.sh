#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
"${CC:-cc}" -std=c11 -O2 -Wall -Wextra -I"$root/DSP" -I"$root/Vendor/KissFFT" \
  "$root/Tests/test_dsp.c" "$root/DSP/Tuner.c" "$root/DSP/BeatClock.c" \
  "$root/Vendor/KissFFT/kiss_fft.c" -lm -o "$build/test_dsp"
"$build/test_dsp"
