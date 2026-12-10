# nouveau-vp3-vaapi-fixes

Upstream-style **Mesa 26.2.4** patch series (`nouveau`, Gallium screen caps, Gallium VA, GBM DRI, and X11 EGL), isolated `/opt/mesa-nouveau` build scripts, and browser wrappers enabling stable, artifact-free **zero-copy hardware H.264 VA-API decoding** in **Firefox** and **Google Chrome** on legacy NVIDIA Tesla (`nv50` / VP3) GPUs running the open-source `nouveau` driver.

Tested on a **2009 Dell Studio One 1909** (**NVIDIA C79 / NVAC GeForce 9300/9400M**, PCI `10de:0860`, **251.91 MiB VRAM** for the original debugging and the YouTube ladder results below, later re-checked at **512 MiB VRAM**, **Core 2 Duo E8400** [`SSE4.1`]), **Ubuntu 26.04 (Linux 7.0)**, **Mesa 26.2.4**, **Firefox**, and **Google Chrome 158.0.8127.107**.

> **512 MiB re-check:** Raising the BIOS carveout from 256 MiB to 512 MiB did not change throughput. `verify-vp3-vaapi.sh` still passes all 8 modes (`1080p60` at 39 fps, `1080p30` at 40 fps), and a Firefox synthetic 1080p60 H.264 clip stayed on VA-API with no slow-decode fallback (`DEC %` avg 83%, max 95%). The VP3 engine, not VRAM, limits 1080p60.

