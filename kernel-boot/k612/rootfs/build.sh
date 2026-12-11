#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build the stick root filesystem for the Linux 6.12 spike: a Debian 13
# (trixie) armhf userspace with what LIVI's stack needs beyond the kernel
# (GStreamer 1.26 with the V4L2 stateless codec elements, BlueZ, D-Bus,
# PipeWire with its PulseAudio server, ALSA and V4L2 tools), as one squashfs
# image to copy to the USB stick:
#
#   kernel-boot/build/k612/rootfs/p2000-root.sqsh   (+ packages.txt, sha256)
#
# The spike's init mounts it read-only under a RAM overlay at /newroot when
# the file is in the stick's top directory; `p2000-root CMD...` runs a command
# inside it. Nothing here touches the unit.
#
# The LIVI application binaries (livi-core, livi-helperd, livi-gst-host, openp2000-keys) are
# installed into /opt/openp2000 when find-bins.sh finds them (artifacts of the fork's
# `platform/p2000/build.sh app`, $OPENP2000_BINS overrides), with their sha256 in
# /opt/openp2000/MANIFEST.sha256. The image builds without them. TO PUT NEW BINARIES IN:
# rebuild them in the fork, then run this script again (that is the only step).
#
# Packages come from snapshot.debian.org at the fixed time DEBIAN_SNAPSHOT (below), on the
# base image pinned by digest, so two builds install the same versions; DEBIAN_SNAPSHOT=none
# uses the live archive instead (versions of the build day). packages.txt records the exact
# versions that went in, and packages-source.txt (also in the image, /usr/share/doc/openp2000/
# debian-packages.txt) the source package and source version of each: keep both with every
# image that is given to someone else (SOURCE.md). SOURCE_DATE_EPOCH, when set, stamps every
# file of the squashfs and its creation time with that time (and is passed to the package
# scripts), so that equal inputs give a more nearly equal image; release/build-release.sh sets it.
#
# The image is trimmed after installation (trim.sh, run in the same container):
# GStreamer plugin files outside GST_KEEP_PLUGINS are deleted, then every
# shared library that no remaining ELF file needs is deleted. This removes
# FILES from installed packages; dpkg's database is left as installed so
# packages.txt still reports the versions. The unit's first registry scan loads
# every plugin from a slow stick, so fewer plugins is a shorter first start.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT="$HERE/../../build/k612/rootfs"
# debian:trixie-20261104-slim (the base of every stick root since 2026-11), the armhf image is picked from the index
BASE=${ROOTFS_BASE:-debian:trixie-20261104-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2}
# snapshot.debian.org time of the packages (the reference root d6c4ed38... was built from the live
# archive on 2026-11-24 about 22:00 UTC). Change it deliberately, then review rootfs-nand's
# trim-nand.list and removed-files.txt against the new root.
DEBIAN_SNAPSHOT=${DEBIAN_SNAPSHOT:-20261124T220000Z}
case $DEBIAN_SNAPSHOT in none | [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z) ;; *) echo "DEBIAN_SNAPSHOT is none or YYYYMMDDTHHMMSSZ" >&2; exit 1 ;; esac
SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-}
case $SOURCE_DATE_EPOCH in "" | *[!0-9]*) SOURCE_DATE_EPOCH= ;; esac
TOOLS=p2000-k419:0.3	# has mksquashfs 4.5 (-tar)
NAME=p2000-rootfs-build-$$
PKGS="gstreamer1.0-tools gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad
gstreamer1.0-pipewire gstreamer1.0-pulseaudio gstreamer1.0-alsa gstreamer1.0-plugins-base-apps
bluez dbus dbus-daemon pipewire pipewire-pulse wireplumber pulseaudio-utils alsa-utils
v4l-utils i2c-tools kmod udev iproute2 procps strace libgudev-1.0-0 ca-certificates
avahi-daemon avahi-utils rfkill wireless-regdb"

