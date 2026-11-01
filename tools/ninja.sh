#!/bin/bash
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
# Runs ninja in the engine's build directory. Arguments go to ninja:
#   tools/ninja.sh venetium_engine
set -e
source "$(dirname "$0")/env.sh"
cd "$VI_SRC"
exec ninja -C "$VI_OUT" -j "$VI_JOBS" "$@"
