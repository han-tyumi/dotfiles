# YARG (v0.15.0 Stable, Unity)

- **Status:** verified 2026-12-11 on the 890M (no eGPU) at 1080p 60 Hz on the
  living-room TV: a 90 s song capture was `Steady` with 0 held frames.
- **Executable:** `D:\YARC\YARG Installs\9818eb6a-1f11-4658-a752-df5180f6fa90\installation\YARG.exe`,
  started from a non-Steam shortcut with `-download-location "D:\YARC"` so it
  finds the launcher's venue folder.
- **Config:** `%USERPROFILE%\AppData\LocalLow\YARC\YARG\release\settings.json`
  (backup `settings.json.bak`). Graphics settings apply live from the in-game
  menu; edit the file only with YARG closed.
- **Target:** 60 fps on a 3840x2160 60 Hz TV over HDMI from the 890M.
- **Song-start marker:** `Current high score for player` in
  `...\LocalLow\YARC\YARG\Player.log`; `Exiting song` marks the end. A capture
  can wait on the first line so it covers gameplay rather than menus.

## Applied settings

| Setting | Before → after | Why |
|---|---|---|
| Resolution | native 3840x2160 → 1920x1080 @ 60 Hz | At 4K the 890M took 44 ms GPU per frame (22 fps). |
| VenueRenderingQuality | NativeAA → Quality | Renders only the venue at a lower scale; highway, notes and lyrics stay at full resolution. |

Other options, from `SettingsManager.Settings.cs` and `GraphicsManager.cs` at
v0.15.0: `LowQuality` drops Unity's quality level for the whole game;
`VenuePostProcessing`, `DisableBloom` and `DisableFilmGrain` cut venue effects;
`VenueAntiAliasing` is already None.

## Captures

| Label | Output | Venue | Avg fps | 1% low | Held | GPU busy median / P95 |
|---|---|---|---|---|---|---|
| yarg-tv-4k | 4K | NativeAA | 22.3 | 14.9 | 84% | 44.4 / 55.0 ms |
| yarg-tv-1080p | 1080p | NativeAA | 59.8 | 54.2 | 0.36% | 13.4 / 16.7 ms |
| yarg-tv-1080p-venue-quality (song) | 1080p | Quality | 60.0 | 54.5 | 0% | 9.0 / 12.1 ms |

## Next steps

- 1440p with the venue at Performance renders the venue at the same 720p as
  1080p Quality; it would sharpen the highway if the GPU holds it. Untested.
- 4K needs the RX 9070 XT eGPU.
