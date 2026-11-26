#!/bin/bash
# Runs VIctory (ge9x0/VIctory-7900XTX, branch linux) under Proton GE on Linux.
# Usage: ./run.sh <log-name> [seconds]   Every setting below can be overridden from the environment.
# Paths come from config.sh (copy config.example.sh).
R=$(cd "$(dirname "$0")" && pwd)
. "$R/config.sh" || { echo "copy config.example.sh to config.sh and edit it"; exit 1; }
N=${1:-run}; mkdir -p "$R/out" "$DATA/cache" "$DATA/data" "$VKD3D_CACHE"

export WINE="$PROTON/files/bin/wine" WINEPREFIX WINEDEBUG=-all
export WINEDLLOVERRIDES="winedbg.exe=d;d3d12=n;d3d12core=n;dxgi=n"
export VKD3D_SHADER_CACHE_PATH="$VKD3D_CACHE" MESA_SHADER_CACHE_MAX_SIZE=40G
export VICTORY_GAME_DIR="Z:${GAME_DIR//\//\\}" VICTORY_CACHE_DIR="Z:$DATA/cache" VICTORY_DATA_DIR="Z:$DATA/data"
export WINE_KERNEL_STACK_SIZE=65536 VICTORY_HAIR=1 VICTORY_NO_LOOP_ABORT=${NLA:-0} VICTORY_NO_WRITE_WATCH=0

# Upstream play.ps1 settings
export VICTORY_TEXTURE_NO_WAIT=${VICTORY_TEXTURE_NO_WAIT:-1} VICTORY_RELAY=${VICTORY_RELAY:-2} VICTORY_WIDE_BACK=${VICTORY_WIDE_BACK:-1}
export VICTORY_CARD_REHASH_RUNS=${VICTORY_CARD_REHASH_RUNS:-1} VICTORY_JOIN_COPIES=${VICTORY_JOIN_COPIES:-1} VICTORY_INDIRECT_WINDOW=${VICTORY_INDIRECT_WINDOW:-1}
export VICTORY_RELAY_COPY=${VICTORY_RELAY_COPY:-1} VICTORY_CARD_STEPS=${VICTORY_CARD_STEPS:-2} VICTORY_INDIRECT_BATCH=${VICTORY_INDIRECT_BATCH:-2}
export VICTORY_MAP_THREADS=${VICTORY_MAP_THREADS:-1} VICTORY_TITLE_PRIORITIES=${VICTORY_TITLE_PRIORITIES:-0} VICTORY_CARD_AWAKE=${VICTORY_CARD_AWAKE:-1}
export VICTORY_SHOW_AFTER=${VICTORY_SHOW_AFTER:-1} VICTORY_AMBIENT=${VICTORY_AMBIENT:-0.8} VICTORY_THIN=${VICTORY_THIN:-1}
export VICTORY_JOIN_PARTS=${VICTORY_JOIN_PARTS:-8} VICTORY_UPLOAD_AHEAD=${VICTORY_UPLOAD_AHEAD:-1}
export VICTORY_PORT_CONSTANTS=${VICTORY_PORT_CONSTANTS-1} VICTORY_PORT_DESCRIPTORS=${VICTORY_PORT_DESCRIPTORS-1} VICTORY_PORT_CBV=${VICTORY_PORT_CBV-1}
export VICTORY_PORT_GUARD=${VICTORY_PORT_GUARD-1} VICTORY_PORT_JOURNAL=${VICTORY_PORT_JOURNAL-1}

# Linux settings: title memory in place (amdgpu userptr, needs the shim), RT on, 720p
export VICTORY_INPLACE=${VICTORY_INPLACE:-2} VICTORY_INPLACE_VIEWS=${VICTORY_INPLACE_VIEWS:-1} VICTORY_INPLACE_MB=${VICTORY_INPLACE_MB:-8192}
export VICTORY_ASK_REUSE_MS=${VICTORY_ASK_REUSE_MS:-200}
export VICTORY_OUTPUT=${VICTORY_OUTPUT-1280x720} VICTORY_BVH_BUILDER=${VICTORY_BVH_BUILDER-1} VICTORY_FRAME_INTERVAL_MS=${VICTORY_FRAME_INTERVAL_MS-16.667}
export VICTORY_SKIP_BREAKS=${VICTORY_SKIP_BREAKS-0x4da6315}   # a debug break in v1.0.2.1 (offset from the image base)

# The shim: memfd for private mappings >= ANON_SHIM_MEMFD MB, so the GPU imports them as udmabuf (pinned once)
# instead of userptr (walked by the kernel at every submission). 0: off. 64 breaks the game at start.
export ANON_SHIM_MEMFD=${ANON_SHIM_MEMFD-128}
[ "${SHIM:-1}" = 1 ] && [ -f "$R/tools/anon-shim/libanon-shim.so" ] && export LD_PRELOAD="$R/tools/anon-shim/libanon-shim.so${LD_PRELOAD:+:$LD_PRELOAD}"

# Virtual pad presses A every 10 s until the world draws (AUTOA=0: off). Needs write access to /dev/uinput.
if [ "${AUTOA:-1}" = 1 ]; then
  [ -p /tmp/vpad ] || { python3 "$R/tools/vpad.py" >> "$R/out/vpad.log" 2>&1 & sleep 2; }
  ( sleep 20; until sed 's/\x1b\[[0-9;]*m//g' "$R/out/$N.log" 2>/dev/null | grep -a 'fps,' | tail -1 | grep -qE '[0-9]{4,} draws/frame'; do
      [ -p /tmp/vpad ] && timeout 2 sh -c 'echo a > /tmp/vpad'; sleep 10
      ps -eo args | grep -q '[v]ictory\.exe run' || break
    done ) &
fi

# GS=1: gamescope, 720p upscaled with FSR to the screen (GS_OW x GS_OH @ GS_HZ)
GSC=""; [ "${GS:-0}" = 1 ] && GSC="gamescope -w ${GS_W:-1280} -h ${GS_H:-720} -W ${GS_OW:-2560} -H ${GS_OH:-1440} -r ${GS_HZ:-165} -F fsr -f --"
cd "$DATA"
timeout "${2:-86400}" $GSC "$WINE" "$VBIN" run "Z:${GAME_DIR//\//\\}\\game_scarlett_master.exe" --execute --console ${CONSOLE:-series-x} > "$R/out/$N.log" 2>&1
echo "exit=$?  log: $R/out/$N.log"
