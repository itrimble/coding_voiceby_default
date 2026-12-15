<img align="right" width="96" alt="Voice by Default microphone" src="docs/assets/icon-128.png">

# Voice by Default

**On-device dictation for Apple silicon Macs.** Put the cursor in a note, a message or a terminal. Hold Right Option, wait for red, speak and let go. Your words appear where you were typing.

[**Download 0.3.0 for Mac**](https://github.com/itrimble/coding_voiceby_default/releases/download/v0.3.0/Voice-by-Default-0.3.0-arm64.zip) · [Watch the 33-second tour](https://apps.remnantsecurity.com/voice-by-default/#tour) · [Setup and troubleshooting](https://itrimble.github.io/coding_voiceby_default/) · [Release notes](https://github.com/itrimble/coding_voiceby_default/releases) · [Checksums](https://github.com/itrimble/coding_voiceby_default/releases/download/v0.3.0/SHA256SUMS)

Free · macOS 14 or later · Apple silicon · 15.4 MB ZIP · Developer ID signed and Apple notarized

You can also [get the same ZIP on Gumroad](https://remnantsecurity.gumroad.com/l/voice-by-default). Enter $0 for a free copy or pick an amount to support development.

[![Tests](https://github.com/itrimble/coding_voiceby_default/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/itrimble/coding_voiceby_default/actions/workflows/tests.yml)

## Make your first recording

1. Unzip **Voice by Default**, move it to Applications and open it. Look for a microphone in the menu bar. Upgrading from 0.2.x? Quit the old copy first. Your shortcut and microphone choice carry over.
2. Open **Settings**. Allow Microphone for recording, Input Monitoring for the shortcut and Accessibility for inserting text. Reopen the app if macOS asks.
3. Choose **Manage Models**. Check your language and download size. Choose **Install & Use** or switch to an installed model.
4. Click a blank note. Wait for the amber opening indicator to turn red before speaking. Blue means the mic is off and transcription is underway.

| What you want | What to do |
| --- | --- |
| Dictate a sentence | Hold **Right Option**, speak, release. |
| Talk hands-free | Tap the key once to start and again to finish. A tap lasts under 300 ms by default. |
| Cancel | Press **Esc** during recording. |
| Use AirPods | Choose **Bluetooth headset only** to prevent fallback to the built-in mic. Check the selected input and meter. |
| Recover a missed paste | Select the transcript under **Recent** and press **⌘V**. Automatic paste normally restores the old clipboard. |

Change the key, tap threshold, activation mode or listening sounds in Settings. Reopen the app from Applications if you can’t find the icon.

## Which model fits this Mac?

I wanted a practical answer before committing to a half-gigabyte download. **Manage Models** looks at the chip, language, memory, available storage and installed models. It explains the recommendation and leaves the switch to you.

<a href="docs/assets/models.png"><img src="docs/assets/models.png" width="650" alt="Manage Models recommends the installed English model on an M4 Max"></a>

*The Models window on an M4 Max, captured with isolated settings on December 14, 2026.*

| Speech engine | When to try it | Approximate download |
| --- | --- | ---: |
| Parakeet v2 | English dictation | 464 MB |
| Parakeet v3 | English and 24 other European languages | 483 MB |
| Parakeet Ultra | An alternative multilingual Core ML build to compare manually | 632 MB |
| Apple on-device speech | Supported languages on macOS 26 or later, particularly on smaller Macs | Managed by macOS |

These were the sizes on December 14, 2026. The app checks before installing and reserves 5 GB of free space. [Try the model chooser](https://itrimble.github.io/coding_voiceby_default/#models) for a first-install example.

With v2 and v3 installed for English, the app can compare the median time from release to text for short dictations. It needs at least three samples per model. This comparison measures speed. You’ll have to judge accuracy for yourself.

## Keep the app and models up to date

- In **Manage Models**, click **Check for Model Updates**. Review the revision and size, then choose **Update** or **Update All**. The app verifies files before switching. Cancelling leaves the working copy in place.
- Starting with 0.3.0, choose **Check for App Updates…** from the menu bar. Sparkle verifies the signed update feed and archive. Review the update before installing.
- Turn on either daily check in Settings. Both start off. Apple manages system speech assets separately.

## Where does the text go?

Speech recognition runs locally. The app discards the audio and keeps up to 50 recent transcripts on this Mac by default. Clear history or set the limit to zero in Settings. Clearing it also resets the speed comparison.

Your destination app receives the text. Clipboard managers can see a temporary paste. Choose simulated keystrokes to avoid that clipboard step. The sandboxed release disables shell post-processing.

Model sizes, searches, downloads and revision checks use Hugging Face. App updates use GitHub. Recommendations stay on the Mac. [Read the privacy notes](https://itrimble.github.io/coding_voiceby_default/#privacy).

## Build and contribute

Use an Apple silicon Mac with Xcode 27.2 and Swift 6.4.2 to match the release build. [Xcode 26.6 can hit a Swift compiler crash](https://github.com/itrimble/coding_voiceby_default/issues/10). The deployment target is macOS 14.

```sh
swift test --package-path app/VoiceCore
swift build --package-path app/VoiceApp --product VoiceBy
swift test --package-path app/VoiceApp
```

With an Apple Development identity available, run `scripts/build-voiceby.sh`, then `open "app/VoiceApp/.build/Voice by Default.app"`. Real-model tests skip when their downloads are absent.

- [VoiceCore](app/VoiceCore) owns dictation state, hotkeys, model storage and recommendations. [VoiceApp](app/VoiceApp) hosts the menu bar, capture, speech engines and updater.
- [Contributor guide](AGENTS.md) · [Release checklist](RELEASING.md) · [Report a bug](https://github.com/itrimble/coding_voiceby_default/issues/new?template=bug.md) · [Suggest a feature](https://github.com/itrimble/coding_voiceby_default/issues/new?template=feature.md)
- [Handy, Voice Bar and spoken replies](VOICE-STACK.md) cover the earlier, separate voice stack. The standalone Mac app runs on its own.

Built with [FluidAudio](https://github.com/FluidInference/FluidAudio), [NVIDIA Parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) and [Sparkle](https://github.com/sparkle-project/Sparkle). Model weights download separately. The app bundle includes dependency notices in `Contents/Resources/Licenses`.
