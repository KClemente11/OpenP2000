#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# hantro-decode-test.sh - decode an H.264 file with the MAINLINE Hantro G1
# V4L2 stateless decoder (GStreamer v4l2slh264dec) and write one CRC line per
# decoded NV12 picture (same format as clip.crc: "crc N XXXXXXXX").
#
# Run inside the stick root:   p2000-root /path/hantro-decode-test.sh IN.h264 OUT.crc [nv12crc]
#
#   IN.h264   Annex-B H.264 elementary stream
#   OUT.crc   CRC list to write (the only file written besides /tmp scratch)
#   nv12crc   static binary, default: nv12crc next to this script, then PATH
#
# Environment overrides:
#   W, H           visible size, default 1280 480
#   STRIDE, SLICE  input row bytes / luma rows, only if the decoder output is
#                  padded (see below); passed to nv12crc --stride/--sliceheight
#   DRIVER         V4L2 driver name to look for, default hantro-vpu
#   GST_EXTRA      extra gst-launch-1.0 options (e.g. "--gst-debug=v4l2codecs:4")
#
# Never loads/unloads modules. Writes only OUT.crc and files under /tmp.
#
# PIPELINE CHOICE
#   filesrc ! h264parse ! v4l2slh264dec ! videoconvert
#     ! video/x-raw,format=NV12,width=W,height=H ! fdsink fd=3
# - Plain video/x-raw caps (no memory:DMABuf feature) force system memory, so
#   fdsink can map the buffer; videoconvert sits in between so a decoder that
#   offers a different format or a DMABuf-only src gets a legal conversion path
#   (when the formats already match it is passthrough: no copy, no repack).
# - fdsink/filesink write the raw buffer memory, NOT a repacked image. If the
#   decoder's buffer has stride padding or a sliceheight above H, those bytes
#   land in the stream and the frame size no longer equals W*H*3/2. We do not
#   hide that with a repacking element (videoconvert/videoscale/videocrop are
#   all passthrough for identical caps, so they do not reliably repack).
#   Instead the script checks the byte count: a total that is not
#   frames*W*H*3/2 is reported as PADDED/size mismatch, and the run can be
#   repeated with STRIDE=/SLICE= so nv12crc crops the rows itself. For 1280x480
#   on G1 (16-line aligned, width 1280 = multiple of 16) none is expected.
# - The frame stream goes on fd 3 (a FIFO in /tmp read by nv12crc), never
#   stdout, and gst-launch runs with -q, so status text cannot mix into it.
#   gst-launch's own exit status is checked separately from nv12crc's.

set -u

IN=${1:-}
OUT=${2:-}
CRC=${3:-}
W=${W:-1280}
H=${H:-480}
DRIVER=${DRIVER:-hantro-vpu}

die() { echo "FAIL: $*" >&2; exit 1; }
say() { echo "== $*"; }

[ -n "$IN" ] && [ -n "$OUT" ] || die "usage: $0 IN.h264 OUT.crc [path/to/nv12crc]"
[ -r "$IN" ] || die "input file not readable: $IN"
: > "$OUT" 2>/dev/null || die "cannot write output file: $OUT"

if [ -z "$CRC" ]; then
	d=$(dirname -- "$0")
	if [ -x "$d/nv12crc" ]; then CRC=$d/nv12crc
	else CRC=$(command -v nv12crc) || die "nv12crc binary not found (give it as 3rd argument)"; fi
fi
[ -x "$CRC" ] || die "nv12crc not executable: $CRC"

for t in v4l2-ctl gst-launch-1.0 gst-inspect-1.0 mkfifo; do
	command -v "$t" >/dev/null 2>&1 || die "missing tool: $t (stick root package: v4l-utils / gstreamer1.0-tools / coreutils)"
done

# --- 1. find the hantro video + media nodes by driver name ---------------
say "locating $DRIVER devices"
VID= MEDIA=
for v in /dev/video*; do
	[ -c "$v" ] || continue
	drv=$(v4l2-ctl -d "$v" --info 2>/dev/null | sed -n 's/^[[:space:]]*Driver name[[:space:]]*:[[:space:]]*//p' | head -n1)
	[ "$drv" = "$DRIVER" ] && { VID=$v; break; }
