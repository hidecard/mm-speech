# Signing Mm Speech releases

How to sign the Android, Windows, and macOS builds so users stop hitting
"unknown developer" warnings, and so Android updates install cleanly.

**No key, certificate, or password is ever committed to this repo.**
`.gitignore` already blocks `*.jks`, `*.keystore`, and `key.properties`.
Every credential below is created and held by the maintainer (Smith) and
reaches CI only through GitHub Actions secrets.

## Current state (v1.2.1 — unchanged since v1.1.2)

| Platform | Signed? | What users see today |
| --- | --- | --- |
| Android | Cached CI debug key (interim) | Updates install over previous builds **as long as the Actions cache entry survives**; still not a real release identity (see below). v1.0.2 → v1.1.0 failed with "Conflicting app signatures" because each CI runner generated a fresh debug key. |
| Windows | No | SmartScreen: "Windows protected your PC" → *More info* → *Run anyway*. |
| macOS | No | Gatekeeper blocks first launch; right-click → *Open*, or the `xattr` workaround below. |
| Linux | n/a | DEB is unsigned; normal for direct-download packages. |

Recommended order: **Android first** (free, ~15 minutes, do it before the
user base grows — every month of delay means more users hit the one-time
reinstall). Windows and macOS both cost money; do them when the audience
justifies it.

---

## Android

The build is already wired: `android/app/build.gradle.kts` signs the
release build with a real keystore **only if** all four environment
variables are set, and falls back to the debug key otherwise (so CI test
builds and `flutter run --release` keep working). If only some of the
four are set, the build fails on purpose instead of silently shipping a
debug-signed "release".

| Variable | Meaning |
| --- | --- |
| `MM_SPEECH_KEYSTORE_PATH` | Path to the keystore file on the build machine |
| `MM_SPEECH_KEYSTORE_PASSWORD` | Keystore (store) password |
| `MM_SPEECH_KEY_ALIAS` | Key alias inside the keystore (`mm-speech`) |
| `MM_SPEECH_KEY_PASSWORD` | Key password |

### Interim: stable CI debug key via Actions cache

Until the release-keystore secrets below exist, the workflow
(`build-android` job) restores `~/.android/debug.keystore` from the
Actions cache (`mm-speech-ci-debug-keystore-v1`), generating it once
on a cache miss and saving it back immediately. Every APK then carries
the **same** debug signature, so updates install in place and keep
models/history. The verify step prints the certificate SHA-256
fingerprint (`apksigner verify --print-certs`) on every run — compare
it across releases; a change means the key changed.

Limits, honestly:

- **Cache eviction breaks it.** GitHub evicts caches unused for 7 days
  and under LRU pressure (10 GB per repo). An evicted entry means the
  next build mints a new key and users hit the signature conflict
  again. Regular pushes keep it alive; it is not a guarantee.
- **Seed it from `main` first.** Caches are scoped: a cache created on
  the default branch is readable by other branches/tags, but one
  created only on a tag may not be reused by `main`. Push to `main`,
  check the fingerprint in the log, then tag the release.
- **One-time uninstall is still unavoidable for the next APK.** The
  v1.0.2 and v1.1.0 debug keys lived on runners that no longer exist,
  so the first cached-key build has a third, different signature:
  uninstall first (models/history lost), then updates work.
- The debug key's password is the well-known `android`, and anyone
  with cache access could extract it — acceptable only because it is
  a debug identity, never a release one.

Options considered and rejected:

| Option | Why not |
| --- | --- |
| Commit a shared debug keystore to the repo | Public repo = anyone can sign a malicious APK that Android accepts as an update to Mm Speech. Never. |
| Deterministic key from a public seed/string in the workflow | Same problem: anyone can regenerate the private key. |
| Deterministic key from a secret seed | Needs a secret anyway — if a secret exists, store the real keystore in it (below); custom deterministic RSA generation is fragile extra code. |
| Cache the keystore (chosen, interim) | No key in the repo, stable across runs, but eviction can break it. |
| Release keystore in GitHub secrets (permanent) | The real fix; needs the maintainer to create the keystore once (next section). |

### 1. Create the keystore (once, on your own machine)

You need a JDK — `keytool` ships with it (Temurin 17, the same JDK CI
uses, or the JBR bundled with Android Studio). Run:

