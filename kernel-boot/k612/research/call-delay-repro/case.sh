#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# case.sh TAG MODE STALL_AT_S STALL_MS HOG ENVFILE [VAR=VALUE ...]: run.sh with the settings of
# ENVFILE (r6.env: the r6 launcher's audio settings; new.env: with the two delay bounds);
# VAR=VALUE arguments override the file.
H=$(cd "$(dirname "$0")" && pwd)
TAG=$1 MODE=$2 SA=$3 SM=$4 HOG=$5 EF=$6; shift 6
while IFS= read -r l; do [ -n "$l" ] && set -- "$l" "$@"; done < "$H/$EF"
exec "$H/run.sh" "$TAG" "$MODE" "$SA" "$SM" "$HOG" "$@"
