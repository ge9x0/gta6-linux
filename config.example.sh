# Copy to config.sh and edit.
GAME_DIR="/path/to/GTA6.Xbox.v1.0.2.1"          # the folder with game_scarlett_master.exe (your own dump)
VIC_SRC="$HOME/src/VIctory-7900XTX"              # clone of github.com/ge9x0/VIctory-7900XTX, branch linux
VBIN="$VIC_SRC/target/x86_64-pc-windows-msvc/diag/victory.exe"
PROTON="$HOME/.local/share/Steam/compatibilitytools.d/GE-Proton11-7-x86_64"
WINEPREFIX="$HOME/.local/share/gta6-linux/pfx"   # an empty folder is fine; Proton makes it
DATA="$HOME/.local/share/gta6-linux/data"        # VIctory's cache and data
VKD3D_CACHE="$HOME/.cache/gta6-linux/vkd3d"
XWIN="$HOME/.local/share/xwin-sdk"               # `xwin splat` output (MSVC CRT + Windows SDK)