```sh
keytool -genkeypair -v \
  -keystore mm-speech-release.jks \
  -storetype PKCS12 \
  -keyalg RSA -keysize 2048 \
  -validity 10000 \
  -alias mm-speech
```

- `-validity 10000` ≈ 27 years. Android requires the certificate to
  outlive the app; never use a short validity.
- It asks for a **keystore password** — pick a strong one and store it in
  a password manager. Then it asks for name/organization/country; these
  become the certificate identity shown to anyone who inspects the APK.
  Use your real name or project name and country `MM`.
- It then asks for a **key password** for alias `mm-speech`. With PKCS12
  this is normally the same as the keystore password (just press Enter).
  Using the same password for both is fine and simpler.

Verify what you made and record the fingerprint somewhere safe:

```sh
keytool -list -v -keystore mm-speech-release.jks -alias mm-speech
```

Note the `SHA-256` certificate fingerprint — that is the app's permanent
identity on Android.

### 2. Back it up like it is irreplaceable — because it is

> **If you lose this keystore (or its password), you can never update
> the installed app again.** Android only accepts an update signed with
> the same key. There is no reset, no support ticket, no recovery for
> direct APK distribution. The only way forward would be a new
> `applicationId` and asking every user to uninstall and reinstall a
> "different" app.

Keep at least two copies in different places (e.g. password manager
attachment + an encrypted USB drive or private cloud folder), plus the
passwords in the password manager. Never put the file in this repo, in
chat, or in email.

### 3. One-time cost: current installs must uninstall/reinstall

Every build up to now (through v1.1.0) is **debug-signed**. The first
release-signed APK has a different signature, and Android refuses to
install it over a debug-signed copy ("App not installed" / signature
mismatch). Plainly:

- Users (including you, on your test phone) must **uninstall Mm Speech
  first, then install the signed build**.
- Uninstalling deletes app data: **downloaded models, history, and
  settings are lost** and models must be downloaded again.
- This happens **once**. After that, every future release signed with
  this keystore updates in place and keeps data.

Say this clearly in the release notes of the first signed release.

### 4. Give CI the keystore via GitHub secrets

Base64-encode the keystore so it can live in a secret:

```sh
# Linux
base64 -w0 mm-speech-release.jks > mm-speech-release.jks.b64
# macOS
base64 -i mm-speech-release.jks | tr -d '\n' > mm-speech-release.jks.b64
```

```powershell
# Windows PowerShell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("mm-speech-release.jks")) |
  Set-Content -NoNewline mm-speech-release.jks.b64
```

In the GitHub repo: **Settings → Secrets and variables → Actions → New
repository secret**, and add all four:

| Secret name | Value |
| --- | --- |
| `MM_SPEECH_KEYSTORE_BASE64` | Contents of `mm-speech-release.jks.b64` |
| `MM_SPEECH_KEYSTORE_PASSWORD` | Keystore password |
| `MM_SPEECH_KEY_ALIAS` | `mm-speech` |
| `MM_SPEECH_KEY_PASSWORD` | Key password |

Delete the `.b64` file afterwards — it is the keystore in another form,
and `.gitignore` does not cover `*.b64`.

### 5. Workflow change (decode + pass env to the build)

In `.github/workflows/build.yml`, in the `build-android` job, add a
decode step before **Build APK (arm64)** and add the four env vars to
that step's existing `env:` block (keep `ORT_CXX_STDLIB: ""`):

```yaml
      - name: Decode release keystore (if secrets are set)
        env:
          MM_SPEECH_KEYSTORE_BASE64: ${{ secrets.MM_SPEECH_KEYSTORE_BASE64 }}
        run: |
          if [ -n "$MM_SPEECH_KEYSTORE_BASE64" ]; then
            echo "$MM_SPEECH_KEYSTORE_BASE64" | base64 -d > "$RUNNER_TEMP/mm-speech-release.jks"
            echo "Release keystore decoded."
          else
            echo "No MM_SPEECH_KEYSTORE_BASE64 secret; APK will be debug-signed."
          fi
```

```yaml
      - name: Build APK (arm64)
        env:
          ORT_CXX_STDLIB: ""
          MM_SPEECH_KEYSTORE_PATH: ${{ runner.temp }}/mm-speech-release.jks
          MM_SPEECH_KEYSTORE_PASSWORD: ${{ secrets.MM_SPEECH_KEYSTORE_PASSWORD }}
          MM_SPEECH_KEY_ALIAS: ${{ secrets.MM_SPEECH_KEY_ALIAS }}
          MM_SPEECH_KEY_PASSWORD: ${{ secrets.MM_SPEECH_KEY_PASSWORD }}
        run: |
          # ... existing commands unchanged ...
```

