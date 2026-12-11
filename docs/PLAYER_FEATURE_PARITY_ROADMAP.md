# Plytired video — Complete Media Player Roadmap

This document records the product requirements supplied for the production player.
It is a delivery contract, not a claim that every feature is already implemented.

## Product target

A complete Android video and music player with hardware-assisted decoding,
reliable subtitle support, touch gestures, private media storage, offline local
file transfer, and a child-safe playback mode.

## P0 — Playback engine and decoder reliability

- Keep libmpv/media_kit as the primary compatibility engine for the library player.
- Keep one native player owner at a time across the feed and library routes.
- Expose decoder policy only where the Android device and libmpv build support it:
  - Hardware preferred (Android MediaCodec).
  - Automatic fallback to software decoding when hardware decoding fails.
  - Software-only troubleshooting mode.
- Report the active decoder and fallback reason in a diagnostics panel.
- Use FFmpeg/libmpv automatic frame-threading where supported; do not advertise a
  fixed multi-core percentage or force thread counts without device benchmarks.
- Test H.264, HEVC, VP9, AV1 (when device-supported), AAC, MP3, Opus and common
  container combinations against a device capability matrix.
- Preserve playback position and recover gracefully after decoder failure,
  app lifecycle changes, route changes and rapid scrolling.

Acceptance:
- No two player engines own active playback simultaneously.
- Unsupported hardware decode falls back without a permanent loading screen.
- Decoder diagnostics identify hardware/software path without exposing false claims.
- Playback tests cover start, pause, seek, completion, retry and disposal.

## P1 — Subtitle engine

- Support external subtitle selection from the device and embedded subtitle tracks.
- Required compatibility targets:
  - DVD / DVB subtitle streams where supported by the selected demuxer/codec.
  - SSA / ASS with styling and positioning.
  - SAMI / SMI, including Ruby markup where supported.
  - SubRip (.srt), MicroDVD (.sub), SubViewer 2.0 (.sub),
    VobSub (.idx + .sub), MPL2 (.mpl), TMPlayer (.txt), PJS (.pjs),
    and WebVTT (.vtt).
- Provide subtitle controls for enable/disable, track selection, font size,
  text color, outline/background, screen position, delay/synchronization and
  encoding when applicable.
- Keep image-based subtitles (VobSub/DVD/DVB) distinct from text subtitles;
  text styling controls do not apply to bitmap subtitles.
- Validate each format with real sample files and record unsupported edge cases.

Acceptance:
- Every advertised format has a fixture-based playback test on a supported device.
- External subtitle loading does not replace or corrupt the video source.
- Delay and styling changes apply without reopening the video when supported.
- Track labels and language metadata are shown when available.

## P2 — Touch and playback controls

- Pinch to zoom, pan while zoomed, and reset zoom.
- Fit modes: contain, cover, stretch, and original size where meaningful.
- Configurable seek gestures and double-tap seeking.
- Independent brightness and volume vertical gestures with visible feedback.
- Subtitle swipe/position/size gestures, with an option to disable gestures.
- Complete audio-only playback screen with queue, metadata, lock-screen controls,
  headset/Bluetooth actions, and background playback.

Acceptance:
- Gestures do not conflict with system navigation or subtitle controls.
- All gestures have accessible on-screen alternatives.
- Zoom resets predictably when changing media.

## P3 — Privacy folder

- Create an app-private vault backed by Android Keystore-managed encryption.
- Require PIN and/or biometric authentication, with a recovery design that does
  not silently destroy encrypted content.
- Import and export with explicit confirmation and integrity checks.
- Exclude vaulted media from public library indexing and thumbnails.
- Never claim that merely hiding a file is encryption.
- Do not delete the original until the encrypted copy has been verified.

Acceptance:
- Files remain private after app restart and device reboot.
- Wrong PIN/biometric cancellation does not expose content.
- Interrupted import/export can recover without data loss.
- Public MediaStore scans do not reveal vault content.

## P4 — Offline file transfer

- Discover and pair nearby devices using supported Android local-network
  transports (for example Wi-Fi Direct or a verified local Wi-Fi transport).
- Transfer files without mobile data; make the transport and permissions clear.
- Support large files, progress, cancellation, resumable transfer, integrity
  verification, and collision-safe filenames.
- Share videos, music, documents and APK files as ordinary files; do not silently
  install received APKs.
- Use QR pairing as an optional authenticated handoff, not as the only security
  control.

Acceptance:
- Transfer works with mobile data disabled on both devices.
- Interrupted transfers resume or restart safely.
- SHA-256 verification detects incomplete/corrupt files.
- User confirms the destination and overwrite behavior.

## P5 — Kids Lock

- Provide an in-player control lock that prevents accidental taps.
- Provide an optional guided/system screen-pinning instruction for preventing
  navigation away from the app.
- Clearly distinguish in-app touch lock from Android system screen pinning;
  the app must not claim it can block calls, notifications, Home or other apps
  without OS-level support and user authorization.
- Provide an intentional unlock gesture/PIN and accessible fallback.

Acceptance:
- Playback remains controllable by permitted system controls.
- Unlock is reliable and cannot be triggered by ordinary accidental taps.
- UI explains which protections are active on the current Android version.

## P6 — Release validation

- Run format/analyze/unit/widget tests and all Android build variants.
- Validate on physical devices across Android versions and decoder capabilities.
- Keep a fixture matrix for subtitle formats, video codecs, audio codecs,
  aspect ratios, rotations, HDR, variable frame rate and damaged media.
- Publish APK splits, AAB, obfuscation symbols and a truthful release note.
- Do not mark a feature complete until its acceptance criteria and device tests
  are recorded.

## Current verified baseline (repository review)

- The MX library route uses media_kit/libmpv and requests Android MediaCodec
  hardware decoding.
- The legacy feed route uses video_player.
- The shared playback ownership coordinator and its unit tests have been added
  on the MX feature branch; CI and physical-device handoff tests remain required.
- The MX route currently has only basic play/pause UI; it does not yet expose the
  complete subtitle, audio queue, decoder diagnostics or gesture surface.
- The legacy route contains some existing touch controls and an in-player lock,
  but this is not equivalent to a secure vault, device-to-device transfer, or
  OS-level child lock.
- No unsupported codec/format coverage or benchmark percentage is claimed here.