# ---- GStreamer plugin allow-list ------------------------------------------
# Plugin names as `gst-inspect-1.0` prints them; the file is libgst<name>.so.
# Everything else is deleted from the image. To add one: put its name here and
# rebuild (trim.sh fails if a listed plugin is not installed; if it comes from
# a package not in PKGS, add the package too). To find a name:
#   gst-inspect-1.0 <element> | grep -E '^  (Name|Filename)'  (Filename is the
#   libgst<plugin>.so). Evidence for each entry: research/rootfs-gstreamer-trim.md
# H.265/HEVC: no software decoder may stay (LIVI would advertise HEVC to the
# phone), so de265, x265, nvcodec, va, openh264 ... are NOT listed. The kept
# parser/payloader plugins (videoparsersbad, rtp) contain h265parse and
# rtph265pay/depay but no decoder; v4l2codecs registers v4l2slh265dec only if
# a media device supports it (the Hantro G1 does not).
GST_KEEP_PLUGINS="
coreelements app typefindfunctions pbtypes
playback
videoparsersbad videoconvertscale videorate videofilter jpeg video4linux2 v4l2codecs
audioconvert audioresample audiorate volume audiomixer audiomixmatrix
pulseaudio alsa pipewire autodetect
opus opusparse rtp rtpmanager audioparsers faad
audiotestsrc videotestsrc
waylandsink kms
isomp4 mpegtsdemux adaptivedemux2 soup id3demux
fbdevsink
"

# Directories of the -bad plugins' GUI/GL dependencies that nothing remaining
# loads (their consumers, GTK/GdkPixbuf/libcaca/OpenNI2 and Mesa's GBM/EGL, are
# not used by any kept plugin: waylandsink/kms/v4l2codecs need only libwayland
# and libdrm). Deleted by trim.sh before the library analysis, which then drops
# the libraries (GTK, Mesa gallium, LLVM, z3, ...) only they needed.
DROP_PATHS="
/usr/lib/*-linux-gnu*/dri /usr/lib/*-linux-gnu*/gbm /usr/lib/*-linux-gnu*/caca
/usr/lib/*-linux-gnu*/OpenNI2 /usr/lib/*-linux-gnu*/gtk-3.0 /usr/lib/*-linux-gnu*/gdk-pixbuf-2.0
/usr/share/icons /usr/share/sounds /usr/share/fonts /usr/share/X11 /usr/share/gtk-3.0
/usr/share/themes /usr/share/pixmaps /usr/share/GConf
"
# Compression. xz with 256 KiB blocks made every page read back after an eviction cost a
# slow decompression on the Cortex-A5 (18 % of the CPU in a Siri capture, 2026-11-24:
# research/squashfs-refault-cpu.md). lz4 decompresses many times faster for a larger file
# on the stick; 64 KiB blocks bound the work per fault. Needs CONFIG_SQUASHFS_LZ4 in the
# kernel (the spike from 2026-11-24 on); SQSH_COMP="-comp xz" SQSH_BLOCK=262144 is the old
# form, SQSH_COMP="-comp zstd -Xcompression-level 19" the middle one.
SQSH_COMP=${SQSH_COMP:--comp lz4 -Xhc}
SQSH_BLOCK=${SQSH_BLOCK:-65536}
mkdir -p "$OUT"
BINS=$(sh "$HERE/find-bins.sh")
set --
# ---- Optional: slim FFmpeg AAC decoder (avdec_aac) --------------------------
# ffmpeg-slim/build.sh builds a minimal FFmpeg (AAC decoders only) and the matching
# libgstlibav.so as one tar (research/aac-decoder-ffmpeg.md). AAC_FFMPEG=auto (default)
# installs it when the tar exists, 1 requires it, 0 leaves it out. It only adds the
# element; the launcher keeps using faad until LIVI_AUDIO_AAC_DECODER=avdec_aac is set.
FFSLIM_TAR=${FFMPEG_SLIM_TAR:-$HERE/../../build/k612/ffmpeg-slim/ffmpeg-slim.tar}
AAC_FFMPEG=${AAC_FFMPEG:-auto}
if [ "$AAC_FFMPEG" != 0 ] && [ -f "$FFSLIM_TAR" ]; then
  echo "slim FFmpeg + gst-libav from $FFSLIM_TAR (AAC_FFMPEG=0 leaves it out)"
  GST_KEEP_PLUGINS="$GST_KEEP_PLUGINS libav"
  set -- -v "$FFSLIM_TAR":/p2000-ffslim.tar:ro
elif [ "$AAC_FFMPEG" = 1 ]; then
  echo "AAC_FFMPEG=1 but $FFSLIM_TAR is missing: run ffmpeg-slim/build.sh first" >&2; exit 1
