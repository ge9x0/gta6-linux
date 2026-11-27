# gta6-linux

Scripts and notes for running the **VIctory** Xbox Series emulator on **Linux** (Proton GE + vkd3d-proton, AMD GPU) with your own dump of GTA VI (v1.0.2.1).

The emulator changes are in a fork: **[ge9x0/VIctory-7900XTX](https://github.com/ge9x0/VIctory-7900XTX/tree/linux)**, branch `linux`. It is based on [avatarmanz/VIctory-7900XTX](https://github.com/avatarmanz/VIctory-7900XTX).

No game files, dumps, shader caches or keys are here or in the fork. You need your own copy of the game.

## Status (2026-11-26)

Test machine: Fedora (kernel 7.3), Ryzen 5 5600X, RX 7700 XT 12 GB, 32 GB RAM, GE-Proton11-7.

- The game boots and gets through the intro and the prologue cutscenes. You can play in the prison: walk, talk to cellmates, go out to the yard.
- With RT on (`VICTORY_BVH_BUILDER=1`), interior lighting is correct. Textures are sharp once they have streamed in.
- **Speed is about 5–8 fps at 720p in the world, up to 11–14 fps in lighter moments (RT on)**, with the two fixes below (patched wineserver, udmabuf shim).
  - Earlier medians without them: RT on 3.8 fps, RT off 5.6 fps.
  - At 1080p with RT: 1.5–2.6 fps. Copying shader writes back to the CPU grows to about 107 ms per frame.
- A crash recurs: a read of `0xffffffffffffffff` at varying offsets.
  - Seen in 4 of about 20 runs today, almost always in the first scene after the intro.
  - Once a run gets past that scene, it usually stays up: one run lasted over 2 hours.

## Update (2026-11-27)

Upstream `avatarmanz/VIctory-7900XTX` returns 404 since 2026-11-27. The `linux` branch of the fork holds the last upstream state (2026-11-26) plus the Linux work below.

**Defaults in `run.sh` now:** Series S profile, RT on, 1080p upscaled with FSR to 1440p in gamescope, and the MangoHud overlay. Measured in the world: 6–8 fps, no crashes in about 2 hours of play.

- **Series S fits a 12 GB card.**
  - With the Series X profile and RT on, the card filled up: 10–11 GB used, 30 passes with no room for textures, and 1.9 GB of textures alive.
  - With Series S: 3.3 GB of textures alive and 0 passes without room.
- **New Wine HLSL fixes** (same kind as the card compare fix):
  - *Ambient stand-in light:* vkd3d-shader has no `GetDimensions` on `RWTexture2D<float3>`, so this shader never compiled. Interiors were too dark.
  - *Series S two-plane composer:* its root signature could not be read from the shader, which gave a black screen with `--console series-s`.
- **Loading:**
  - `VICTORY_TEXTURE_SLOTS` (new; upstream fixed it at 4096): due texture slots per frame.
  - `VICTORY_CARD_BUFFERS_MB=128` and `VICTORY_TEXTURE_ROOM_PERCENT=97`: more card memory for textures.
  - `VICTORY_PIPELINE_BOOK=1`, then `victory.exe shaders` and `victory.exe warm` offline: pipelines are ready before a draw needs them. `shaders` translated 25,790 shaders here. 195 do not translate; they are tessellation and geometry programs, and play has not asked for them.
- **Game settings** (`storage/settings/settings.xml`, edit while the game is closed):
  - `maxTexUpgradesPerFrame` from 5 to 40: the title's own limit on texture upgrades per frame, which is tight at a few fps.
  - `rtDynamicShadows=false`: RT dynamic shadows off in the game, while the emulator still builds the RT structures.
- **Open:** device methods `0x1c8` and `0x218` (29 kinds of pipelines the title goes without).
  - They take precompiled GFX10 code plus a relocation table: the title links its own shaders.
  - `VICTORY_UNKNOWN_DUMP=<folder>` writes their descriptions for anyone who wants to decode them.

## What the Linux branch changes

- **Card compare shader for Wine's HLSL compiler.** Wine's compiler (vkd3d-shader) rejects `ByteAddressBuffer` methods. Because of that, the compare shader that runs on the card failed (`0x80004005`, "no host copies in the card's memory"), and 300–600 MB per frame was compared on the CPU instead. `tools/bab2sb.py` rewrote the shader to `StructuredBuffer<uint>`. This was the biggest single fix for textures and lighting.
- **`+crt-static`.** Wine's `ucrtbase` `memcmp`/`memcpy` are slow C loops. Static CRT uses the fast ones.
- **A 2 ms cache for `VirtualQuery`.** Each call costs about 12.7 µs under Wine.
- **`VICTORY_SKIP_BREAKS=<hex offsets>`** steps over `int3` debug breaks in the title.
- **Earlier Linux port:**
  - root signature handling;
  - shader bitcode lowering fixes for RADV;
  - in-place title memory (amdgpu userptr).

  In-place memory needs `tools/anon-shim`, an LD_PRELOAD library that lets amdgpu import Wine's memfd-backed pages.

## The two biggest Linux fixes

1. **Patched wineserver (view-tree).** Stock wineserver keeps memory views in a list, and every map/unmap walks the whole list. Here it used **about 75% of a core** while the game ran. With [the view-tree patch](https://github.com/ajsem1337/wine-cachyos/commit/fd66dbca8eb0) (from CachyOS/wine-cachyos PR 50; Wine bug 60868) it uses **about 1%**.
   - `tools/build-wineserver.sh` builds GE-Proton11-7's wineserver with this patch and installs it into a copy named `GE-Proton11-7-tree`.
   - Thanks to the author of issue #352 upstream for pointing at it.
2. **udmabuf instead of userptr** (`tools/anon-shim`, `ANON_SHIM_MEMFD=128`).
   - In-place title memory reaches the GPU as amdgpu userptr. The kernel walks every page of every userptr at every submission. That cost the `vkd3d_queue` thread about **100–130% of a core in kernel time**.
   - The shim makes private anonymous mappings of 128 MB or more into shared memfd mappings. The GPU imports those as udmabuf, which is pinned once. `vkd3d_queue` kernel time dropped to **about 31%**.
   - With a 64 MB threshold, the game stops at an `int3` of its own during startup (`+0x19f4f58`). The cause is not known yet.

Neither fix raised fps much by itself. Once both are in, the title's own threads (110–165% CPU) and VIctory's per-frame copies (30–60 ms) are the limit.

## Where the time goes (help wanted)

These figures are per frame, RT off, in the prison yard:

- **The CPU is the limit, not the GPU.**
  - The GPU is busy 15–30% of the time with RT off, and about 80% with RT on.
  - The process spends roughly 650 ms of user time and 430 ms of kernel time per frame, across its threads.
- **The `vkd3d_queue` thread spends about 133% CPU in the kernel.**
  - Its kernel time is in `amdgpu_cs` → `amdgpu_ttm_tt_get_user_pages` / `mmu_interval_read_begin`.
  - The cause: about 1.5 GB of title memory is imported as userptr. Each write-watch reset changes the page tables, and that invalidates the userptr. The next submission then walks all the pages again.
  - Capping in-place memory (`VICTORY_INPLACE_MB=256`) made things worse: the copies grew to 176 MB per frame.
  - Fixed for the big mappings by the udmabuf shim above. About 126 MB stays userptr.
- **Write watch** (Wine, userfaultfd): 35–100 ms per frame, over about 4.8 GB of asked ranges.
- **Copying back** what shaders wrote: 30–45 ms per frame.
- **wineserver**: about 75% of a core with stock Proton; fixed by the view-tree patch above.
- **Things that made it worse here:**
  - `transparent_hugepage=always`: huge pages get split by the write watch (19k `thp_split_pmd`). Copies went from 35 to 108 ms, and draws and textures went missing.
  - `VICTORY_ASK_NORESET=1` and `VICTORY_ASK_SPREAD=1`.
  - `VKD3D_CONFIG=no_upload_hvv` and `force_host_cached`: these crash.
  - Leaving out upstream's `play.ps1` settings: 0.4–1.4 fps here, textures 928 ms per frame. Issue #352 found them slower, but here they are needed.
  - `VICTORY_INPLACE_MB=256`: copies rose to 176 MB per frame.

Ideas, patches and measurements from other Linux/AMD setups are welcome. Open an issue.

## Use

1. Clone the fork on branch `linux`. Copy `config.example.sh` to `config.sh` and set the paths in it.
2. Optional, recommended: run `tools/build-wineserver.sh ~/build/wineserver`, then set `PROTON` to the `GE-Proton11-7-tree` copy.
3. Run `./build.sh`.
   - It cross-builds `victory.exe` with clang-cl and an [xwin](https://github.com/Jake-Shadle/xwin) SDK, and builds the shim.
   - The SDK paths assume `xwin splat`'s default layout. Adjust them if yours differs.
   - The script is a cleaned-up version of the one used here and **has not been tested in this exact form**.
   - Copy `d3d12.dll`, `d3d12core.dll` and `dxgi.dll` next to `victory.exe`, as the upstream README describes.
4. Run `./run.sh play`.
   - Logs go to `out/play.log`.
   - A virtual pad presses A until the world draws. It needs `/dev/uinput` access; set `AUTOA=0` to turn it off.
   - `GS=1` runs the game in gamescope at 720p, upscaled with FSR to 2560×1440.
   - `VICTORY_BVH_BUILDER=0` turns RT off.
5. Optional: `tools/vic-bench.sh <name> [VAR=value ...]` waits for the world, then measures for 10 minutes and prints median fps and frame costs.

Stop the game with `wineserver -k` for the prefix: `WINEPREFIX=... $PROTON/files/bin/wineserver -k`.

## License

VIctory is GPL-3.0, and the fork keeps that license. The scripts here are also GPL-3.0.