Wait — if the secret is absent, the decoded file does not exist but
`MM_SPEECH_KEYSTORE_PATH` is still set (non-empty), so Gradle sees a
full set of variables pointing at a missing file and the build fails.
Two safe ways to handle that; pick one:

- **Simplest:** only add the workflow change once the four secrets
  exist. Until then CI keeps producing debug-signed APKs exactly as
  today.
- **Or** make the decode step write the path to `$GITHUB_ENV` only when
  the secret is present, and drop `MM_SPEECH_KEYSTORE_PATH` from the
  step `env:`:

  ```yaml
            echo "MM_SPEECH_KEYSTORE_PATH=$RUNNER_TEMP/mm-speech-release.jks" >> "$GITHUB_ENV"
  ```

  The other three vars come from secrets and are empty strings when the
  secrets don't exist, which Gradle treats as "not set" — so the build
  falls back to debug signing cleanly.

The keystore lands in `$RUNNER_TEMP`, outside the checkout, and is wiped
with the runner. Never decode it into the workspace.

### 6. Local signed build (optional, to test before CI)

```sh
export MM_SPEECH_KEYSTORE_PATH=/path/to/mm-speech-release.jks
export MM_SPEECH_KEYSTORE_PASSWORD='...'
export MM_SPEECH_KEY_ALIAS=mm-speech
export MM_SPEECH_KEY_PASSWORD='...'
flutter build apk --release --target-platform android-arm64
```

### 7. Verify the APK really is release-signed

```sh
# Android SDK build-tools:
apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
# or without the SDK:
keytool -printcert -jarfile build/app/outputs/flutter-apk/app-release.apk
```

The SHA-256 fingerprint must match the one from step 1 — and must **not**
be the well-known Android debug certificate (`CN=Android Debug`).
Check this on the first signed release asset before announcing it.

### If Mm Speech ever goes on Google Play

Enroll in **Play App Signing**: Google holds the real app-signing key
and this keystore becomes only the *upload key*. A lost upload key can
then be reset through Play Console support, which removes the
lose-it-forever risk above. Note the Play-distributed APK would carry
Google's signing key, so it still could not update over a
GitHub-release APK signed with this keystore (or vice versa) — users
stick to one channel. For today's GitHub-release distribution, this
keystore **is** the identity; treat it accordingly.

---

## Windows

Unsigned today, so SmartScreen shows "Windows protected your PC" and the
user must click *More info → Run anyway*. Signing removes the
"unknown publisher" part; SmartScreen reputation then builds up over
downloads/time for that certificate.

Options, cheapest first:

1. **SignPath Foundation (free for open source).** Mm Speech is a public
   open-source repo, which qualifies for free code signing through
   [SignPath](https://signpath.org/) (apply as an OSS project; builds
   sign through their GitHub Actions integration). This is the best fit
   if accepted — $0 and no token to manage.
2. **Azure Trusted Signing (~US$10/month).** Microsoft's cloud signing
   service; no hardware token, integrates with GitHub Actions
   (`azure/trusted-signing-action`). Catch: identity validation is
   limited to eligible organizations/individuals in supported countries —
   check eligibility for a Myanmar-based individual before counting on
   it.
3. **OV certificate (~US$200–400/year)** from a CA (Sectigo, DigiCert,
   SSL.com, …). Since June 2023 all code-signing certificates are issued
   on a hardware token or cloud HSM, so CI signing needs the CA's cloud
   signing product or a self-hosted runner with the token plugged in.
   SmartScreen reputation builds gradually with clean downloads.
4. **EV certificate (~US$300–500/year).** Same token/HSM requirement,
   stricter identity vetting. EV used to grant instant SmartScreen
   reputation; Microsoft has been phasing that out, so today EV mainly
   buys stronger identity assurance, not an instant pass. Hard to
   justify for this project.

Signing itself, once a certificate is available to the build machine:

```powershell
signtool sign /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 /a `
  build\windows\x64\runner\Release\mm_speech.exe
