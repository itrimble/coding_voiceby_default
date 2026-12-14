# Repository Guidelines

## Project Structure

- `app/VoiceCore/` owns hotkeys, dictation state, model storage and text processing. Keep speech engines and AppKit code in `app/VoiceApp/Sources/`.
- `VoiceBy/Resources/` under that source directory holds menu templates and listening sounds. Bundle icons and vector sources live in `branding/`.
- `menubar/` contains Voice Bar, the separate Handy controller. `narrator/` handles spoken agent replies. Keep harness-specific event translation in `narrator/adapters/`.
- Edit defaults in `config/` and installers in `scripts/`. Use a temporary home directory for installer tests.

## Build and Run

Run commands from the repository root. The standalone app targets macOS 14 or later and uses Swift 6.

- `swift build --package-path app/VoiceApp --product VoiceBy` builds the executable.
- `scripts/build-voiceby.sh` runs both Swift test suites, packages the release app and signs it. Set `SIGN_ID` to select a signing identity.
- `open "app/VoiceApp/.build/Voice by Default.app"` launches the bundle. Check the hotkey and permissions in Settings.
- `python3 narrator/voice.py --help` lists narrator commands without playing audio.

## Coding Style

Use four spaces in Swift and Python, and two in Bash. Use `UpperCamelCase` for Swift types, `lowerCamelCase` for members and `snake_case` for Python functions. Quote shell expansions and use hyphenated script names. Keep hook output off stdout.

## Testing

Run `swift test --package-path app/VoiceCore` and `swift test --package-path app/VoiceApp`. Put Swift Testing cases in the matching package’s `Tests/` directory using `*Tests.swift`. Name tests after observable behavior. Reproduce bugs with a failing regression test first. Real-model tests skip when models are absent.

CI checks shell syntax and runs Python `unittest` cases in `tests/test_*.py` with Node.js for adapter fixtures.

```bash
for f in scripts/*.sh tests/*.sh; do bash -n "$f" || exit 1; done
VOICE_STACK_HOME="$(mktemp -d)" python3 -m unittest discover tests -v
```

## Commits and Pull Requests

Write short imperative subjects such as `Add VoiceCore hotkey tests`. Omit co-author trailers. Open a pull request from a feature branch. Link the issue, describe configuration or asset changes, list commands run and include screenshots for UI work. Wait for required checks before merging. Keep recordings, transcripts, signing keys and `.env` files out of Git.
