# Releasing Voice by Default

The stable app reads the signed `appcast.xml` attached to the latest GitHub release. Keep the Sparkle signing key in Keychain under `com.remnantsecurity.voicebydefault`. Compare its public half with `app/VoiceApp/SparklePublicKey.txt`. Stop if it differs. An unrelated new key would strand existing installations.

## Prepare the build

1. Increase both version fields in `scripts/build-voiceby.sh`. Give every release a higher numeric `CFBundleVersion`. Use a three-part marketing version such as `0.3.0`.
2. Test on an Apple silicon Mac. Follow [Repository Guidelines](AGENTS.md). The optional live catalog check uses Hugging Face metadata.

   ```sh
   VOICEBY_CHECK_CATALOG=1 swift test --package-path app/VoiceApp --filter liveCatalog
   ```

3. Use the Developer ID Application identity in `SIGN_ID`. Set `NOTARY_KEY` to the private key file path and supply `NOTARY_KEY_ID` and `NOTARY_ISSUER` outside the repository. With authorization to submit to Apple, run `NOTARIZE=1 scripts/build-voiceby.sh`. Confirm acceptance and stapling.
4. Set `SPARKLE_BIN` to the tools directory from the Sparkle release pinned in [Package.swift](app/VoiceApp/Package.swift). Put the plain-text update notes outside the repository. Package once into a new directory.

   ```sh
   out="$(mktemp -d)/distribution"
   scripts/package-voiceby-update.sh "$out" "$HOME/Downloads/release-notes.txt"
   (cd "$out" && shasum -a 256 -c SHA256SUMS)
   ```

The script verifies the bundle, architecture, Gatekeeper result and key, then signs the archive and feed. Editing either file invalidates its signature. Preserve the exact ZIP for both stores.

## Publish and check the result

- Update the README, Pages guide, download sizes, SHA-256 and structured data from the final archive. Preserve dated captions on captures. Run the complete test gate on the release tree. Confirm that source and build inputs still match the notarized build.
- Merge the release PR after required checks pass. Target the merged commit with a draft release tagged `v<version>`. Attach `Voice-by-Default-<version>-arm64.zip`, `appcast.xml` and `SHA256SUMS`. Download the draft assets and check their hashes before making the release public.
- Mark that stable release latest. Fetch [the live feed](https://github.com/itrimble/coding_voiceby_default/releases/latest/download/appcast.xml), verify its signature, and check that the enclosure resolves to the expected archive bytes. Run **Check for App Updates…** in the installed app. Test an upgrade from the previous Sparkle-enabled build when available.
- Check the [guide](https://itrimble.github.io/coding_voiceby_default/), app catalog, and Gumroad listing from a signed-out session. Keep the same ZIP on both download channels. If you find a release defect, publish a corrected build with a higher build number.
