# Path of Exile 2 (1.x, DirectX 12)

- **Status:** the 890M profile targets 40 fps at 40 Hz since 2026-12-15,
  because 60 didn't hold. A 77-minute session that evening held it (0.09%
  late frames) outside short stalls that look like loading, unconfirmed. At 60, the first play session
  (2026-12-15) ran at 53 fps, GPU-limited (see Captures). Raising the dynamic
  resolution target from 60 to 70 barely helped: 54 fps over 65 min. The 9070 XT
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
- **Target:** on the 890M, 40 with the panel at 40 Hz. The user puts a steady
  frame rate in busy fights first, since deaths online are costly.

## Settings (890M)

| Setting | Key | Before | After | Why |
|---|---|---|---|---|
| Shadows | `shadow_type` | High | Low | The biggest GPU lever (PCGamesN: Shadow + GI Ultra to Low, 117 to 135 fps on an RTX 4070). |
| Number of lights | `light_quality` | 2 | 0 | GPU cost in busy fights. 1 until 2026-12-17. |
| Screen-space effects | `screenspace_effects` | 2 | 0 | SSAO, screen-space fog and shadows. 1 until 2026-12-17. |
| Screen-space effect resolution | `screenspace_effects_resolution` | 2 | 1 | Same effects at a lower buffer size. |
| Water detail | `water_detail` | 1 | 0 | Cosmetic. |
| Upscaler tier | `upscale_quality`, `upscale_resolution` | UltraQuality | Performance | FSR 3 at about 1280x800 internal, upscaled to the native 2560x1600 so the UI stays sharp. Balanced held 40 at 35 W, but the machine got too warm to hold; this makes room for a lower TDP. |
| Dynamic culling | `use_dynamic_particle_culling2` | false | true | Drops non-critical particles when the frame rate falls; endgame effects swamp an iGPU. |
| Dynamic resolution target | `dynamic_resolution_fps` | 60 | 50 | Above the 40 cap, meant to make it scale down before a frame misses its 25 ms. 70 barely helped when chasing 60. |
| Frame limiter | `framerate_limit_enabled` | false | true (`framerate_limit` 40) | Even pacing at the cap. |
| Panel rate | `panelHz` in the manifest | 60 | 40 | 72% of the 65-minute session's frames took over 16.7 ms of GPU time, but 1.2% over 25 ms. |

Unchanged: borderless 2560x1600, DirectX 12, `upscale=FSR` (FSR 3; the binary
also offers FSR4, XeSS, NIS and DLSS, and FSR 4 needs RDNA 4),
`use_dynamic_resolution=true`,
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

## Captures

All on AC with the 890M profile, at 35 W unless noted. The first two had a dynamic resolution
target of 60.

- **poe2-890m-session (2026-12-15, 22 min, menus and character creation, partly
  on a couch):** 51.1 fps, 14.9% held, all but one GPU-limited, 1% low 29.3,
  GPU busy median 18.5 / P95 23.5 ms. Minutes 10-12 and 16-18 sagged, down to
  34 fps, which fits blocked vents but isn't confirmed.
- **poe2-890m-play (2026-12-15, 14.5 min, first gameplay):** 52.9 fps, 13.1%
  held, all GPU-limited, 1% low 36.6, GPU busy median 18.8 / P95 20.4 ms, CPU
  busy median 9.9 / P95 14.4 ms. Median GPU busy stayed at 17.5-19.8 ms in
  every minute, close to the menus' figure, which suggests that dynamic
  resolution is regulating to about 53 fps. The worst stretch was 11:10-11:40,
  37.8 fps at its lowest. The busiest CPU was on Zen 5 in 99% of 849 s.

- **poe2-890m-dyn70 (2026-12-15, 65 min, dynamic resolution target 70):**
  54.1 fps, 10.2% held, all but two GPU-limited, 1% low 36.0, GPU busy median
  17.9 / P95 21.5 ms, CPU busy median 9.3 / P95 16.5 ms. The game kept the 70.
  Per-minute median GPU busy ranged from 15.7 to 21.3 ms, so dynamic resolution
  isn't regulating to a fixed frame time; minutes 44-60 were the heaviest
  (44-54 fps). The worst stretches were 43:50-44:10 and 52:20-53:00, about 36
  fps. The busiest CPU was on Zen 5 in 98% of 3,788 s.

