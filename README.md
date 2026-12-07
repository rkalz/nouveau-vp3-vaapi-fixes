# nouveau-vp3-vaapi-fixes

Upstream-style **Mesa 26.2.4** patch series (`nouveau`, Gallium VA, Gallium screen video caps, and GBM DRI), isolated `/opt/mesa-nouveau` build scripts, and Firefox wrapper enabling stable, artifact-free **zero-copy hardware H.264 VA-API decoding** on legacy NVIDIA Tesla (`nv50` / VP3) GPUs running the open-source `nouveau` driver.

Tested on a **2009 Dell Studio One 1909** (**NVIDIA C79 / NVAC GeForce 9300/9400M**, PCI `10de:0860`, **251.91 MiB VRAM**, **Core 2 Duo E8400** [`SSE4.1`]), **Ubuntu 26.04 (Linux 7.0)**, **Mesa 26.2.4**, and **Firefox**.

Paired with [`nouveau-nvml-btop`](https://github.com/rkalz/nouveau-nvml-btop) for real-time VP3 `DEC %`, `GPU %`, clock, and VRAM telemetry during playback.

## What This Fixes (10-Patch Upstream-Oriented Series)

| Patch | Component | Issue Fixed |
|---|---|---|
| [`0001`](patches/0001-nouveau-populate-whandle-size-and-default-modifier-o.patch) | `nouveau` | Populate `whandle->size = bo->size` and default `whandle->modifier = DRM_FORMAT_MOD_INVALID` when exporting PRIME DMA-BUF handles (`nvc0` overwrites modifier afterward) |
| [`0002`](patches/0002-nouveau-vp3-issue-NVIF_IOCTL_V0_DEL-before-deleting-.patch) | `nouveau/vp3` | Issue `NVIF_IOCTL_V0_DEL` via a file-local helper in `nouveau_vp3_video.c` before `nouveau_object_del()` (fixes Linux 7.0 `-EEXIST` on `vaRenderPicture`) |
| [`0003`](patches/0003-nouveau-vp3-drain-in-flight-BOs-before-destroying-de.patch) | `nouveau/vp3` | Wait on `ref_bo`, `inter_bo[0]`, and `bsp_bo[...]` via `BO_WAIT` before deleting VP3 engines/channels and unreffing BOs (fixes `g84_ectx_bind` / `PBSP` `DMAOBJ_LIMIT` GPU hangs on resolution switches) |
| [`0004`](patches/0004-nouveau-vp3-allow-progressive-fallback-and-skip-surf.patch) | `nouveau/vp3` | Fall back to `vl_video_buffer_create` for progressive surfaces (`!templat->interlaced`) and set `PIPE_VIDEO_CAP_SKIP_CLEAR_SURFACE` (eliminates `TRAP_PROP [SURF_HEIGHT_OVERRUN]`) |
| [`0005`](patches/0005-nouveau-nv98-use-backing-miptree-pitch-for-PPP-strid.patch) | `nouveau/nv98` | Compute `stride_out` from backing `nv50_miptree` `level[0].pitch >> 4` (fixes non-64-aligned widths like `426x240` and `720x480`) |
| [`0006`](patches/0006-nouveau-nv98-allow-GART-spillover-for-linear-VP3-wor.patch) | `nouveau/nv98` | Allow linear VP3 working BOs (`bsp_bo`, `inter_bo`, `fw_bo`, `bitplane_bo`, `ref_bo`) to spill to `NOUVEAU_BO_GART` while keeping tiled textures pinned to `VRAM` |
| [`0007`](patches/0007-gallium-frontends-va-add-optional-is_video_size_supp.patch) | `gallium,frontends/va` | Add optional `pipe_screen::is_video_size_supported()` callback (plus `driver_trace` forwarding) and check it in `vlVaCreateContext()` to return `VA_STATUS_ERROR_RESOLUTION_NOT_SUPPORTED` without driver-specific code in `frontends/va` |
| [`0008`](patches/0008-nouveau-vp3-reject-VP3-Feature-Set-B-H.264-erratum-w.patch) | `nouveau/vp3` | Implement `nouveau_vp3_screen_video_size_supported()` (wired in `nv50_screen.c` and shared with `nv98_create_decoder()`) to reject the [NVIDIA VDPAU Features Note 1](https://download.nvidia.com/XFree86/Linux-x86_64/340.108/README/vdpausupport.html#VdpauFeaturesNo61bcc) VP3 Feature Set B H.264 erratum widths (`mb_w ∈ {49, 54, 59, 64, 113, 118, 123, 128}`) so `854x480` (`480p`) cleanly falls back to SW |
| [`0009`](patches/0009-frontends-va-weave-interlaced-surfaces-to-persistent.patch) | `frontends/va` | Weave interlaced VP3 surfaces into a persistent `surf->export_buf` with `DRM_FORMAT_MOD_INVALID` + fence sync, `PIPE_VIDEO_VPP_MCF_UNSPECIFIED` matrix coefficients, and re-sync in `vlVaEndPicture()` |
| [`0010`](patches/0010-gbm-dri-delegate-DMA-BUF-format-and-modifier-queries.patch) | `gbm/dri` | Delegate `gbm_dri_is_format_supported()` (outside `GBM_BO_USE_RENDERING | GBM_BO_USE_CURSOR` and non-dmabuf fallback) and `gbm_dri_get_format_modifier_plane_count()` to the DRI screen so planar YUV fourccs such as `DRM_FORMAT_NV12` succeed generically |

A single combined diff is also provided at [`patches/mesa-26.2.4-nouveau-vp3-all.patch`](patches/mesa-26.2.4-nouveau-vp3-all.patch). See [`docs/INVESTIGATION.md`](docs/INVESTIGATION.md) for the full debugging write-up, `dmesg` traces, and notes on omitted downstream workarounds.

> **Why there is no Chromium X11 EGL patch:** Enabling Chromium on X11 with `--use-angle=gl-egl` required a client-specific heuristic in `src/egl/drivers/dri2/platform_x11.c` to expose minimal EGL configs on Chromium's `0x387` 32-bit visual. That patch is intentionally omitted to keep the series free of browser-specific hacks, and because CPUs pairable with VP3/C79 hardware (e.g. Core 2 / LGA775 / early mobile chips topping out at `SSE4.1`) are beyond modern Chromium's supported CPU baseline.

## Verified YouTube H.264 Ladder Results

All 8 YouTube H.264 modes were verified on `verify-vp3-vaapi.sh` after the final `/opt/mesa-nouveau` build (`PSNR=inf` on all 7 hardware modes; status `19` clean erratum rejection on `480p30`), with `gbm_device_is_format_supported()` verified on `DRM_FORMAT_NV12` (`SCANOUT=1`, `RENDERING=0`), zero `TRAP_PROP`/`CACHE_ERROR`/`g84_ectx_bind`/`DMAOBJ_LIMIT` errors in `dmesg`, and end-to-end Firefox VA-API playback verified across all 8 modes:

| Mode | Standalone `ffmpeg` VA-API (Final Build) | Firefox (VA-API + WebRender) |
|---|---|---|
| `144p30` (`256x144@30`) | `PSNR=inf` | `5.2%` DEC, `0` dropped |
| `240p30` (`426x240@30`) | `PSNR=inf` | `8.6%` DEC, `0` dropped |
| `360p30` (`640x360@30`) | `PSNR=inf` | `10.6%` DEC, `0` dropped |
| `480p30` (`854x480@30`) | Cleanly rejected (`status 19`, `mb_w=54`) | `0%` DEC *(clean SW fallback)*, `0` dropped |
| `720p30` (`1280x720@30`) | `PSNR=inf` (`83 fps`) | `40.1–42.5%` DEC, `0` dropped |
| `720p60` (`1280x720@60`) | `PSNR=inf` (`82 fps`) | `76.9%` DEC, `0` dropped |
| `1080p30` (`1920x1080@30`) | `PSNR=inf` (`39 fps`) | `79.1%` DEC, `0` dropped |
| `1080p60` (`1920x1080@60`) | `PSNR=inf` (`38 fps`) | `95.8–97%` DEC *(VP3 ceiling)*, `204 / 194` dropped, clean |

## Quickstart

### 1. Build Patched Mesa into `/opt/mesa-nouveau`

Installing into `/opt/mesa-nouveau` leaves your system Mesa and Xorg untouched:

```bash
./scripts/build-mesa-nouveau.sh
./scripts/verify-vp3-vaapi.sh
```

### 2. Install Firefox Wrapper

```bash
./wrappers/install-wrappers.sh
```

This installs `/usr/local/bin/firefox`, setting `LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH`, `LIBVA_DRIVERS_PATH`, and `GBM_BACKENDS_PATH` to `/opt/mesa-nouveau`.

> **Note:** Use a native `.deb` Firefox build (not Snap, whose confinement strips `LD_LIBRARY_PATH`). Ensure `media.ffmpeg.vaapi.enabled = true`, `media.hardware-video-decoding.force-enabled = true`, and `layers.acceleration.force-enabled = true` are set in `about:config` (and H.264/`avc1` is enabled on YouTube, e.g. via enhanced-h264ify, since VP3 does not decode VP9/AV1).

## Repository Layout

- `patches/0001-*.patch` … `0010-*.patch` — Upstream-style Mesa 26.2.4 patch series (formatted per `docs/submittingpatches.rst` with `Signed-off-by:` and `Assisted-by:` trailers)
- `patches/mesa-26.2.4-nouveau-vp3-all.patch` — Single combined diff against Mesa 26.2.4
- `scripts/build-mesa-nouveau.sh` — Reproducible Mesa 26.2.4 build & install to `/opt/mesa-nouveau`
- `scripts/verify-vp3-vaapi.sh` — Automated `ffmpeg` 8-mode H.264 bit-exactness (`PSNR=inf`) and erratum guard check
- `wrappers/` — Firefox `/opt/mesa-nouveau` wrapper + installer script
- `docs/INVESTIGATION.md` — Detailed root-cause write-up, `dmesg` traces, and dead-end notes

## License

MIT ([`LICENSE`](LICENSE)). Upstream Mesa patches are submitted under Mesa's MIT license.
