# Voice by default

Talk to your AI harnesses instead of typing: Claude Code, Codex, Grok, Qwen, OpenCode, the `*-lab` launchers, Claude.app, ChatGPT.app, Cursor, any terminal, any text box. Tuned for AirPods Pro 3 on this Mac.

## The one thing to remember

**Hold Left Command, talk, let go.** Your words appear wherever the cursor is.

That's it. It works in every app because it is not part of any app. [Handy](https://handy.computer) (free, open source) runs in the menu bar, listens only while you hold the key, transcribes **on this Mac** (nothing goes to the cloud), and pastes the text into whatever has focus.

| Move | What it does |
|---|---|
| Hold **Left Command**, talk, release | Record while held, paste on release. The main move. |
| Tap **Left Command** once | Lock recording on, for long rambles. Tap again to stop and paste. |
| **Esc** while recording | Throw it away. Nothing is pasted. |
| **Enter** | You still send. Dictation never presses Enter for you. |

The start/stop chime is off (you turned it off in Handy on 1 Dec 2026). Turn it back on in Handy's window and in `config/handy.json` (`audio_feedback`) if you want to hear when recording starts.

## Two layers

| Layer | Key | Where it works | Engine |
|---|---|---|---|
| **Handy** (system-wide) | hold Left Command | Everything: every CLI, every GUI, every text field | Local model on this Mac (you picked Qwen3-ASR 1.7B during setup) |
| **Claude Code `/voice`** (built in) | hold Space | Inside `claude` only, with a claude.ai login | Anthropic's cloud speech-to-text |

Per harness:

| Harness | Use | Notes |
|---|---|---|
| `claude` (Claude Code CLI) | Space *or* Left Command | Space is the built-in one. It is enabled in `~/.claude/settings.json`; `/voice` toggles it. |
| `claude-lab`, `codex-lab`, other lab launchers | Left Command | `/voice` needs a claude.ai login, so lab sessions rely on Handy. |
| `codex` | Left Command | Codex's own voice key starts a spoken *conversation*, not dictation. Use Handy. |
| `grok`, `qwen`, `opencode` | Left Command | No built-in dictation. |
| Claude.app, ChatGPT.app, Cursor | Left Command | Works in any text box they show. |
| iTerm, Warp | Left Command | Handy pastes through the clipboard; check once in each terminal (drill step 2). |

The key was Left Option at first (ChatGPT.app owns Option+Space on this Mac). On 1 Dec 2026 you switched it to Left Command in Handy's window, so the repo follows. Command on its own types nothing, so holding it can't leave junk in your prompt. The catch is under *Left Command and shortcuts* below.

**Check this on your Mac:** on 11 Dec 2026 Handy's own settings file (`settings_store.json`) lists the transcribe key as Left Shift, not Left Command, and everything on this page below was written for Left Command. I did not find out when or why it changed. Look at Handy's window, and treat the key named in the tables as whatever is set there.

## A five-minute drill

Do this once and it sticks.