signtool verify /pa /v build\windows\x64\runner\Release\mm_speech.exe
```

- `/a` auto-selects the best certificate from the machine store (token /
  HSM route). With a `.pfx` file instead: `/f cert.pfx /p <password>` —
  but a password-protected `.pfx` in a GitHub secret is exactly the kind
  of credential that must never be committed; keep it in secrets only.
- **Always timestamp** (`/tr … /td SHA256`): the signature stays valid
  after the certificate expires.
- Sign the `.exe` before zipping the release bundle. If an installer
  (Inno Setup / MSIX) is added later, sign the installer too.
- Never commit the certificate, token PIN, or `.pfx` password.

---

## macOS

Unsigned today. A downloaded DMG hits Gatekeeper ("Mm Speech is damaged"
or "cannot be opened because the developer cannot be verified").
Workarounds to tell users until this is signed:

- Right-click (Control-click) the app → **Open** → **Open** again, or
- `xattr -dr com.apple.quarantine "/Applications/Mm Speech.app"`

Proper fix requires the **Apple Developer Program (US$99/year)**:

1. Enroll at developer.apple.com with the Apple ID that will own the app.
   The Team ID from the membership page is part of the signing identity.
2. Create a **Developer ID Application** certificate (for distribution
   outside the Mac App Store — not "Apple Development", not "Mac App
   Store"). Easiest via Xcode → Settings → Accounts → Manage
   Certificates, or the developer portal with a CSR from Keychain
   Access. Export it as a `.p12` with a strong password for CI.
3. Store in GitHub secrets (suggested names): `MACOS_CERTIFICATE_BASE64`
   (base64 of the `.p12`, same encoding trick as Android),
   `MACOS_CERTIFICATE_PASSWORD`, plus notarization credentials —
   either an app-specific password for the Apple ID
   (`APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD`) or, better, an
   App Store Connect API key (`.p8` + key ID + issuer ID).
4. In CI, import the `.p12` into a temporary keychain, then sign with
   the **hardened runtime** (required for notarization) and the app's
   existing entitlements:

   ```sh
   codesign --force --options runtime --timestamp \
     --entitlements macos/Runner/Release.entitlements \
     --sign "Developer ID Application: <Your Name> (<TEAMID>)" \
     "build/macos/Build/Products/Release/Mm Speech.app"
   codesign --verify --deep --strict --verbose=2 \
     "build/macos/Build/Products/Release/Mm Speech.app"
   ```

   Entitlements note: `macos/Runner/Release.entitlements` already
   declares the app sandbox, `com.apple.security.device.audio-input`
   (microphone for Dictate), network client (model downloads), and
   user-selected file access. Keep them as-is for Developer ID
   distribution — sandboxing is allowed and good. If the notarized
   build crashes in the Rust/ONNX core under the hardened runtime,
   check Console logs before adding anything; the usual suspect would
   be `com.apple.security.cs.allow-unsigned-executable-memory`, which
   should only be added if a crash log proves it is needed.
5. Build the DMG from the signed app, then **notarize** and **staple**:

   ```sh
   xcrun notarytool submit mm-speech-macos.dmg \
     --apple-id "<apple-id>" --team-id "<TEAMID>" \
     --password "<app-specific-password>" --wait
   xcrun stapler staple mm-speech-macos.dmg
   spctl -a -vv -t open --context context:primary-signature mm-speech-macos.dmg
   ```

   Notarization is Apple's malware scan; stapling attaches the ticket
   so Gatekeeper passes even offline. Sign the DMG itself with the same
   Developer ID identity before notarizing if you want the DMG verified
   too.
6. Test the notarized DMG on a Mac that has never run the app:
   download → open DMG → drag to Applications → launch with no
   Gatekeeper dialog, and confirm Dictate (microphone permission
   prompt) and model download still work under sandbox + hardened
   runtime.

Until the $99/year is justified, keep the `xattr`/right-click note in
the README/release notes so macOS users are not stuck.

---

## Checklist for the first signed Android release

- [ ] Keystore created (step 1), fingerprint recorded
- [ ] Two backups + passwords in a password manager (step 2)
- [ ] Four GitHub secrets added, `.b64` file deleted (step 4)
- [ ] Workflow decode step + env added (step 5)
- [ ] Release APK fingerprint verified = keystore fingerprint, not debug (step 7)
- [ ] Release notes warn: uninstall old version first, models/history
      will be lost, one time only (step 3)
