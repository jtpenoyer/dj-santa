# SoundVolumeCommandLine (svcl.exe) — optional ducking fallback

This folder is empty in git. On Jeff's Windows PC, run
`helper\Install-SoundVolumeView.bat` once (while online). That script downloads
the official 64-bit zip from NirSoft, checks SHA256, and extracts `svcl.exe`
here.

- Official page: https://www.nirsoft.net/utils/sound_volume_command_line.html
- Official zip (x64): https://www.nirsoft.net/utils/svcl-x64.zip
- Pinned SHA256 of the zip (SoundVolumeCommandLine 1.28, dated 2026-01-07):
  `7ba008e9ece8b3eda323ef01711e4647eb7f40b28dc25f98b2ed6a738810bfcd`
- Pinned SHA256 of the inner `svcl.exe`:
  `0c4738296d253495bc995da7b5938e27b306c8f204dc9f7d4d5d455f1d8d3e38`

The autopilot uses this only when the Core Audio COM path cannot hold a
session. A fade is a series of `/SetVolume "chrome.exe" <percent>` calls.
Do not use a copy from a third-party download site.