fi
# ---- Call echo canceller (inert unless enabled) ------------------------------------------
# audio/aec3-spa/ builds the SPA plugin libspa-aec-p2000.so (sh audio/aec3-spa/build.sh);
# call-aec/ holds the PipeWire client config and the helper. They go in as
# /usr/lib/arm-linux-gnueabihf/spa-0.2/aec/libspa-aec-p2000.so, /etc/openp2000/call-aec.conf and
# /usr/local/sbin/openp2000-call-aec. Nothing runs until LIVI_CALL_MIC_HELPER / LIVI_CALL_MIC_DEVICE
# are set in /etc/openp2000/carplay.env (research/call-echo-cancel-ship.md). The plugin is pinned
# by SHA-256 (AEC_PLUGIN_SHA256 overrides the pin after a deliberate rebuild); AEC_CALL=0 leaves
# the three files out.
AEC_DIR=$HERE/../../../audio/aec3-spa
AEC_PLUGIN=${AEC_PLUGIN:-$AEC_DIR/build/libspa-aec-p2000.so}
# 29c550c2... (2026-12-12): the same 329,108-byte build from the committed sources, reproduced with
# the old and the snapshot-pinned builder image; the earlier pin 28d8e65f... (the build loaded on the
# unit) was not reproducible from them. Built, not confirmed on the car.
AEC_PLUGIN_SHA256=${AEC_PLUGIN_SHA256:-29c550c29148e86716afb00df9f8b1bf042c67e7e48b75fc3a8e208a424d8cfe}
if [ "${AEC_CALL:-1}" != 0 ]; then
  [ -f "$AEC_PLUGIN" ] || { echo "call echo canceller plugin missing: $AEC_PLUGIN (run sh audio/aec3-spa/build.sh, or AEC_CALL=0 to leave it out)" >&2; exit 1; }
  aec_sum=$(shasum -a 256 "$AEC_PLUGIN" | cut -d' ' -f1)
  [ "$aec_sum" = "$AEC_PLUGIN_SHA256" ] || { echo "$AEC_PLUGIN has SHA-256 $aec_sum, pinned $AEC_PLUGIN_SHA256 (AEC_PLUGIN_SHA256=... after a deliberate rebuild)" >&2; exit 1; }
  for f in openp2000-call-aec call-aec.conf; do
    [ -f "$AEC_DIR/call-aec/$f" ] || { echo "missing $AEC_DIR/call-aec/$f" >&2; exit 1; }
  done
  echo "call echo canceller: plugin $aec_sum + audio/aec3-spa/call-aec (inert until enabled in carplay.env)"
  set -- "$@" -v "$AEC_PLUGIN":/p2000-aec-plugin.so:ro -v "$(cd "$AEC_DIR/call-aec" && pwd)":/p2000-call-aec:ro
fi
if [ -n "$BINS" ]; then
  echo "LIVI binaries from $BINS go into /opt/openp2000"
  set -- "$@" -v "$BINS":/p2000-bins:ro
  # The OpenP2000 UI (framebuffer build, one static file) sits beside that directory. In the
  # image it costs no RAM; uploaded to the unit's tmpfs it held 19 MiB of 174 (2026-11-24).
  UIBIN=${OPENP2000_UI_BIN:-$BINS/../openp2000-ui-armv7}
  if [ -f "$UIBIN" ]; then
    echo "OpenP2000 UI from $UIBIN goes into /opt/openp2000/openp2000-ui"
    set -- "$@" -v "$UIBIN":/p2000-ui:ro
  fi
else
  echo "no LIVI binaries found (set OPENP2000_BINS): /opt/openp2000 will not exist; unit.sh carplay-612 uploads them" >&2
fi
# The OpenP2000 web page server (kernel-boot/k612/webui, sh webui/build-armv7.sh): one static 112 KB
# binary, /usr/lib/openp2000/openp2000-webui. Off until Settings > System > Web interface turns it on
# (research/webui-integration.md). Without the file the image has no web page and the setting is hidden.
# With it goes openp2000-testsignal, the page's test signal.
WEBUI_BIN=${OPENP2000_WEBUI_BIN:-$HERE/../webui/build/armv7/openp2000-webui}
if [ -f "$WEBUI_BIN" ]; then
  echo "web page server from $WEBUI_BIN goes into /usr/lib/openp2000/openp2000-webui"
  set -- "$@" -v "$WEBUI_BIN":/p2000-webui:ro
  # its test-signal tool (the same build): never the server without it
  TONE_BIN=${OPENP2000_TESTSIGNAL_BIN:-$HERE/../webui/build/armv7/openp2000-testsignal}
  [ -f "$TONE_BIN" ] || { echo "no $TONE_BIN (webui/build-armv7.sh)" >&2; exit 1; }
  set -- "$@" -v "$TONE_BIN":/p2000-testsignal:ro
else
  echo "no $WEBUI_BIN (webui/build-armv7.sh): the image has no web page" >&2
