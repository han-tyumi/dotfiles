# Path of Exile 2 (1.x, DirectX 12)

- **Status:** 890M profile applied 2026-12-13, untested. The game had been
  launched once on this build with the eGPU disconnected. The 9070 XT
  profile holds the file's earlier values, which were never tuned or captured.
- **Steam app id:** 2694490
- **Executable:** `D:\SteamLibrary\steamapps\common\Path of Exile 2\PathOfExileSteam.exe`
  (85 MB, renders; process name `PathOfExileSteam`).
  `PathOfExile_x64Steam.exe` beside it is a 0.5 MB stub. The GPU preference in
  machine-state.json is 2 (high performance); with the eGPU absent the 890M
  renders anyway.
- **Config:** `%USERPROFILE%\Documents\My Games\Path of Exile 2\poe2_production_Config.ini`
  (UTF-8 with BOM, LF). Graphics live in `[DISPLAY]`; the same file holds key
  bindings, UI, chat and gamepad options. `adapter_uid` and `adapter_name`
  still name the 9070 XT. Shader and pipeline caches are under
  `%LOCALAPPDATA%\Path of Exile 2\`. No Steam Cloud folder for the config.
- **Backups:** `poe2_production_Config.ini.pre-tuning-20261213` beside it.
- **Frame cap:** the game's own limiter (`framerate_limit`); no RTSS profile.
- **Target:** 60 on the internal panel, with dynamic resolution targeting 60.

## Settings (890M)

| Setting | Key | Before | After | Why |
|---|---|---|---|---|
| Shadows | `shadow_type` | High | Low | The biggest GPU lever (PCGamesN: Shadow + GI Ultra to Low, 117 to 135 fps on an RTX 4070). |
| Number of lights | `light_quality` | 2 | 1 | GPU cost in busy fights. |
| Screen-space effects | `screenspace_effects` | 2 | 1 | SSAO, screen-space fog and shadows. |
| Screen-space effect resolution | `screenspace_effects_resolution` | 2 | 1 | Same effects at a lower buffer size. |
| Water detail | `water_detail` | 1 | 0 | Cosmetic. |
| Upscaler tier | `upscale_quality`, `upscale_resolution` | UltraQuality | Balanced | FSR 3 at about 1506x941 internal, upscaled to the native 2560x1600 so the UI stays sharp. |
| Dynamic culling | `use_dynamic_particle_culling2` | false | true | Drops non-critical particles when the frame rate falls; endgame effects swamp an iGPU. |
| Frame limiter | `framerate_limit_enabled` | false | true (60) | Even pacing at the cap. |

Unchanged: borderless 2560x1600, DirectX 12, `upscale=FSR` (FSR 3; the binary
also offers FSR4, XeSS, NIS and DLSS, and FSR 4 needs RDNA 4),
`use_dynamic_resolution=true` at `dynamic_resolution_fps=60`,
`global_illumination_detail=0`, `texture_quality=TextureQualityHigh` (the 890M
has 8 GB reserved), `texture_filtering=16`, `vsync=Adaptive`,
`vsync_mode=Locked`, `triple_buffering=true`, `reflex_mode=Off`,
`engine_multithreading_mode=enabled`.

## Game-specific notes

- Valid values found in the binary: `upscale_quality` UltraQuality, Quality,
  Balanced, Performance, UltraPerformance; `texture_quality`
  TextureQualityLow/Medium/High; `renderer_type` DirectX11, DirectX12, Vulkan;
  `vsync_mode` Locked, Unlocked. `shadow_type` likely takes Low, Medium, High
  (the strings are there, unlinked to the key). The
  ranges of the numeric `[DISPLAY]` keys aren't confirmed; recheck the file
  after the first launch, since the game rewrites it on exit.
- No 890M or Strix Point benchmark exists. Guides agree the game leans on the
  CPU in heavy combat (Act 3's Drowned City, Utzaal, juiced maps), and the
  iGPU shares the 35 W package budget with it.
- Pre-1.0 forum advice: Radeon Anti-Lag overrides the game's triple buffering
  and cost about 20 fps in the hideout (it is off globally here). Logs grow
  during long sessions with global or trade chat open, and FPS sinks; renaming
  the logs folder clears it.
- The in-game performance overlay is F1 (`performance_overlay=112`); it shows
  CPU and GPU latency.

## Per-GPU profiles

The game is in `~/.config/gpu-profiles/gpu-profiles.json` with both profiles.
Its settings file is an INI, so only the 13 `[DISPLAY]` keys the profiles
name switch with the GPU; key bindings and UI options stay shared.

- **rx-9070-xt:** the file's values from before tuning (shadows High, lights
  and screen-space effects 2, FSR UltraQuality, dynamic resolution at 60, the
  limiter off). Untested; FSR4 is worth trying there.
- **890m:** the table above.

## Next steps

Capture a session on the 890M (AC, 35 W) in a town, the hideout and a busy
fight. If 60 slips:

- **GPU-bound:** FSR Performance, then `screenspace_effects` 0 and
  `light_quality` 0 (shadows are already Low). Dynamic resolution
  already trades resolution for frames, so a soft image in fights means the GPU
  is short.
- **CPU-bound:** check placement with `watch-cores.ps1`, then A/B Vulkan
  against DirectX 12 (forum users report Vulkan lighter on the CPU).
- **Neither holds:** the 40 Hz fallback, `panelHz: 40` in the 890m profile,
  with `framerate_limit` and `dynamic_resolution_fps` at 40.