done
[ -n "$VID" ] || die "no /dev/video* with driver '$DRIVER' (is hantro-vpu loaded and did it probe? check dmesg and /sys/class/video4linux/*/name)"
# media node: sysfs link from the video node's device
vn=${VID#/dev/}
for m in /sys/class/video4linux/$vn/device/media*; do
	[ -e "$m" ] && { MEDIA=/dev/$(basename "$m"); break; }
done
if [ -z "$MEDIA" ] && command -v media-ctl >/dev/null 2>&1; then
	for m in /dev/media*; do
		[ -c "$m" ] || continue
		media-ctl -d "$m" -p 2>/dev/null | grep -q "driver[[:space:]]*$DRIVER" && { MEDIA=$m; break; }
	done
fi
[ -n "$MEDIA" ] && [ -c "$MEDIA" ] || die "video node $VID found but no matching /dev/media* node (stateless decoding needs the media request API)"
echo "video: $VID"
echo "media: $MEDIA"

# --- 2. what the driver advertises ---------------------------------------
say "v4l2-ctl --info / --all"
v4l2-ctl -d "$VID" --all 2>&1 | head -n 60
say "OUTPUT (bitstream) formats"
v4l2-ctl -d "$VID" --list-formats-out 2>&1
say "CAPTURE (picture) formats"
v4l2-ctl -d "$VID" --list-formats 2>&1
v4l2-ctl -d "$VID" --list-formats-out 2>&1 | grep -qi 'S264\|H264' ||
	die "driver does not advertise a stateless H.264 slice OUTPUT format (S264)"

# --- 3. GStreamer sees the element ---------------------------------------
say "gst-inspect-1.0 v4l2slh264dec"
gst-inspect-1.0 v4l2slh264dec >/tmp/hantro-inspect.$$ 2>&1 ||
	{ cat /tmp/hantro-inspect.$$; rm -f /tmp/hantro-inspect.$$; die "GStreamer has no v4l2slh264dec (gstreamer1.0-plugins-bad v4l2codecs, libgudev, and a /dev/media* node must exist when the registry is built; try: rm -rf ~/.cache/gstreamer-1.0 /root/.cache/gstreamer-1.0 and rerun)"; }
grep -E 'Long-name|Factory Details|Rank' /tmp/hantro-inspect.$$ | head -n 4
rm -f /tmp/hantro-inspect.$$
for e in filesrc h264parse videoconvert fdsink; do
	gst-inspect-1.0 "$e" >/dev/null 2>&1 || die "GStreamer element missing: $e"
done

# --- 4. decode -----------------------------------------------------------
CRCARGS="$W $H"
[ -n "${STRIDE:-}" ] && CRCARGS="$CRCARGS --stride $STRIDE"
[ -n "${SLICE:-}" ] && CRCARGS="$CRCARGS --sliceheight $SLICE"
# The mainline hantro H.264 capture buffer is the NV12 picture followed by the
# decoder's motion-vector storage (64 bytes per 16x16 macroblock + 32), and
# fdsink writes the whole buffer. Seen on the unit 2026-11-22: 1075232 bytes
# per picture at 1280x480. TRAILER overrides the computed value (0 = none).
: "${TRAILER:=$(( (W / 16) * (H / 16) * 64 + 32 ))}"
[ "$TRAILER" -gt 0 ] && CRCARGS="$CRCARGS --trailer $TRAILER"

FIFO=/tmp/hantro-frames.$$
ERR=/tmp/hantro-nv12crc.$$.err
GSTERR=/tmp/hantro-gst.$$.err
cleanup() { rm -f "$FIFO" "$ERR" "$GSTERR"; }
trap cleanup EXIT INT TERM
mkfifo "$FIFO" || die "mkfifo $FIFO failed"

PIPE="filesrc location=$IN ! h264parse ! v4l2slh264dec ! videoconvert ! video/x-raw,format=NV12,width=$W,height=$H ! fdsink fd=3"
say "pipeline: gst-launch-1.0 -q $PIPE"
# shellcheck disable=SC2086
"$CRC" $CRCARGS < "$FIFO" > "$OUT" 2> "$ERR" &
CRCPID=$!
t0=$(date +%s.%N 2>/dev/null || date +%s)
# fd 3 -> fifo; stdout of gst-launch goes to /dev/null so nothing can mix in
# shellcheck disable=SC2086
gst-launch-1.0 -q ${GST_EXTRA:-} \
	filesrc location="$IN" ! h264parse ! v4l2slh264dec ! videoconvert \
	! "video/x-raw,format=NV12,width=$W,height=$H" ! fdsink fd=3 \
	3> "$FIFO" > /dev/null 2> "$GSTERR"
GSTRC=$?
t1=$(date +%s.%N 2>/dev/null || date +%s)
wait "$CRCPID"
CRCRC=$?

elapsed=$(awk "BEGIN{printf \"%.2f\", $t1-$t0}" 2>/dev/null || echo "?")
[ "$GSTRC" -eq 0 ] || { echo "--- gst-launch stderr ---" >&2; cat "$GSTERR" >&2; die "gst-launch-1.0 exited $GSTRC (negotiation or decode error; see above)"; }
[ "$CRCRC" -eq 0 ] || { cat "$ERR" >&2; die "nv12crc exited $CRCRC"; }
[ -s "$GSTERR" ] && { echo "--- gst-launch stderr ---"; cat "$GSTERR"; }

cat "$ERR"
frames=$(wc -l < "$OUT" | tr -d ' ')
bytes=$(sed -n 's/.* frames, \([0-9]*\) bytes.*/\1/p' "$ERR")
say "result"
echo "frames:  $frames"
echo "elapsed: ${elapsed}s (gst-launch wall time, includes start-up)"
echo "crc file: $OUT"
exp=$(( W * H * 3 / 2 + TRAILER ))
if [ "$frames" -eq 0 ]; then
	die "no complete frames reached nv12crc: decoder output is not ${W}x${H} NV12 or is smaller than one frame"
fi
if [ -n "$bytes" ] && [ "$bytes" -ne $(( frames * exp )) ]; then
	echo "WARNING: $bytes bytes for $frames frames; a tightly packed ${W}x${H} NV12 frame is $exp bytes." >&2
	echo "         Output looks padded or partial. Find the real stride/sliceheight (GST_EXTRA=--gst-debug=v4l2codecs:5, or v4l2-ctl --get-fmt-video while decoding) and rerun with STRIDE=... SLICE=..." >&2
fi
echo "compare: diff $OUT clip.crc && echo MATCH"
