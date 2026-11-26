# gta6-linux

Scripts and notes for running the **VIctory** Xbox Series emulator on **Linux** (Proton GE + vkd3d-proton, AMD GPU) with your own dump of GTA VI (v1.0.2.1).

The emulator changes are in a fork: **[ge9x0/VIctory-7900XTX](https://github.com/ge9x0/VIctory-7900XTX/tree/linux)**, branch `linux`. It is based on [avatarmanz/VIctory-7900XTX](https://github.com/avatarmanz/VIctory-7900XTX).

No game files, dumps, shader caches or keys are here or in the fork. You need your own copy of the game.

## Status (2026-11-26)

Test machine: Fedora (kernel 7.3), Ryzen 5 5600X, RX 7700 XT 12 GB, 32 GB RAM, GE-Proton11-7.

- The game boots and gets through the intro and the prologue cutscenes. You can play in the prison: walk, talk to cellmates, go out to the yard.
- With RT on (`VICTORY_BVH_BUILDER=1`), interior lighting is correct. Textures are sharp once they have streamed in.
- **Speed is 3–6 fps** at 720p:
  - RT on: median 3.8 fps.
  - RT off: median 5.6 fps.
- Random crashes happen now and then: a read of `0xffffffffffffffff` at varying offsets.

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

## Where the time goes (help wanted)

These figures are per frame, RT off, in the prison yard:

- **The CPU is the limit, not the GPU.**
  - The GPU is busy 15–30% of the time with RT off, and about 80% with RT on.
  - The process spends roughly 650 ms of user time and 430 ms of kernel time per frame, across its threads.
- **The `vkd3d_queue` thread spends about 133% CPU in the kernel.**
  - Its kernel time is in `amdgpu_cs` → `amdgpu_ttm_tt_get_user_pages` / `mmu_interval_read_begin`.
  - The cause: about 1.5 GB of title memory is imported as userptr. Each write-watch reset changes the page tables, and that invalidates the userptr. The next submission then walks all the pages again.
  - Capping in-place memory (`VICTORY_INPLACE_MB=256`) made things worse: the copies grew to 176 MB per frame.
  - `tools/anon-shim` has a udmabuf path meant to pin memfd pages once. It does not seem to take effect yet.
- **Write watch** (Wine, userfaultfd): 35–100 ms per frame, over about 4.8 GB of asked ranges.
- **Copying back** what shaders wrote: 30–45 ms per frame.
- **Things that made it worse here:**
  - `transparent_hugepage=always`: huge pages get split by the write watch (19k `thp_split_pmd`). Copies went from 35 to 108 ms, and draws and textures went missing.
  - `VICTORY_ASK_NORESET=1` and `VICTORY_ASK_SPREAD=1`.
  - `VKD3D_CONFIG=no_upload_hvv` and `force_host_cached`: these crash.

Ideas, patches and measurements from other Linux/AMD setups are welcome. Open an issue.

## Use

1. Clone the fork on branch `linux`. Copy `config.example.sh` to `config.sh` and set the paths in it.
2. Run `./build.sh`.
   - It cross-builds `victory.exe` with clang-cl and an [xwin](https://github.com/Jake-Shadle/xwin) SDK, and builds the shim.
   - The SDK paths assume `xwin splat`'s default layout. Adjust them if yours differs.
   - The script is a cleaned-up version of the one used here and **has not been tested in this exact form**.
   - Copy `d3d12.dll`, `d3d12core.dll` and `dxgi.dll` next to `victory.exe`, as the upstream README describes.
3. Run `./run.sh play`.
   - Logs go to `out/play.log`.
   - A virtual pad presses A until the world draws. It needs `/dev/uinput` access; set `AUTOA=0` to turn it off.
   - `GS=1` runs the game in gamescope at 720p, upscaled with FSR to 2560×1440.
   - `VICTORY_BVH_BUILDER=0` turns RT off.
4. Optional: `tools/vic-bench.sh <name> [VAR=value ...]` waits for the world, then measures for 10 minutes and prints median fps and frame costs.

Stop the game with `wineserver -k` for the prefix: `WINEPREFIX=... $PROTON/files/bin/wineserver -k`.

## License

VIctory is GPL-3.0, and the fork keeps that license. The scripts here are also GPL-3.0.
