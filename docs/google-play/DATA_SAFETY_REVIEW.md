# Google Play Data Safety — Review Required

This is an engineering worksheet, not a completed Data safety declaration. Do not submit answers until each item is verified against the complete release build, SDK behavior, and any enabled services.

## Known Android capabilities in the current build workflow

- Video library access: READ_MEDIA_VIDEO.
- Android 14 selected-media access: READ_MEDIA_VISUAL_USER_SELECTED.
- Legacy external-storage permission is included for older Android versions and should be capped at API 32.
- Notifications: POST_NOTIFICATIONS, used for media playback controls.
- Foreground media playback: FOREGROUND_SERVICE and FOREGROUND_SERVICE_MEDIA_PLAYBACK.
- INTERNET is declared by the generated app; verify which features or SDKs actually use network access.

## Must verify before completing Play Console

- [ ] Does any account/profile/authentication flow send personal data to a server?
- [ ] Does the upload screen transmit media or metadata? Identify destination, purpose, retention, and deletion behavior.
- [ ] Do analytics, crash reporting, advertising, attribution, or third-party SDKs collect identifiers or diagnostics?
- [ ] Are media files ever transmitted off-device, or are they only read/shared locally?
- [ ] Are precise/coarse location, contacts, device identifiers, or other sensitive data accessed?
- [ ] Are data encrypted in transit and at rest where applicable?
- [ ] Can users request deletion of server-held data, if any?
- [ ] Does the privacy policy accurately disclose all collection, sharing, retention, and deletion?
- [ ] Are all declared permissions necessary for core user-facing functionality?

## Conservative current declaration status

**Not ready to submit.** The repository contains auth/feed/upload-related code as well as local-media functionality. The README's local-first description alone is not sufficient evidence to answer the Data safety form. Complete a code and dependency audit and test network behavior before selecting any “no data collected” answer.