fi
# Licence notices for the image (/usr/share/doc/openp2000): the repository's notices, the
# source statement and the licence overview; the Debian packages' own copyright files are
# kept by the build below.
NOTICE_DIR=$(cd "$HERE/../../.." && pwd)
for f in THIRD-PARTY-NOTICES.md SOURCE.md LICENSING.md; do
  [ -f "$NOTICE_DIR/$f" ] || { echo "missing $NOTICE_DIR/$f (the image carries the licence notices)" >&2; exit 1; }
  set -- "$@" -v "$NOTICE_DIR/$f":/p2000-notices/$f:ro
done
docker image inspect "$TOOLS" >/dev/null 2>&1 || { echo "build $TOOLS first (kernel-boot/k419/build.sh)" >&2; exit 1; }
trap 'docker rm -f "$NAME" >/dev/null 2>&1 || true' EXIT
docker run --platform linux/arm/v7 --name "$NAME" -v "$HERE":/p2000-rootfs:ro "$@" \
  -e GST_KEEP_PLUGINS="$(echo $GST_KEEP_PLUGINS)" -e DROP_PATHS="$(set -f; echo $DROP_PATHS)" \
  -e DEBIAN_SNAPSHOT="$DEBIAN_SNAPSHOT" -e P2000_SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" "$BASE" sh -ec "
  export DEBIAN_FRONTEND=noninteractive
  [ -z \"\$P2000_SOURCE_DATE_EPOCH\" ] || export SOURCE_DATE_EPOCH=\$P2000_SOURCE_DATE_EPOCH
  if [ \"\$DEBIAN_SNAPSHOT\" != none ]; then
    printf 'Types: deb\\nURIs: http://snapshot.debian.org/archive/debian/%s\\nSuites: trixie trixie-updates\\nComponents: main\\nSigned-By: /usr/share/keyrings/debian-archive-keyring.pgp\\n\\nTypes: deb\\nURIs: http://snapshot.debian.org/archive/debian-security/%s\\nSuites: trixie-security\\nComponents: main\\nSigned-By: /usr/share/keyrings/debian-archive-keyring.pgp\\n' \\
      \$DEBIAN_SNAPSHOT \$DEBIAN_SNAPSHOT > /etc/apt/sources.list.d/debian.sources
    printf 'Acquire::Check-Valid-Until \\042false\\042;\\nAcquire::Retries \\0428\\042;\\nAcquire::http::Timeout \\04260\\042;\\n' > /etc/apt/apt.conf.d/80snapshot
  fi
  apt-get update -q
  apt-get install -y -q --no-install-recommends $(echo $PKGS)
  # the slim FFmpeg libraries and libgstlibav.so go in before trim.sh (it needs the plugin file to keep it)
  [ ! -f /p2000-ffslim.tar ] || tar -C / -xf /p2000-ffslim.tar
  sh /p2000-rootfs/trim.sh	# needs the apt lists (installs binutils for the analysis)
  # Configuration, the sudo stand-in, openp2000-services and openp2000-carplay (see files/ and research/rootfs-carplay-deps.md)
  cp -r /p2000-rootfs/files/. /
  chown -R root:root /etc/avahi /etc/bluetooth /etc/pipewire /etc/wireplumber /etc/systemd/system/bluetooth.service.d /usr/local/sbin /usr/local/bin
  chmod 0755 /usr/local/sbin/openp2000-services /usr/local/sbin/openp2000-carplay /usr/local/bin/sudo
  chown -R root:root /etc/openp2000
  if [ -f /p2000-aec-plugin.so ]; then
    install -m 0644 -o root -g root /p2000-aec-plugin.so /usr/lib/arm-linux-gnueabihf/spa-0.2/aec/libspa-aec-p2000.so
    install -m 0644 -o root -g root /p2000-call-aec/call-aec.conf /etc/openp2000/call-aec.conf
    install -m 0755 -o root -g root /p2000-call-aec/openp2000-call-aec /usr/local/sbin/openp2000-call-aec
  fi
  [ ! -f /p2000-webui ] || install -D -m 0755 -o root -g root /p2000-webui /usr/lib/openp2000/openp2000-webui
  [ ! -f /p2000-testsignal ] || install -D -m 0755 -o root -g root /p2000-testsignal /usr/lib/openp2000/openp2000-testsignal
  sh /p2000-rootfs/install-bins.sh	# /opt/openp2000 + MANIFEST.sha256, if the binaries are mounted
  mkdir -p /run /tmp
  apt-get clean
  rm -rf /var/lib/apt/lists/* /var/cache/apt/* /var/log/*.log /var/log/apt /root/.cache /usr/share/man/* /usr/share/locale/* /usr/share/info/*
  # Reproducible root, no shared id: the dbus package wrote a random machine id at install time
  # (the same on every unit, another on every build). An empty /etc/machine-id makes
  # openp2000-services create one at boot (dbus-uuidgen --ensure, then the /var/lib/dbus link).
  # ldconfig's aux-cache records inode numbers and times and is not used at run time.
  : > /etc/machine-id
  rm -f /var/lib/dbus/machine-id /var/cache/ldconfig/aux-cache
  # Licence notices stay in the image: every package's /usr/share/doc/<package>/copyright
  # (the licence texts they point to are in /usr/share/common-licenses, from base-files) and
  # the doc-directory symlinks some packages use to share one. Everything else under
  # /usr/share/doc goes. See SOURCE.md and THIRD-PARTY-NOTICES.md at the top of the repository.
  find /usr/share/doc -mindepth 2 ! -type d ! -name copyright -delete
  find /usr/share/doc -mindepth 1 -depth -type d -empty -delete
  ldconfig
  # Mount points the spike's init fills, and a marker it checks.
  mkdir -p /proc /sys /dev /run /tmp /mnt /lib/modules /lib/firmware
  echo 'p2000 stick root: Debian trixie armhf' > /etc/p2000-root
  dpkg-query -W -f='\${Package} \${Version}\n' > /packages.txt
  # The same record inside the image, with each binary package's source package and source
  # version (what to ask the Debian archive or snapshot.debian.org for), and the project's
  # notices for what is not a Debian package.
  mkdir -p /usr/share/doc/openp2000
  dpkg-query -W -f='\${binary:Package} \${Version} \${source:Package} \${source:Version}\n' > /usr/share/doc/openp2000/debian-packages.txt
  cp /usr/share/doc/openp2000/debian-packages.txt /packages-source.txt
  echo \$DEBIAN_SNAPSHOT > /usr/share/doc/openp2000/debian-snapshot.txt
  for f in THIRD-PARTY-NOTICES.md SOURCE.md LICENSING.md; do
    [ ! -f /p2000-notices/\$f ] || install -m 0644 -o root -g root /p2000-notices/\$f /usr/share/doc/openp2000/\$f
  done
  chmod 0644 /usr/share/doc/openp2000/debian-packages.txt /usr/share/doc/openp2000/debian-snapshot.txt
" > "$OUT/build.log" 2>&1 || { tail -n 30 "$OUT/build.log" >&2; exit 1; }
docker cp "$NAME:/packages.txt" "$OUT/packages.txt"
docker cp "$NAME:/packages-source.txt" "$OUT/packages-source.txt"
rm -f "$OUT/p2000-root.sqsh"
# /.dockerenv and the container's own resolver files do not belong in the image.
echo "$DEBIAN_SNAPSHOT" > "$OUT/debian-snapshot.txt"
docker export "$NAME" | docker run --rm -i -e SQSH_COMP="$SQSH_COMP" -e SQSH_BLOCK="$SQSH_BLOCK" -e T="$SOURCE_DATE_EPOCH" -v "$OUT":/out "$TOOLS" sh -ec '
  times=; [ -z "$T" ] || times="-mkfs-time $T -all-time $T"
  mksquashfs - /out/p2000-root.sqsh -tar $SQSH_COMP -b $SQSH_BLOCK -noappend -no-progress -all-root $times \
    -e .dockerenv -e packages.txt -e packages-source.txt -e p2000-notices -e p2000-rootfs -e p2000-bins -e p2000-ffslim.tar -e p2000-ui -e p2000-webui -e p2000-testsignal -e p2000-aec-plugin.so -e p2000-call-aec > /out/mksquashfs.log 2>&1 || { tail -n 20 /out/mksquashfs.log >&2; exit 1; }
  unsquashfs -s /out/p2000-root.sqsh | grep -E "Filesystem size|Compression|Number of inodes"'
(cd "$OUT" && shasum -a 256 p2000-root.sqsh > p2000-root.sqsh.sha256 && cat p2000-root.sqsh.sha256 && ls -l p2000-root.sqsh)
docker cp "$NAME:/opt/openp2000/MANIFEST.sha256" "$OUT/openp2000-binaries.sha256" 2>/dev/null && cat "$OUT/openp2000-binaries.sha256" || rm -f "$OUT/openp2000-binaries.sha256"
grep -E "^(gstreamer1.0-plugins-bad|bluez|pipewire|dbus|libc6) " "$OUT/packages.txt"