- **poe2-890m-40hz (2026-12-15, 34 min, 40 Hz, dynamic resolution target 50;
  don't tune from it):** the user was mostly idle and left the machine on a
  couch. 38.2 fps, 2.5% held, 1% low 23.7, GPU busy median 22.4 / P95 29.3 ms.
  Most minutes held 39.7-40 fps. Minutes 15-17 sagged to 31-36 fps with GPU
  busy at 27-32 ms, and minutes 10-11, 22 and 25-26 had stalls of 100-225 ms;
  neither has a confirmed cause. The panel switched to 40 Hz and back on its own.

- **poe2-890m-40hz-play (2026-12-15, 77 min, 40 Hz, dynamic resolution target
  50):** 39.5 fps, 0.73% held, 1% low 32.1, GPU busy median 22.3 / P95 25.1 ms.
  Not `Steady` overall, but 1,227 of the 1,335 held frames fell within 15 s of
  a stall (a frame over 80 ms); the rest of the session, about 47 minutes, held
  0.09%. The stalls came in about 50 clusters, the worst 686 ms at launch and
  454 ms later, mostly with the Zen 5 cores only 15-30% busy, which fits
  loading. The busiest CPU was on Zen 5 in 97% of 4,527 s.

- **poe2-890m-40hz-28w-play (2026-12-16, 79 min, 28 W, FSR Performance; not a
  fair test of 28 W):** 39.1 fps, 1.78% held (2,725 of 3,285 GPU-limited), 1%
  low 29.1, GPU busy median 21.5 / P95 26.6 ms. Other agent sessions were
  building Zig projects during play: the Zen 5c cores averaged 30% busy against
  10% in the 35 W session, and the busiest CPU was on Zen 5 in 48% of 4,593 s
  (85-99% for the first 25 minutes, 8-34% from minute 30). The
  worst stretches were 9:30-9:50 and 56:00-56:20, 30-32 fps. Minutes 64-68 held
  39.9-40 fps. The user found it much less warm to hold than at 35 W, even with
  the builds running.

- **poe2-890m-40hz-28w-play2 (2026-12-17, 105 min, 28 W, FSR Performance, no
  sign of Zig builds):** 39.0 fps, 1.86% held (4,520 of 4,547 GPU-limited), 1%
  low 24.9, GPU busy median 21.5 / P95 27.5 ms. Minutes 49-60 held 40 fps. The
  long dips were 1:18:40-1:20 PM (25-33 fps, GPU busy 30-40 ms), 1:12-1:13 PM
  (32-34 fps) and 1:56-1:58 PM (33-36 fps). Bursts of about 10 s at 8-9 fps
  came near 1:40 and 1:42 PM with GPU busy around 80 ms, and a shorter one near
  12:43 PM; cause unknown. The busiest CPU was on Zen 5 in 90% of 6,127 s.
  The user found the temperature fine and play "pretty smooth" with slight
  stutters at times, no freezes they noticed, and set the machine down on a
  couch a few times.

- **poe2-9070xt-60hz (2026-12-19, 24 min, 9070 XT, 28 W; don't tune from it):**
  partly on NIS (see the table below), with a long stay in the Act 1 town.
  51.5 fps, 6.45% held, GPU busy median 17.5 / P95 19.2 ms. The login screen,
  town and heavier areas all sat at 17-18.5 ms of GPU busy and 54-57 fps, which
  is suspiciously flat for this card: suspect the vsync stall Enshrouded had on
  this display path, or dynamic resolution filling the frame. Bursts of 5-10 fps
  lasting about 10 s came at 1:36-1:38 PM and five times between 1:50 and 1:54;
  the 890M sessions had similar ones. Cause unknown; log the foreground window
  next time to rule out alt-tabbing.

- **poe2-9070xt-60hz-fsr (2026-12-19 evening, first 120 min of a 169-minute
  session, 9070 XT, FSR Quality, 28 W):** 56.9 fps, 4.08% held (16,671 of 16,690
  GPU-limited), 1% low 37.5, GPU busy median 17.4 / P95 19.7 ms, as flat as
  before. Eight bursts of about 10 s at roughly 10 fps or less: 9:08, 9:09, 9:10, 9:11,
  9:49, 9:50, 10:24 and 10:26 PM. They match no foreground change, loading
  screen or capture by an item-overlay tool. Both core clusters averaged 64-85% busy and the
  game's busiest thread went from about 30% to 80% of a core, so the game's own
  threads are involved; the trigger is unknown. A build and replay by another
  agent overlapped the first four, nothing found for the rest.
  Thermal throttling is the likely cause: the same 10 s pattern was measured
  after the session (see machine.md's gotchas), but no temperatures were logged
  during play. Seconds with the CPU under 40% busy averaged 57-60 fps; with it
  over 60%, 37-47 fps.
- **Driver reset (2026-12-19 10:52:10 PM, after that capture):** the game logged
  `Device Removed. Reason: 0x887a0006` (`DXGI_ERROR_DEVICE_HUNG`), AMD's bug
  report tool opened, and the game rebuilt its device in 17 s and played on
  until the user quit at 11:32 PM with no second reset. The adapter kept its LUID
  and Windows logged no PnP or WHEA event, so the card didn't drop off the bus.
  The user may have just set the laptop down, so a jostled OCuLink plug is
  possible, not confirmed. It is the only reset in the game's log. Driver
  32.0.32031.5009.

## Settings (RX 9070 XT)

Applied 2026-12-18 at a 60 fps target on the internal panel; it runs at about
57 fps (see Captures). The
other keys keep the values from before tuning (shadows High, lights and
screen-space effects 2, water 1, dynamic resolution at 60, GI 0).

| Setting | Key | Before | After | Why |
|---|---|---|---|---|
| Upscaler tier | `upscale_quality`, `upscale_resolution` | UltraQuality | Quality | Headroom first, then go up. `upscale` stays `FSR`, the menu's only FSR option: `FSR4` isn't a valid value, and the game fell back to NIS with it. |
| Dynamic culling | `use_dynamic_particle_culling2` | false | true | Drops non-critical particles only when the frame rate falls; endgame particles load the CPU too. |
| Frame limiter | `framerate_limit_enabled` | false | true (`framerate_limit` 60) | Even pacing at the panel's 60. |

## Per-GPU profiles

The game is in `~/.config/gpu-profiles/gpu-profiles.json` with both profiles.
Its settings file is an INI, so only the 13 `[DISPLAY]` keys the profiles
name switch with the GPU; key bindings and UI options stay shared.

- **rx-9070-xt:** the RX 9070 XT table above.
- **890m:** the table above.

## Next steps

The user found the machine too warm to hold at 35 W with FSR Balanced. FSR is at
Performance and the AC TDP at 28 W since 2026-12-16. The first session at 28 W
shared the CPU with builds; the second had none and still dipped. If
28 W holds 40, make it a Motion Assistant profile for `PathOfExileSteam`, so
other games keep 35 W; go lower only if it's still too warm.

On the 9070 XT, first A/B vsync off (then dynamic resolution off) at the login
screen with the limiter off: the flat 17 ms shows there too. If vsync is the
cause, turn it off and cap with the profile's `rtssLimit` 60.

The game's `logs\Client.txt` stamps area changes (`[LOADING SCREEN]` with a
duration), driver resets (`Device Removed`) and passive points: match stalls
against it before asking the user. Captures stop at the 2-hour limit on
background commands. If the driver resets again with the laptop still, look at
the driver version first, then DirectX 11 or Vulkan.

Log temperature, package power and clocks beside the next capture, with the
vents clear, to confirm that the 10 s bursts are throttling. Don't ask the user
what was happening at a given time; they don't remember. Capture again
in later, busier content: P95 GPU busy already sits at the 25 ms limit.

- **Fights dip, GPU-limited:** `screenspace_effects` and `light_quality` went
  to 0 on 2026-12-17 (untested), since that adds no heat. If fights still dip,
  30 W.
- **Fights dip, CPU-limited, or stalls during fights:** A/B Vulkan against
  DirectX 12.
