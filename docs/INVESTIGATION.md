# Investigation Post-Mortem: Nouveau VP3 VA-API in Firefox & Chrome

This document records the kernel/Mesa debugging, root causes, dead ends, and verified fixes discovered while bringing up stable zero-copy hardware H.264 VA-API decoding on an **NVIDIA C79 / NVAC (GeForce 9300/9400M, PCI `10de:0860`, Tesla `nv50` / VP3 Feature Set B)** GPU running **Linux 7.0** and **Mesa 26.2.4**.

## Target Hardware & Software Constraints

| Property | Value |
|---|---|
| Machine | 2009 Dell Studio One 1909 All-in-One |
| CPU | Intel Core 2 Duo E8400 (`SSE4.1` max; no `SSE4.2`, no `POPCNT`, no `AVX`) |
| GPU | NVIDIA C79 / NVAC (`10de:0860`), Tesla (`nv50`), PureVideo HD VP3 (Feature Set B) |
| VRAM | **251.91 MiB** BIOS carveout |
| System RAM | 3.6 GiB |
| Kernel | Ubuntu 26.04 / Linux 7.0 (`7.0.0-44-generic` / `7.0.0-48-generic`, `nouveau`) |
| Graphics / Video Stack | Mesa `26.2.4` (`nouveau` Gallium + VA-API), X11 (`Xorg`) |
| Browsers Verified | Firefox (`media.ffmpeg.vaapi.enabled=true`) and Google Chrome `158.0.8127.107` (`.deb`) |
| Telemetry | [`nouveau-nvml-btop`](https://github.com/rkalz/nouveau-nvml-btop) (`DEC %`, `GPU %`, clocks) |

---

## Root Causes & Fixes

### 1. Linux 7.0 `nouveau_abi16` `-EEXIST` on `vaRenderPicture()` (`rc = 2`)
- **Symptom:** `firmware_present()` in `nouveau_vp3_video.c` created a probe `channel` + `bsp` engine object, then called `nouveau_object_del(&bsp)` before closing the channel. Because `libdrm_nouveau`'s `nouveau_object_del()` skips the `NVIF_IOCTL_V0_DEL` ioctl on objects with handle `0`, and Linux 7.0 `nouveau_abi16` did not clean stale engine objects on channel teardown, subsequent VP3 decoder creation hit `-EEXIST` during `vaRenderPicture()`.
- **Fix (Patch `0002`):** Added a file-local `nouveau_vp3_object_del()` helper inside `nouveau_vp3_video.c` issuing `NVIF_IOCTL_V0_DEL` via `DRM_NOUVEAU_NVIF` before `nouveau_object_del()`, used by both `firmware_present()` and `nouveau_vp3_decoder_destroy()`. *(Layering note: upstream `libdrm_nouveau` / kernel `nouveau_abi16` channel teardown is the deeper place for the `handle == 0` cleanup fix; keeping the workaround private to `nouveau_vp3_video.c` avoids polluting other Mesa translation units.)*

### 2. Full GPU Wedge on Resolution Switch / Decoder Teardown (`g84_ectx_bind` Timeout + `PBSP`/`PMSPPP DMAOBJ_LIMIT`)
- **Symptom:** Switching video resolutions in a browser (e.g. YouTube MBR) or closing an active VP3 decoder while frames were still in flight caused `nouveau_vp3_decoder_destroy()` to unref `ref_bo`, `inter_bo`, `bsp_bo`, and delete engine objects (`dec->bsp`/`vp`/`ppp`) and channels immediately. `dmesg` logged `g84_ectx_bind` timeouts followed by `PBSP`/`PMSPPP` `DMAOBJ_LIMIT` traps, hard-hanging X11/GPU.
- **Fix (Patch `0003`):** Wait for in-flight commands via `BO_WAIT(screen, ..., NOUVEAU_BO_RDWR, dec->client)` on `dec->ref_bo`, `dec->inter_bo[0]`, and `dec->bsp_bo[...]` **before** deleting engine objects/channels and defer `nouveau_bo_ref(NULL, ...)` until after teardown completes.

### 3. `TRAP_PROP [SURF_HEIGHT_OVERRUN]` on Decoder Surface Clear
- **Symptom:** Mesa's VA frontend cleared newly allocated interlaced VP3 surfaces (`125` `TRAP_PROP [SURF_HEIGHT_OVERRUN]` kernel faults observed).
- **Fix (Patch `0004`):** Return `1` for `PIPE_VIDEO_CAP_SKIP_CLEAR_SURFACE` in `nouveau_vp3_screen_get_video_param()`, and allow `nouveau_vp3_video_buffer_create()` to fall back to `vl_video_buffer_create()` for non-interlaced (`!templat->interlaced`) VPP/export targets.

### 4. Non-64-Aligned Width Corruption (`426x240`, `720x480`) & `252 MiB` VRAM Exhaustion
- **Symptom 1 (`stride_out`):** Resolutions whose width is not a multiple of 64 pixels (such as YouTube `240p` `426x240`) corrupted in PPP post-processing because `nv98_decoder_setup_ppp()` passed `stride_out = mb(target->resources[0]->width0)` instead of the actual `nv50_miptree` pitch aligned to 64-byte tiles.
- **Symptom 2 (VRAM exhaustion & NV50 linear-vs-tiled MMU constraint):** Allocating 1080p H.264 reference frame pools (`16` DPB slots + `bsp_bo` + `inter_bo` + compositor textures) inside a 251.91 MiB VRAM carveout exhausted VRAM when forced strictly to `NOUVEAU_BO_VRAM`, whereas placing **tiled** `nv50_miptree` textures in `NOUVEAU_BO_GART` triggered `700` `TRAP_PROP [RT_LINEAR_MISMATCH]` faults (since NV50 GART has `memtype = 0`).
- **Fix (Patches `0005` & `0006`):**
  - Patch `0005`: Compute `stride_out = ((struct nv50_miptree *)target->resources[0])->level[0].pitch >> 4;` in `nv98_decoder_setup_ppp()`.
  - Patch `0006`: Keep tiled output `target->resources[0..1]` strictly in `NOUVEAU_BO_VRAM` while allowing linear VP3 internal BOs (`bsp_bo`, `inter_bo`, `fw_bo`, `bitplane_bo`, `ref_bo`) to spill via `NOUVEAU_BO_VRAM | NOUVEAU_BO_GART`.

### 5. VP3 (Feature Set B) Silicon Erratum at Specific H.264 Macroblock Widths (`854x480`)
- **Symptom:** Testing `854x480` (YouTube `480p`, `mb_w = 54`) produced severe visual corruption (`~9.5 dB` PSNR vs CPU reference). Standalone verification showed hardware VP3 Feature Set B silicon produces broken H.264 output specifically for macroblock widths `mb_w ∈ {49, 54, 59, 64, 113, 118, 123}` (corresponding to widths `769..784`, `849..864`, `929..944`, `1009..1024`, `1793..1808`, `1873..1888`, `1953..1968`).
- **Vendor Source:**
  - [NVIDIA Linux Driver 340.108 README — Appendix G: VDPAU Support ("VDPAU Features Note 1")](https://download.nvidia.com/XFree86/Linux-x86_64/340.108/README/vdpausupport.html#VdpauFeaturesNo61bcc) explicitly documents this hardware limitation:
    > *"GPUs with this note may not support H.264 streams with the following widths: 49, 54, 59, 64, 113, 118, 123, 128 macroblocks (769-784, 849-864, 929-944, 1009-1024, 1793-1808, 1873-1888, 1953-1968, 2033-2048 pixels)."*
  - Under [VDPAU Feature Set B](https://download.nvidia.com/XFree86/Linux-x86_64/340.108/README/vdpausupport.html#VdpauFeatureSet50d6b), NVIDIA also caps H.264 maximum width at `127 macroblocks (2032 pixels)` (`mb_w = 128` / `2033-2048 px`). Upstream Mesa's `nouveau_vp3_video.c` already returns `2032` for `PIPE_VIDEO_CAP_MAX_WIDTH` on VP3, leaving the 7 interior ranges unguarded.
  - [Nouveau VideoAcceleration](https://nouveau.freedesktop.org/VideoAcceleration.html) maps `VP3: NV98, NVAA, NVAC` to VDPAU Feature Set B.
- **Fix (Patches `0007` & `0008`):**
  - Patch `0007`: Added an optional `pipe_screen::is_video_size_supported()` callback (plus `driver_trace` forwarding) and queried it from `vlVaCreateContext()` so `frontends/va` stays completely driver-agnostic while returning `VA_STATUS_ERROR_RESOLUTION_NOT_SUPPORTED`.
  - Patch `0008`: Centralized the VP3 chipset check (`chipset < 0xa3 || chipset == 0xaa || chipset == 0xac`) and NVIDIA erratum width list (`mb_w ∈ {49, 54, 59, 64, 113, 118, 123, 128}`) in `nouveau_vp3_screen_video_size_supported()`, wired in `nv50_screen.c` and shared as defense in depth with `nv98_create_decoder()`. Callers gracefully fall back to software decode for `480p` and immediately re-engage VA-API for `720p`/`1080p`.

### 6. Missing `whandle->size` / Modifier + Interlaced-to-Progressive DMA-BUF Export Race
- **Symptom:**
  - `nouveau_screen_bo_get_handle()` left `whandle->size` unset (`0`) and `whandle->modifier` untouched (meaning zero-initialized `whandle` appeared as `DRM_FORMAT_MOD_LINEAR`), causing downstream DMA-BUF consumers (`vaExportSurfaceHandle` / GBM) to reject or mis-size handles.
  - VP3 decodes into interlaced internal buffers (`templat.interlaced = true`), which upstream `vlVaExportSurfaceHandle()` rejected (`VA_STATUS_ERROR_INVALID_SURFACE`) or, when woven without a fence wait, raced with DMA-BUF readback.
- **Consumer Lifecycle Difference (`LIBVA_TRACE`):**
  - Some callers (e.g. Firefox) decode a frame (`vaBeginPicture` -> `vaRenderPicture` -> `vaEndPicture`) and *then* call `vaExportSurfaceHandle()`.
  - Other callers (e.g. Chromium) export and cache each `VASurface`'s DMA-BUF handle once *before* the first `vaBeginPicture()` and reuse the cached `EGLImage` across all frames.
- **Fix (Patches `0001` & `0009`):**
  - Patch `0001`: Populate `whandle->size = bo->size` and initialize `whandle->modifier = DRM_FORMAT_MOD_INVALID` in `nouveau_screen_bo_get_handle()` (`nvc0` overwrites `whandle->modifier` afterward).
  - Patch `0009`: Attach a persistent `export_buf` (`interlaced = false`, freed in `vlVaDestroySurface()`) to `vlVaSurface`, set `whandle.modifier = DRM_FORMAT_MOD_INVALID`, weave `surf->buffer -> surf->export_buf` via `vlVaSyncExportBuffer()` (using `PIPE_VIDEO_VPP_MCF_UNSPECIFIED` matrix coefficients and `.out_pipe_fence` + `fence_finish`), and re-sync `surf->export_buf` at the end of `vlVaEndPicture()`.

### 7. `gbm_dri` Rejection of Planar DMA-BUF Fourccs (`DRM_FORMAT_NV12`)
- **Symptom:** `gbm_dri_is_format_supported()` and `gbm_dri_get_format_modifier_plane_count()` returned unsupported/`-1` early for planar YUV formats such as `DRM_FORMAT_NV12` because `gbm_format_to_pipe_format(DRM_FORMAT_NV12)` returns `0`, even though `dri_query_dma_buf_modifiers()`, `dri2_query_dma_buf_format_modifier_attribs()`, and `gbm_dri_bo_import(GBM_BO_IMPORT_FD_MODIFIER)` already support planar YUV DMA-BUFs.
- **Fix (Patch `0010`):** When `dri->has_dmabuf_import` is true, restrict the `gbm_format_to_pipe_format()` check in `gbm_dri_is_format_supported()` to `GBM_BO_USE_RENDERING | GBM_BO_USE_CURSOR` (plus the non-dmabuf fallback) and let DMA-BUF format/modifier plane-count queries delegate directly to the DRI screen.

---

## Intentionally Omitted Downstream Workaround

- **Chromium X11 ANGLE `GL-EGL` Visual Mismatch (`platform_x11.c`, visual `0x387` vs `0x77`):**
  - During experimentation with Chrome `158` on X11, `--use-angle=gl` (GLX) lacked `EGL_EXT_image_dma_buf_import`, while `--use-angle=gl-egl` failed with `No suitable EGL configs found for initialization.` because Chrome's X11 window chose 32-bit TrueColor visual `0x387` (`depth=0, stencil=0`), whereas Mesa's `dri2_x11_add_configs_for_visuals()` intentionally skips extra visuals per class after the first (`0x77`).
  - While exposing minimal `(depth_size == 0, stencil_size == 0, sample_buffers == 0)` configs for extra 32-bit TrueColor visuals fixed Chrome 158 locally, this patch is **intentionally omitted** from the repository to keep the Mesa series browser-agnostic — especially since all CPUs pairable with VP3/C79 silicon (`SSE4.1` max) are past modern Chromium's supported CPU baseline.

---

## Dead Ends & Notes
- **User-space `LD_PRELOAD` / VA-API Proxy Shims (Rejected):** Early attempts wrapping the system VA-API driver in a proxy `.so` failed because:
  1. Exporting linear GBM BOs clashed with NV50 unnormalized texture coordinates in Firefox WebRender glyphs, corrupting browser UI text.
  2. Calling `gbm_create_device` on Mesa's DRM fd aliased DRM handles and leaked VRAM.
  Isolating the patched upstream Mesa build under `/opt/mesa-nouveau` keeps system Mesa and Xorg untouched while giving browsers clean native tiled textures and full VA-API/EGL/GBM interop.
- **Snap Packages (Incompatible with `/opt/mesa-nouveau` Override):** Snap-confined browsers strip `LD_LIBRARY_PATH` and `LIBVA_DRIVERS_PATH`. Use native `.deb` Firefox (`firefox`) with `/usr/local/bin/firefox`.
- **CPU Baseline:** Systems with NVIDIA VP3 / C79 GPUs top out around `SSE4.1` (e.g. Core 2 Duo E8400, no `SSE4.2` / `AVX`), which puts them outside modern Chromium's supported x86-64 CPU baseline.
- **VP3 Silicon Throughput Ceiling:** Standalone `ffmpeg` benchmarks show VP3 H.264 decode maxes out around `71.5–83 fps` at `720p` and `35.3–39 fps` at `1080p`. Consequently, `1080p60` saturates the VP3 engine (`80–99% DEC`) and intentionally drops excess frames without corruption or hangs.