1. Open a terminal and start `claude`. Click into the prompt.
2. Hold Left Command, say "list the files in this folder and tell me which one is biggest", release. Read the text. Press Enter.
3. Hold **Space** (Claude's own voice), say the same thing, release. Compare the two transcripts. Use whichever reads better for you. Handy stays on this Mac; Claude's runs in Anthropic's cloud.
4. Tap Left Command (don't hold it). Talk for 30 seconds about something you want built. Tap again. This is how you write a long brief.
5. Hold Left Command, say something, then press **Esc** before releasing. Nothing gets pasted. That's your undo.
6. Open Claude.app or ChatGPT.app and repeat step 2. Same key, same result.

## The menu bar icon (Voice Bar)

A small menu bar app so you can see and flip the two voice switches without a terminal. Its menu follows Handy's: a version line, the switches, a few submenus, `Settings…` (⌘,) and `Quit` (⌘Q).

| Item | What it does |
|---|---|
| **Narration** (tick) | Spoken summaries on or off. Same as `voice on` / `voice off` and `/voice-off` in Claude, so the tick follows whichever you used last. |
| **Dictation (Handy)** (tick) | Pauses or resumes dictation (whatever key Handy is set to) by stopping and starting Handy. |
| Repeat Last Summary, Stop Speaking | `voice again` and `voice stop`. |
| Voice, Speed, Volume | Pick from the menu. Voices are grouped by accent. |
| **Settings…** | A window for voice (with a *Hear it* button), speed, volume, what is said before each summary, and whether scripted runs speak. |
| Open Config File | `~/.voice-stack/config.toml`. |

The icon shows what is off: a waveform when both are on, a crossed speaker when narration is muted, a crossed mic when dictation is paused, a moon when both are off, and a warning waveform when the app can't tell.

**How the switches work.** Narration is the existing mute flag, so nothing new to learn. Handy has no off switch of its own, so the dictation tick stops Handy (a polite SIGTERM, never SIGKILL, after cancelling any recording in progress) and starts it again through its LaunchAgent, the only route that keeps the speech model on the internal SSD. While paused, the dictation key does nothing and Handy's own menu bar icon is gone. It comes back at login. If Handy won't quit, the app says so and leaves it running.

**Settings are written to `~/.voice-stack/config.toml`** through `voice set`, one line at a time, comments untouched, with the previous file kept as `~/.voice-stack/backups/config.toml.last-set`. They apply to the next summary. Re-running the installer keeps your values (it only adds whole missing sections).

Install it (the Swift build goes through the build fleet, as everything heavy does here):

```bash
buildctl run --project "$PWD" --agent claude --requires swift --os macos --memory-gb 3 --disk-gb 6 \
  --output menubar/.build/release/VoiceBar -- bash scripts/build-menubar.sh   # runs the tests, then builds
scripts/install-voice-out.sh    # the menu needs `voice state` and `voice set`, which older installs lack.
                                # This re-runs the whole voice install: it also rewrites and restarts the Kokoro
                                # LaunchAgent and enables the Hermes plugin. To update only the command, copy
                                # narrator/appstate.py, commands.py and voice.py into ~/.voice-stack/lib/
scripts/install-menubar.sh      # wraps the binary in an app, signs it ad hoc, starts it at login
```

Quit from its menu stops it until the next login. `scripts/uninstall.sh` removes it; `scripts/doctor.sh` checks it.

## The standalone app (branch `feat/standalone-app`)

Voice Bar wraps Handy. The standalone app in `app/` handles dictation itself. It runs without Handy or Python. The default key is Right Option. If you’ve changed it, the menu shows the current key and gesture. Narration still lives in the separate narrator.

- **Models are swappable and capped.** Parakeet v2, v3 and Ultra (Core ML, Neural Engine) plus Apple's built-in recogniser. The Models window installs, updates, removes and swaps them, searches Hugging Face, and takes a repo laid out like a built-in one. Nothing over 4 GB installs, and 5 GB of disk is always left free.
- **Six menu bar marks.** Pick a design in **Menu Bar Icon** or Settings. The mark turns amber as the microphone opens, red while it records and blue during transcription. It returns to the standard monochrome template when idle. **Pulse while listening** controls the subtle red pulse. Turning it off or enabling Reduce Motion keeps the colors. The six vectors and app icons live in `branding/`. Choose the bundle icon with `BRAND_ICON=01-arc scripts/build-voiceby.sh`.
- **The menu bar item is AppKit, not `MenuBarExtra`.** The mark's pulse needs the button itself: a `TimelineView` inside a SwiftUI status-item label stopped this app's floating windows from being composited at all, and an `NSViewRepresentable` label measured 0×0 and disappeared. `StatusItemController` owns an `NSStatusItem`, builds the menu with `NSMenu`, and hosts Settings and Models in AppKit windows around the same SwiftUI views.
- **Hold or tap.** In **Settings → Dictation**, choose a hotkey and activation mode. The default uses Right Option for both gestures. Hold it while speaking and release to finish, or tap it for less than 300 ms to talk hands-free and press it again to finish. The cutoff uses the key timestamps, so microphone startup time does not count. Adjust the cutoff or select one gesture only in Settings.
- **Recording feedback.** The pill above the Dock shows the same colors as the menu bar. When it turns red and says **Listening**, the timer starts. Release the key or tap again as prompted. Red stays on through the release delay. Blue means the microphone is off and transcription is underway. Press Esc to discard a take. In **Settings → Memory and history**, enable or preview the rising start chime and falling stop chime.
- **An optional polish step (unsandboxed builds only).** Set a shell command in Settings (it gets the cleaned text on stdin and prints the replacement) and the transcript passes through it before pasting. `ollama run`, a Python script or `tr` all work; a failure, a non-zero exit or the timeout keeps the unpolished text. The App Sandbox cannot spawn `/bin/sh`, so the sandboxed build keeps the setting but says post-processing is off.
- **Sandboxed by default.** `app/VoiceApp/VoiceBy.entitlements` turns on the App Sandbox with outgoing network and audio input. Data lives in `~/Library/Containers/com.remnantsecurity.voicebydefault/Data/Library/Application Support/VoiceByDefault`; the installer copies the old unsandboxed folder there once and leaves the original in place as a backup. The global hotkey is a listen-only `CGEventTap` under Input Monitoring, which the sandbox allows; pasting uses the PostEvent privilege (`CGPreflightPostEventAccess`), not the broader Accessibility API the sandbox blocks.
- **Distribution builds.** Version 0.2.3 (5) was signed with Developer ID, notarized by Apple and stapled. Check the installed copy with `xcrun stapler validate "/Applications/Voice by Default.app"` and `spctl -a -vv --type execute "/Applications/Voice by Default.app"`.
- **Reading behind these choices:** [Configuring the macOS App Sandbox](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox), [Notarizing macOS software before distribution](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution), [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice), and Apple's forum answers on [sandboxed event taps](https://developer.apple.com/forums/thread/707680) and [sandboxed dictation paste](https://developer.apple.com/forums/thread/848711).
- **Permissions and hotkey readiness.** The app checks Microphone and Input Monitoring, then confirms that the keyboard listener is running. If the listener drops, it retries. Check Settings for any missing permissions after changing signing identities. Without permission to paste, the menu shows **Clipboard only**.
- **A small command line.** `VoiceBy --help`, `--version`, `--list-icons`, `--set-menu-icon keycap`, `--print-settings`. Useful for scripts and for changing the mark without opening the menu; the setter refuses while the app is running, so a live copy cannot overwrite the change.
- **Build and test.** Run `scripts/build-voiceby.sh` to test, build, bundle and sign. To test separately, run `swift test` in `app/VoiceCore` and `app/VoiceApp`. Four engine tests need installed models. For notarization, supply `NOTARY_KEY`, `NOTARY_KEY_ID` and `NOTARY_ISSUER` through the environment and run `NOTARIZE=1 scripts/build-voiceby.sh`.
- **Install it:** `scripts/install-voiceby.sh` copies the signed bundle to `/Applications` (only over a bundle with the same identifier) and opens it; `--no-open` skips the launch.
- **Checked on 14 Dec 2026.** Version 0.2.3 passed 163 VoiceCore tests and seven VoiceApp tests. Four real-model tests skipped on the build machine. On the installed app, four tap-to-start and tap-to-stop cycles and one hold-to-talk session with Left Option matched the microphone and overlay state.
- **Measured on 5 of my own AirPods dictations (76 s), 11 Dec 2026:** 85 to 152 times faster than real time, 0.05 to 0.14 s to load a model once Core ML has compiled it (the first-ever load took 15 to 17 s), and about 60 to 80 MB of memory growth at peak for the Parakeet models (10 MB for Apple's recogniser; two full runs gave 63 to 77 and 69 to 79). That is this process only. A coarse sample of the Neural Engine and speech daemons beside it grew by 1 to 12 MB, but those daemons serve every app, and the memory the Neural Engine itself holds was not measured.
- **Not measured:** accuracy. My only reference was Handy's own transcript, which is a guess, so the benchmark says how much each model *disagrees with Handy*, not which is right. That needs you to read a script aloud: `scripts/record-readaloud.sh` walks you through 40 prompts (about 15 minutes, AirPods by default) and writes a set that `vbbench compare` scores as a real word error rate. The recordings stay on your Mac, outside git.
- **Verification limits.** The live check covered the hotkey, microphone state and overlay. Text delivery is covered by the fake-recorder test `holdRecordsWhileDownAndPastesOnRelease`. A spoken sentence reaching another app still needs an end-to-end check.
- **Not built yet vs Handy:** a model-based voice-activity gate (Handy ships Silero VAD v6.2; I checked its bundle on 12 Dec 2026), translation, auto-submit, and configurable overlay position/style. The app trims silence with an energy check instead. A language hint exists and is now in Settings; only engines that take one use it.

## How to talk to an agent

- **Think, then hold.** Hold the key when you know your first sentence. Pauses are fine; Handy trims silence.
- **Say it like a ticket.** "In the auth module, rename `getUser` to `fetchUser`, update the callers, then run the tests." Full sentences beat fragments.
- **Spell rare names once.** "the Tuist project, T-U-I-S-T". Better: add the word to Handy's custom words (below) and it will stop being misheard.
- **Read before Enter.** Auto-send is off on purpose. A misheard "don't" becomes "do", and the agent will happily act on it.
- **Dictate, then fix with the keyboard.** Voice for the bulk, keys for the one wrong word. Don't redo a whole take for one word.
- **Paths and code are better typed.** Say "the config file in scripts lib", then fix the path by hand, or paste it.

## AirPods Pro 3: what's tuned, and what's measured

**Set by this repo:**
- **Handy's AirPods mode is switched on.** Handy describes it as: if another Apple device is playing through the AirPods, move them to this Mac while recording so the mic doesn't hand you silence. Handy labels it *experimental*, and I haven't tested it with the iPhone holding the AirPods.
- **Start/stop chime:** off, your choice (volume 60% if you turn it on).
- **Mic = system default**, kept on the AirPods whenever they're connected by the mic helper (see *Which microphone* below).

**Measured on this Mac on 30 Nov 2026** with `scripts/mic-check.sh`:

| | AirPods mic input | AirPods playback |
|---|---|---|
| Mic closed | 24 kHz | 48 kHz |
| Mic open (dictating) | 24 kHz | **24 kHz** |
| Roughly 20–25 s after it closes* | 24 kHz | 48 kHz again |

*Not timed precisely: playback was still 24 kHz 5 s after my test clip and back to 48 kHz about 20 s later, but Handy's onboarding test was also using the mic in that window.

That's Bluetooth headset mode: while the AirPods mic is live, playback drops to call quality. For dictation it doesn't matter, but if music sounds muddy for a few seconds after you dictate, this is why. It's also why "always-on microphone" stays **off** here, because it would keep your AirPods in call quality all day.

**If you want full-quality audio all the time,** dictate into a different mic and keep the AirPods for listening. Leave Handy on *Default* (a named mic there bypasses the helper) and change the order in `config/mics.conf` instead, for example set `HEADSET_MATCH` to a name that never matches. Compare mics first:
```bash
scripts/mic-check.sh --list                 # input devices
scripts/mic-check.sh "AirPods Pro" --play   # 5 s test, plays it back
scripts/mic-check.sh "USB Audio" --play
```

**Two settings to set yourself** in System Settings, then click your AirPods in the sidebar (from Apple's [Switch AirPods between devices](https://support.apple.com/guide/airpods/switch-airpods-between-apple-devices-dev228ba3df8/web) and [Change AirPods settings](https://support.apple.com/en-us/108764)):
- **Connect to This Mac: When Last Connected to This Mac.** Stops the AirPods jumping to your iPhone mid-sentence.
- **Microphone: Automatically Switch AirPods** (the default) is right if you wear both. If you often wear one bud, pick that side.

Not done: the AirPods stem press stays as play/pause. Turning it into a talk button would hijack media control everywhere, and Handy's hold-a-key flow is more reliable.

## Which microphone, and the closed-lid trap

Handy records from the Mac's default input. A small background helper, `scripts/mic-router.sh` (LaunchAgent `local.ian.mic-router`), keeps that set to the best mic you have:

1. **AirPods**, whenever they're connected to this Mac.
2. Otherwise the **MacBook's own mic**, if the lid is open.
3. Otherwise **USB Audio**, the lid-closed mic (change it in `config/mics.conf`).

It switches only when something changes (AirPods connect or disconnect, the lid opens or closes), so a mic you pick by hand stays put until then. The one exception: if the built-in mic ends up selected with the lid closed, the helper swaps it out within about 3 seconds.

**Why the lid matters:** a closed MacBook cuts its built-in mic in hardware. On 1 Dec 2026, with the lid closed, it measured −91 dB, which is exact digital silence, and Handy's log had 26 recordings that came back as "digital silence; nothing was transcribed". The 10 of those I matched to a mic were all the built-in one (the rest rotated out of the log before I could check). The USB Audio input measured live room sound. It's a USB device that reports itself only as "Generic USB Audio" and is also your current speaker output, so it's probably a headset or speakerphone. I haven't tested real speech through it. So with the lid closed, "use the internal mic" can't work. The helper uses USB Audio instead.

Why not Handy's own settings: if you name a mic in Handy and it goes missing (AirPods back in the case), Handy forgets the choice and resets to Default. And its "clamshell microphone" setting wins over connected AirPods whenever the lid is closed. Both are visible in Handy's source (`src-tauri/src/managers/audio.rs`, v0.10.2).

```bash
scripts/mic-router.sh --print   # what it would pick right now
scripts/mic-router.sh --once    # switch to it now
tail ~/Library/Logs/voice-by-default/mic-router.log   # every switch it made
```

## Speed: why it was slow, and what fixed it

**Symptom (30 Nov 2026):** most dictations came back in a fraction of a second, but some took 25–38 seconds.

**Cause:** your Hugging Face cache lives on the external drive (`HF_HOME` points to `/Volumes/2TB External/...`), and that drive is a WD My Passport, a spinning USB hard disk. Handy maps the 2.2 GB model straight from that file, so whenever macOS had dropped the file from memory (after a restart, or under memory pressure), the first dictation read it off the disk.

| Measured on this MBP | Result |
|---|---|
| USB hard drive, uncached read | 115 MB/s |
| Internal SSD, uncached read | ~4,600 MB/s |
| Slow dictations in Handy's log (USB drive) | 25.7 s for 8.3 s of speech; 38.0 s for 3.7 s |
| Model on the SSD, fresh process (`scripts/speed-test.sh`) | 0.45 s load + 1.2 s first pass |
| Every dictation after that | 0.35–0.39 s for 9.8 s of speech (about 25× real time) |

**Fix:** Handy now keeps its own copy of the model on the internal SSD (`~/Library/Application Support/com.pais.handy/hf`, 2.2 GB) and starts at login from the LaunchAgent `local.ian.handy`, which gives it its own `HF_HOME`. Everything else on the Mac still uses the external cache. Bonus: dictation no longer needs the external drive plugged in. Your "Unload model: Never" setting keeps the model in memory too.

**It doesn't matter how Handy starts.** At login the LaunchAgent starts it with its own `HF_HOME`. If you quit it and reopen it from Finder, Spotlight or the Dock, it gets the shared `HF_HOME` on the external drive, but this model's folder there is now a symlink to the SSD copy, so it reads the SSD either way. (Checked: started that way, Handy had the SSD file open, and the first pass took 1.8 s.) The drive's original copy was moved, not deleted, to `voice-by-default-backup/` in your Hugging Face folder. Delete that folder to get the 2 GB back, or leave it; `scripts/uninstall.sh` puts it back.

Edge case: if the external drive is unplugged *and* you open Handy from Finder, it can't find the model folder. The LaunchAgent route (login, or `launchctl kickstart -k gui/$(id -u)/local.ian.handy`) still works without the drive.

**1 Dec 2026, "slow again":** the model wasn't the problem (`scripts/speed-test.sh`: 0.45 s load, 0.32 s per dictation). Two other things were.
- **Silence.** The lid was closed, so every recording from the built-in mic was empty. The overlay sat there and nothing came out. Fixed by the mic helper above.
- **Two hangs in "mute while recording".** You turned on Handy's *Mute while recording* that day. Handy mutes by running `osascript` with no time limit, while holding the lock that stopping a recording needs (Handy's source, `apply_mute`). Once that call took about 77 seconds to return, so your stop press waited 74 s. An earlier stop that same minute never finished before Handy was restarted; I think it was the same hang, but the log can't prove it. The other 56 mutes that day were instant. If the overlay ever sticks on "transcribing" again, turn that setting off in Handy. I left it on because it's your choice.

**Check it yourself any time:** `scripts/speed-test.sh` speaks a test sentence, runs it through Handy's own headless benchmark, and prints load, first-pass and warm times plus the transcript. It doesn't use the mic, doesn't paste anything, and leaves the running app alone.

## Make it smarter

**Custom words.** `config/handy.json` has a list (Claude, Codex, Tuist, Tailscale, Strix, and so on) that Handy nudges near-misses toward. Add the names you keep saying, then run `scripts/install.sh` again. Keep the list short: every entry is a word that a near-miss can be "corrected" into.

**Left Command and shortcuts.** Handy reacts the moment Left Command goes down, and any press shorter than 300 ms counts as a *tap*, which locks recording on. Handy's log on 1 Dec 2026 shows at least five taps of 70–111 ms locking recordings on, which then ran for 3–23 seconds before the next press stopped them. Those were probably Command shortcuts or stray taps. If the recording overlay appears when you didn't mean it to, press Esc. If it keeps happening, either use **Right** Command for shortcuts, or set `shortcut_activation` to `push_to_talk` in `config/handy.json` (hold only, no tap-lock) and re-run the installer.

**Change the key.** Edit `bindings.transcribe.current_binding` in `config/handy.json` (for example `"fn"` for the Globe key, which works because your Magic Keyboard is Apple's) and re-run the installer. Or set it in Handy's settings window.

**Claude Code tap mode.** `/voice tap` means tap Space with an empty prompt to start, tap again to stop and **send**. `/voice hold` puts it back. `/voice` turns it off.

## Setup and maintenance

```bash
scripts/install.sh --dry-run   # show what would change
scripts/install.sh             # apply: Handy settings, model on SSD, LaunchAgent, Claude Code voice
scripts/doctor.sh              # read-only health check
scripts/speed-test.sh          # how fast is transcription right now?
scripts/mic-router.sh --print  # which mic the Mac should be using now
scripts/install-menubar.sh     # the menu bar icon, from a build (see The menu bar icon)
scripts/uninstall.sh           # voice off, LaunchAgents and menu bar app removed (add --remove-app to delete Handy)
```

The installer is safe to re-run. It enforces the values in `config/handy.json`, so if you change a setting in Handy's window, copy it into that file too, or the next install will undo it. It merges only the keys in `config/` and backs up every file first, to `~/.local/state/voice-by-default/backups`. It has to quit Handy briefly, because Handy rewrites its settings file when it exits.

Permissions you grant by hand (System Settings > Privacy & Security):
- **Handy:** Microphone and Accessibility (to paste).
- **Your terminal (iTerm, Warp):** Microphone, for Claude Code's Space-to-talk.

## When it doesn't work

| Symptom | Fix |
|---|---|
| Nothing happens on Left Command | `scripts/doctor.sh`. Is Handy running (menu bar icon)? Accessibility granted? (Password fields turn on secure input, which blocks key-combo shortcuts; Handy's log says a modifier-only key like Left Command is not affected.) |
| Text is transcribed but not pasted | Accessibility for Handy. Handy keeps a history, so open it from the menu bar and copy from there. |
| Overlay shows, nothing comes out | Usually silence: lid closed with the built-in mic selected. `scripts/doctor.sh` flags it; `scripts/mic-router.sh --once` fixes it. |
| Silence or garbage | `scripts/mic-check.sh`. Check that the default input is really the AirPods, not a virtual device (this Mac has BlackHole, Zoom and iMobie devices). |
| AirPods went to the iPhone | Set "Connect to This Mac" (above). AirPods mode should recover a mid-recording grab. |
| `/voice` says it needs a claude.ai account | You're in an API-key or lab session. Use Left Command. |
| Space types spaces in Claude Code | Voice is off there. Run `/voice hold`. |
| No Voice Bar icon | `scripts/doctor.sh` (the *Menu bar app* part). A crowded menu bar can hide it behind the notch; it also stays gone after *Quit* until you log in again, or run `open ~/Applications/VoiceBar.app`. |
| Voice Bar shows a warning waveform, or its Settings window says the voice command needs updating | The installed `voice` is older than the app. Run `scripts/install-voice-out.sh`. |
| Dictation tick won't turn off | Handy didn't quit when asked; the app says so and leaves it running. Quit it from Handy's own icon. |

## Not verified yet

**Voice Bar, 11 Dec 2026.** Checked: 48 Swift tests and 125 Python tests pass; `tests/test_voicebar_handy.sh` passes against a stand-in process (start, stop, repeat, the bootstrap fallback); I built the release binary and wrapped it in an app bundle the way the installer does; that bundle stays up, a second copy exits instead of adding a second icon, and it reports version 0.1.0; its menu, read back from macOS itself and captured open in a screenshot, matches `VoiceBar --print-menu`; the Narration tick created and removed the mute flag and the icon's description followed; the Dictation tick started and stopped the stand-in; choosing Speed 1.2× and British › Emma changed exactly `voice`, `speed` and `lang_code` in a throwaway `config.toml` with the comments intact; the Settings window opened with the right values and its *scripted runs* switch wrote `speak_headless` both ways, and stepping each slider with the accessibility increment and decrement actions (the keyboard and VoiceOver route) wrote `speed` and `volume` with the comments intact; Quit exits. Those checks ran against a throwaway voice stack and a stand-in Handy (a re-signed copy of `sleep`). The first run showed the Settings window as a bare title bar; it now has a fixed height.

Then, with your OK, on the live Mac: I copied `appstate.py`, `commands.py` and `voice.py` into `~/.voice-stack/lib` (the two older files are backed up under `~/.local/state/voice-by-default/backups/`); `voice state` and `voice voices --json` work there and plain `voices` is unchanged. I stopped your real Handy through the app's own code: it took 0.9 s, the main process and its transcription worker both went, nothing was left behind, and the output volume (43, not muted) did not move. Starting it took 0.2 s and brought back a new main process with `HF_HOME` on the internal SSD. A transcription worker appeared and exited about four seconds later; I read that as a start-up probe, but I did not see the long-running worker come back, so check that on the first dictation after a pause. Handy's settings file was identical before and after, and its log shows it registering its key again.

I then ran `scripts/install-menubar.sh` on the live Mac: the icon appeared, and its menu, read back on the live stack, showed both ticks on and version 0.1.0. Not checked: the app starting by itself at login, because I have not logged out and back in. `handy --cancel` was only tried with no recording running, so whether it restores the volume mid-recording is untested, and I did not press the dictation key after the restart, so the first real dictation after a pause is yours to try. A mouse drag on the sliders (two scripted drags didn't move them, so only the keyboard route is checked) and the *Say before each summary* menu, which my scripts couldn't open. The *Hear it* and *Open Handy Settings…* buttons, and the login LaunchAgent, were not exercised. The build fleet never took the job (both Macs were refused for memory headroom), so I built it here at your OK. The macOS CI step then ran on GitHub for pull request 7: 48 Swift tests, 0 failures.

Verified on 1 Dec 2026: the closed-lid built-in mic records exact silence (−91 dB) and USB Audio records live sound; after the fix, Handy opened USB Audio for a test recording (cancelled, so nothing was pasted); the helper put USB Audio back 3 s after the built-in mic was selected by hand, and left a hand-picked USB Advanced Audio Device alone; doctor passes with 0 warnings. The AirPods and lid-open choices are covered by `tests/test_mic_router.sh` with a fake device list, but not on real hardware: the AirPods weren't connected and the lid stayed closed. The Handy test recording was cancelled before Handy judges silence, so speech through USB Audio is untested. `scripts/uninstall.sh` then `scripts/install.sh` were run again for real: the helper was removed, then reinstalled, and doctor passed with 0 warnings.

Verified earlier: the slow first dictation was traced and fixed (see Speed, with measurements); the settings were applied and Handy registered the key (Left Option then, `Modifiers(OPT_LEFT)`; Left Command now, `Modifiers(CMD_LEFT)`); Handy's log shows 6 successful pastes from your onboarding test; `scripts/uninstall.sh` and then `scripts/install.sh` were both run for real and `scripts/doctor.sh` passed after each; doctor exits 1 against a deliberately broken settings file; the AirPods sample rates above were measured; the merge helper has 7 passing tests (`python3 -m unittest discover tests`) and the mic helper 6 (`bash tests/test_mic_router.sh`).

Not verified by me, because it needs your voice and hands: how accurate the transcription is in real use, whether Left Command paste works in every app listed, how AirPods mode behaves when the iPhone is holding the AirPods, and how Claude Code's Space-to-talk behaves in iTerm and Warp. The drill above checks all of it in five minutes.
