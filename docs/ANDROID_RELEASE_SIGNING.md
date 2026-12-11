# Android release signing

The Android CI workflow intentionally uses Flutter's generated debug signing key for pull-request validation when no release key is configured. A version tag such as `v1.3.0` is different: the workflow refuses to publish it unless a production upload keystore is configured.

## Create an upload keystore

Run this locally on a trusted computer. Keep the keystore and its passwords private.

```bash
keytool -genkeypair -v \
  -keystore upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias upload
```

Create a single-line Base64 representation:

- Linux: `base64 -w 0 upload-keystore.jks`
- macOS: `base64 < upload-keystore.jks | tr -d '\n'`

## Configure GitHub Actions secrets

In the repository, open **Settings → Secrets and variables → Actions** and add these repository secrets:

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | The single-line Base64 keystore data |
| `ANDROID_KEYSTORE_PASSWORD` | The keystore password |
| `ANDROID_KEY_ALIAS` | The alias used when creating the key |
| `ANDROID_KEY_PASSWORD` | The key password |

Do not put these values in source files, workflow YAML, issues, pull-request comments, or chat messages. Do not commit `upload-keystore.jks` or `key.properties`.

## Release behavior

- Pull-request builds may use the debug key for CI validation; their AAB is a CI artifact, not a Play Store upload package.
- Version-tag builds require all four secrets and use the configured upload keystore for APK and AAB signing.
- The workflow verifies the AAB signature and stops before publishing a tag release if signing secrets are missing or incomplete.
- Keep secure offline backups of the keystore and passwords. Losing an upload key can complicate future app updates; use Google Play App Signing and follow Google's upload-key reset process if necessary.
