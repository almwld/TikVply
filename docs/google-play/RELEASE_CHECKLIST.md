# Tikreelsd Player — Google Play Release Checklist

## Release identity

- App name: Tikreelsd Player
- Android application ID: com.tikvply.tikvply
- Current version: 1.3.0 (versionCode 6)
- Release branch: release/google-play-ready
- Play artifact required: signed Android App Bundle (.aab)
- Upload key alias: tikreelsd-upload (private key material must remain outside Git)

## Before generating the production AAB

- [ ] Confirm the Play Console application ID is exactly com.tikvply.tikvply. Application IDs cannot be changed after publication.
- [ ] Confirm the final display name and remove all old TikVply / Plytired video branding from visible UI and notifications.
- [ ] Audit the complete source, permissions, network behavior, and all third-party SDKs.
- [ ] Resolve the Data safety worksheet and publish the final privacy policy at a public HTTPS URL.
- [ ] Verify the upload key is the intended key for this Play app; enable Play App Signing in Play Console.
- [ ] Ensure versionCode is greater than every version already uploaded to this Play app.
- [ ] Build a release AAB signed with the upload key; verify its signature and certificate fingerprint.
- [ ] Run static analysis, automated tests, install/update tests, and real-device playback/permission tests.
- [ ] Test Android 13/14 media permission flows, partial media access, background playback, notification permission, and Android 15+ behavior.
- [ ] Confirm no debug signing, test endpoints, placeholder content, or secrets are included.
- [ ] Verify the AAB in Play Console's App Bundle Explorer and complete the pre-launch report.

## Store assets still required

- [ ] 512 × 512 PNG app icon, opaque (no alpha channel).
- [ ] 1024 × 500 feature graphic.
- [ ] At least two genuine screenshots captured from the final running app; do not use mockups as product screenshots.
- [ ] Public privacy policy URL and support contact.
- [ ] App access instructions if any gated functionality exists.
- [ ] Content rating questionnaire.
- [ ] Target audience / children declarations.
- [ ] Data safety form based on verified data flows.
- [ ] Ads declaration and app category.
- [ ] Countries, pricing, and release track selection.

## Current readiness

The repository contains store-listing drafts and review checklists. This branch does **not** itself contain a production-signed AAB, approved privacy policy, final icon/feature graphic, or genuine app screenshots. Therefore it is a release-preparation branch, not yet a verified upload-ready submission.
