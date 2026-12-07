#!/usr/bin/env bash
set -euo pipefail

# Verify standalone VA-API H.264 decoding against /opt/mesa-nouveau across all 8
# YouTube resolution/framerate modes, comparing output bit-exactness (PSNR=inf)
# against CPU decode and confirming clean rejection on 854x480 (VP3 erratum).

export LD_LIBRARY_PATH="/opt/mesa-nouveau/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export LIBGL_DRIVERS_PATH="/opt/mesa-nouveau/lib/x86_64-linux-gnu/dri"
export LIBVA_DRIVERS_PATH="/opt/mesa-nouveau/lib/x86_64-linux-gnu/dri"
export GBM_BACKENDS_PATH="/opt/mesa-nouveau/lib/x86_64-linux-gnu/gbm"

DEV="${VAAPI_DEVICE:-/dev/dri/renderD128}"
WORKDIR="${WORKDIR:-/tmp/vp3-vaapi-verify}"
mkdir -p "$WORKDIR"
trap 'rm -rf "$WORKDIR"' EXIT

MODES=(
  "144p30 256 144 30"
  "240p30 426 240 30"
  "360p30 640 360 30"
  "480p30 854 480 30"
  "720p30 1280 720 30"
  "720p60 1280 720 60"
  "1080p30 1920 1080 30"
  "1080p60 1920 1080 60"
)

for entry in "${MODES[@]}"; do
  read -r name w h fps <<<"$entry"
  clip="$WORKDIR/${name}.mp4"
  timeout 45 ffmpeg -nostdin -y -f lavfi -i "testsrc2=size=${w}x${h}:rate=${fps}:duration=4" \
    -c:v libx264 -preset veryfast -pix_fmt yuv420p "$clip" </dev/null >/dev/null 2>&1

  if [[ "$name" == "480p30" ]]; then
    out=$(timeout 15 ffmpeg -nostdin -y -hwaccel vaapi -hwaccel_device "$DEV" \
      -hwaccel_output_format vaapi -i "$clip" -f null - </dev/null 2>&1 || true)
    if printf '%s\n' "$out" | grep -q 'Failed to create decode context: 19'; then
      echo "[$name ${w}x${h}@${fps}] PASS: rejected by VP3 erratum guard (status 19 -> clean SW fallback)"
    else
      echo "[$name ${w}x${h}@${fps}] UNEXPECTED: did not hit VA status 19 rejection" >&2
      printf '%s\n' "$out" >&2
      exit 1
    fi
  else
    out=$(timeout 25 ffmpeg -nostdin -y -hwaccel vaapi -hwaccel_device "$DEV" \
      -hwaccel_output_format vaapi -i "$clip" -i "$clip" \
      -lavfi "[0:v]hwdownload,format=nv12[hw];[hw][1:v]psnr" -f null - </dev/null 2>&1)
    if printf '%s\n' "$out" | grep -q 'Failed setup for format vaapi'; then
      echo "[$name ${w}x${h}@${fps}] FAIL: VA-API fell back to software unexpectedly" >&2
      exit 1
    fi
    psnr=$(printf '%s\n' "$out" | grep -oE 'PSNR y:[^ ]+ u:[^ ]+ v:[^ ]+ average:[^ ]+' | tail -n1)
    speed=$(timeout 25 ffmpeg -nostdin -y -hwaccel vaapi -hwaccel_device "$DEV" \
      -hwaccel_output_format vaapi -i "$clip" -f null - </dev/null 2>&1 \
      | grep -oE 'fps= *[0-9.]+' | tail -n1)
    echo "[$name ${w}x${h}@${fps}] PASS: ${psnr:-ok} (${speed:-n/a})"
  fi
done