Paired with [`nouveau-nvml-btop`](https://github.com/rkalz/nouveau-nvml-btop) for real-time VP3 `DEC %`, `GPU %`, clock, and VRAM telemetry during playback.

## What This Fixes (11-Patch Series)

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
| [`0009`](patches/0009-frontends-va-weave-interlaced-surfaces-to-persistent.patch) | `frontends/va` | Weave interlaced VP3 surfaces into a persistent `surf->export_buf` (`DRM_FORMAT_MOD_INVALID`, fence sync, `PIPE_VIDEO_VPP_MCF_UNSPECIFIED`), tracking `has_decoded` / `cached_export` so only cached-export callers re-sync inside `vlVaEndPicture()` while per-frame callers stay pipelined without stalling |
| [`0010`](patches/0010-gbm-dri-delegate-DMA-BUF-format-and-modifier-queries.patch) | `gbm/dri` | Delegate `gbm_dri_is_format_supported()` (outside `GBM_BO_USE_RENDERING | GBM_BO_USE_CURSOR` and non-dmabuf fallback) and `gbm_dri_get_format_modifier_plane_count()` to the DRI screen so planar YUV fourccs such as `DRM_FORMAT_NV12` succeed generically |
| [`0011`](patches/0011-egl-x11-expose-minimal-configs-for-extra-32-bit-True.patch) | `egl/x11` | Mesa-side compatibility workaround exposing minimal (`depth=0, stencil=0, samples=0`) EGL configs for extra 32-bit TrueColor X11 visuals (`0x386`–`0x394`) so Chromium on X11 under `--use-angle=gl-egl` works without modifying Chromium itself |

A single combined diff is also provided at [`patches/mesa-26.2.4-nouveau-vp3-all.patch`](patches/mesa-26.2.4-nouveau-vp3-all.patch). See [`docs/INVESTIGATION.md`](docs/INVESTIGATION.md) for the full debugging write-up and `dmesg` traces.

## Verified Results

### Current Build (`/opt/mesa-nouveau`, Patches `0001`–`0011`)
- **Standalone `ffmpeg` 8-mode H.264 ladder (`verify-vp3-vaapi.sh`)**:
  - `144p30`, `240p30`, `360p30`: `PSNR=inf`
  - `480p30` (`854x480`): cleanly rejected with status `19` (`VA_STATUS_ERROR_RESOLUTION_NOT_SUPPORTED`)
  - `720p30` (`87 fps`), `720p60` (`85 fps`), `1080p30` (`40 fps`), `1080p60` (`39 fps`): `PSNR=inf`
- **Firefox (`cached_export` pipelining fix verified)**:
  - Live YouTube `0aYY6hCQcTA` (`30s` capture): `330` VA-API frames decoded at `0.79 ms` avg decode time, `0` `NS_ERROR_DOM_MEDIA_FATAL_ERR`, `0` slow-decode SW fallbacks, `0` kernel GPU faults.
  - Local H.264 stress streams: `480p30` (`120/120` SW fallback @ `6.36 ms` avg), `720p60` (`300/300` VA-API @ `0.32 ms` avg), `1080p60` (`300/300` VA-API @ `1.51 ms` avg), `0` fatal errors.
- **`libgbm` DMA-BUF format queries**: `DRM_FORMAT_NV12 + SCANOUT = 1`, `DRM_FORMAT_NV12 + RENDERING = 0`, invalid fourcc `= 0`.

### YouTube H.264 Ladder Matrix (Firefox & Chrome 158)

| Mode | Firefox (VA-API + WebRender) | Google Chrome 158 (`ANGLE_OPENGL_EGL` + `ZeroCopyGL`) |
|---|---|---|
| `144p30` (`256x144@30`) | `5.2%` DEC, `0` dropped | `0.0%` DEC *(Chrome SW threshold)*, `232 / 5` dropped, `0/10` green |
| `240p30` (`426x240@30`) | `8.6%` DEC, `0` dropped | `0.0%` DEC *(Chrome SW threshold)*, `248 / 0` dropped, `0/10` green |
| `360p30` (`640x360@30`) | `10.6%` DEC, `0` dropped | `10.8%` avg / `13%` max DEC, `239 / 0` dropped, `0/10` green |
| `480p30` (`854x480@30`) | `0%` DEC *(clean SW fallback)*, `0` dropped | `0.0%` DEC *(clean SW fallback)*, `243 / 0` dropped, `0/10` green |
| `720p30` (`1280x720@30`) | `40.1–42.5%` DEC, `0` dropped | `38.7%` avg / `64%` max DEC *(post-480p)*, `236 / 0` dropped, `0/10` green |
| `720p60` (`1280x720@60`) | `76.9%` DEC, `0` dropped *(0.32 ms/frame post-fix)* | `68.8%` avg / `77%` max DEC, `414 / 9` dropped, `0/10` green |
| `1080p30` (`1920x1080@30`) | `79.1%` DEC, `0` dropped | `79.0%` avg / `85%` max DEC, `226 / 2` dropped, `0/10` green |
| `1080p60` (`1920x1080@60`) | `95.8–97%` DEC *(VP3 ceiling)*, `204 / 194` dropped, clean | `80.1%` avg / `84%` max DEC *(VP3 ceiling)*, `218 / 20` dropped, `0/10` green |

## Quickstart

### 1. Build Patched Mesa into `/opt/mesa-nouveau`

Installing into `/opt/mesa-nouveau` leaves your system Mesa and Xorg untouched:

```bash
./scripts/build-mesa-nouveau.sh
./scripts/verify-vp3-vaapi.sh
```

### 2. Install Browser Wrappers

```bash
./wrappers/install-wrappers.sh
```

This installs `/usr/local/bin/firefox` and `/usr/local/bin/google-chrome-stable` (plus `google-chrome` symlink and `~/.local/share/applications/google-chrome.desktop`), setting `LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH`, `LIBVA_DRIVERS_PATH`, and `GBM_BACKENDS_PATH` to `/opt/mesa-nouveau`, and passing Chrome's required ANGLE GL-EGL + VA-API flags (`--ignore-gpu-blocklist --use-gl=angle --use-angle=gl-egl --enable-features=AcceleratedVideoDecodeLinuxGL,AcceleratedVideoDecodeLinuxZeroCopyGL,VaapiIgnoreDriverChecks,VaapiOnNvidiaGPUs`).

> **Note:** Use native `.deb` builds (not Snap, whose confinement strips `LD_LIBRARY_PATH`). For Firefox, ensure `media.ffmpeg.vaapi.enabled = true`, `media.hardware-video-decoding.force-enabled = true`, and `layers.acceleration.force-enabled = true` are set in `about:config` (and H.264/`avc1` is enabled on YouTube, e.g. via enhanced-h264ify, since VP3 does not decode VP9/AV1).

## Repository Layout

- `patches/0001-*.patch` … `0011-*.patch` — Upstream-style Mesa 26.2.4 patch series (formatted per `docs/submittingpatches.rst` with `Signed-off-by:` and `Assisted-by:` trailers; patch `0011` is a downstream X11/Chromium ANGLE GL-EGL workaround kept on the Mesa side so Chromium itself stays unpatched)
- `patches/mesa-26.2.4-nouveau-vp3-all.patch` — Single combined diff against Mesa 26.2.4
- `scripts/build-mesa-nouveau.sh` — Reproducible Mesa 26.2.4 build & install to `/opt/mesa-nouveau`
- `scripts/verify-vp3-vaapi.sh` — Automated `ffmpeg` 8-mode H.264 bit-exactness (`PSNR=inf`) and erratum guard check
- `wrappers/` — Firefox & Google Chrome wrappers + installer script
- `docs/INVESTIGATION.md` — Detailed root-cause write-up, `dmesg` traces, and dead-end notes

## License

MIT ([`LICENSE`](LICENSE)). Upstream Mesa patches are submitted under Mesa's MIT license.
