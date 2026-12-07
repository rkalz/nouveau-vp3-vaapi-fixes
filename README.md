# nouveau-vp3-vaapi-fixes

Upstream-style **Mesa 26.2.4** patch series (`nouveau` VP3 + Gallium VA + X11 EGL + GBM DRI), isolated `/opt/mesa-nouveau` build scripts, and browser wrappers enabling stable, artifact-free **zero-copy hardware H.264 VA-API decoding** in **Firefox** and **Google Chrome** on legacy NVIDIA Tesla (`nv50` / VP3) GPUs running the open-source `nouveau` driver.

Tested on a **2009 Dell Studio One 1909** (**NVIDIA C79 / NVAC GeForce 9300/9400M**, PCI `10de:0860`, **251.91 MiB VRAM**, **Core 2 Duo E8400** [`SSE4.1`]), **Ubuntu 26.04 (Linux 7.0)**, **Mesa 26.2.4**, **Firefox**, and **Google Chrome 158.0.8127.107**.

Paired with [`nouveau-nvml-btop`](https://github.com/rkalz/nouveau-nvml-btop) for real-time VP3 `DEC %`, `GPU %`, clock, and VRAM telemetry during playback.

## What This Fixes (9-Patch Series)

| Patch | Component | Issue Fixed |
|---|---|---|
| [`0001`](patches/0001-nouveau-populate-whandle-size-in-nouveau_screen_bo_g.patch) | `nouveau` | Populate `whandle->size = bo->size` when exporting PRIME DMA-BUF handles |
| [`0002`](patches/0002-nouveau-vp3-drain-in-flight-work-and-delete-NVIF-obj.patch) | `nouveau/vp3` | Issue `NVIF_IOCTL_V0_DEL` (fixes Linux 7.0 `-EEXIST` on `vaRenderPicture`) and `BO_WAIT` before destroying VP3 engines/BOs (fixes `g84_ectx_bind` / `PBSP` `DMAOBJ_LIMIT` GPU hangs on resolution switches) |
| [`0003`](patches/0003-nouveau-vp3-allow-progressive-fallback-and-skip-surf.patch) | `nouveau/vp3` | Fall back to `vl_video_buffer_create` for progressive surfaces and set `PIPE_VIDEO_CAP_SKIP_CLEAR_SURFACE` (eliminates `TRAP_PROP [SURF_HEIGHT_OVERRUN]`) |
| [`0004`](patches/0004-nouveau-nv98-fix-PPP-output-stride-and-allow-GART-sp.patch) | `nouveau/nv98` | Use backing `nv50_miptree` pitch for `stride_out` (fixes non-64-aligned widths like `426x240`) and allow linear VP3 BOs to spill to `NOUVEAU_BO_GART` while keeping tiled textures in `VRAM` |
| [`0005`](patches/0005-gallium-frontends-va-add-optional-is_video_size_supp.patch) | `gallium,frontends/va` | Add optional `pipe_screen::is_video_size_supported()` callback (plus `driver_trace` forwarding) and check it in `vlVaCreateContext()` to return `VA_STATUS_ERROR_RESOLUTION_NOT_SUPPORTED` without driver-specific code in `frontends/va` |
| [`0006`](patches/0006-nouveau-vp3-reject-VP3-Feature-Set-B-H.264-erratum-w.patch) | `nouveau/vp3` | Implement `nouveau_vp3_screen_video_size_supported()` (wired in `nv50_screen.c` and shared with `nv98_create_decoder()`) to reject the [NVIDIA VDPAU Features Note 1](https://download.nvidia.com/XFree86/Linux-x86_64/340.108/README/vdpausupport.html#VdpauFeaturesNo61bcc) VP3 Feature Set B H.264 erratum widths (`mb_w ∈ {49, 54, 59, 64, 113, 118, 123, 128}`) so `854x480` (`480p`) cleanly falls back to SW |
| [`0007`](patches/0007-frontends-va-weave-interlaced-surfaces-to-persistent.patch) | `frontends/va` | Weave interlaced VP3 surfaces into a persistent `surf->export_buf` with `DRM_FORMAT_MOD_INVALID` + fence sync and re-sync in `vlVaEndPicture()` so both Firefox (per-frame export) and Chrome (cached DMA-BUF export) render live progressive frames |
| [`0008`](patches/0008-egl-x11-expose-minimal-configs-for-extra-32-bit-True.patch) | `egl/x11` | Expose minimal (`depth=0, stencil=0, samples=0`) EGL configs for extra 32-bit TrueColor visuals (`0x386`–`0x394`) so Chrome's `0x387` window initializes `ANGLE_OPENGL_EGL` (`No suitable EGL configs found` fix) |
| [`0009`](patches/0009-gbm-dri-allow-DRM_FORMAT_NV12-in-format-and-modifier.patch) | `gbm/dri` | Allow `DRM_FORMAT_NV12` in `gbm_dri_is_format_supported()` / `gbm_dri_get_format_modifier_plane_count()` so Chrome's `OzoneImageBackingFactory` imports zero-copy VA-API DMA-BUFs |

A single combined diff is also provided at [`patches/mesa-26.2.4-nouveau-vp3-all.patch`](patches/mesa-26.2.4-nouveau-vp3-all.patch). See [`docs/INVESTIGATION.md`](docs/INVESTIGATION.md) for the full debugging write-up and `dmesg` traces.

## Verified YouTube H.264 Ladder Results

All 8 YouTube H.264 modes were verified after the final Mesa build with zero `TRAP_PROP`, `CACHE_ERROR`, `g84_ectx_bind`, or `DMAOBJ_LIMIT` kernel errors (`dmesg` clean), zero green flashes, and visual screenshot verification:

| Mode | Standalone `ffmpeg` VA-API | Firefox (VA-API + WebRender) | Google Chrome 158 (`ANGLE_OPENGL_EGL` + `ZeroCopyGL`) |
|---|---|---|---|
| `144p30` (`256x144@30`) | `PSNR=inf` (`535.4 fps`) | `5.2%` DEC, `0` dropped | `0.0%` DEC *(Chrome SW threshold)*, `232 / 5` dropped, `0/10` green |
| `240p30` (`426x240@30`) | `PSNR=inf` (`368.4 fps`) | `8.6%` DEC, `0` dropped | `0.0%` DEC *(Chrome SW threshold)*, `248 / 0` dropped, `0/10` green |
| `360p30` (`640x360@30`) | `PSNR=inf` (`237.3 fps`) | `10.6%` DEC, `0` dropped | `10.8%` avg / `13%` max DEC, `239 / 0` dropped, `0/10` green |
| `480p30` (`854x480@30`) | Cleanly rejected (`mb_w=54`) | `0%` DEC *(clean SW fallback)*, `0` dropped | `0.0%` DEC *(clean SW fallback)*, `243 / 0` dropped, `0/10` green |
| `720p30` (`1280x720@30`) | `PSNR=inf` (`82.4 fps`; `73 fps` post-Chrome patch) | `40.1%` DEC (`42.5%` post-Chrome patch), `0` dropped | `38.7%` avg / `64%` max DEC *(post-480p)*, `236 / 0` dropped, `0/10` green |
| `720p60` (`1280x720@60`) | `PSNR=inf` (`71.5 fps`) | `76.9%` DEC, `0` dropped | `68.8%` avg / `77%` max DEC, `414 / 9` dropped, `0/10` green |
| `1080p30` (`1920x1080@30`) | `PSNR=inf` (`35.3 fps`) | `79.1%` DEC, `0` dropped | `79.0%` avg / `85%` max DEC, `226 / 2` dropped, `0/10` green |
| `1080p60` (`1920x1080@60`) | `PSNR=inf` (`38.4 fps`) | `95.8–97%` DEC *(VP3 ceiling)*, `204 / 194` dropped, clean | `80.1%` avg / `84%` max DEC *(VP3 ceiling)*, `218 / 20` dropped, `0/10` green |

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

> **Note:** Use native `.deb` builds (not Snap Chromium, whose confinement strips `LD_LIBRARY_PATH`). For Firefox, ensure `media.ffmpeg.vaapi.enabled = true`, `media.hardware-video-decoding.force-enabled = true`, and `layers.acceleration.force-enabled = true` are set in `about:config` (and H.264/avc1 is enabled on YouTube, e.g. via enhanced-h264ify, since VP3 does not decode VP9/AV1).

## Repository Layout

- `patches/0001-*.patch` … `0009-*.patch` — Upstream-style Mesa 26.2.4 patch series (formatted per `docs/submittingpatches.rst` with `Signed-off-by:` and `Assisted-by:` trailers)
- `patches/mesa-26.2.4-nouveau-vp3-all.patch` — Single combined diff against Mesa 26.2.4
- `scripts/build-mesa-nouveau.sh` — Reproducible Mesa 26.2.4 build & install to `/opt/mesa-nouveau`
- `scripts/verify-vp3-vaapi.sh` — Automated `ffmpeg` 8-mode H.264 bit-exactness (`PSNR=inf`) and erratum guard check
- `wrappers/` — Firefox & Google Chrome wrappers + installer script
- `docs/INVESTIGATION.md` — Detailed root-cause write-up and dead-end notes

## License

MIT ([`LICENSE`](LICENSE)). Upstream Mesa patches are submitted under Mesa's MIT license.
