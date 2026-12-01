# Voice by default

Talk to your AI harnesses instead of typing: Claude Code, Codex, Grok, Qwen, OpenCode, the `*-lab` launchers, Claude.app, ChatGPT.app, Cursor, any terminal, any text box. Tuned for AirPods Pro 3 on this Mac.

## The one thing to remember

**Hold Left Option, talk, let go.** Your words appear wherever the cursor is.

That's it. It works in every app because it is not part of any app. [Handy](https://handy.computer) (free, open source) runs in the menu bar, listens only while you hold the key, transcribes **on this Mac** (nothing goes to the cloud), and pastes the text into whatever has focus.

| Move | What it does |
|---|---|
| Hold **Left Option**, talk, release | Record while held, paste on release. The main move. |
| Tap **Left Option** once | Lock recording on, for long rambles. Tap again to stop and paste. |
| **Esc** while recording | Throw it away. Nothing is pasted. |
| **Enter** | You still send. Dictation never presses Enter for you. |

You hear a soft chime in the AirPods when recording starts and stops, so you don't need to look.

## Two layers

| Layer | Key | Where it works | Engine |
|---|---|---|---|
| **Handy** (system-wide) | hold Left Option | Everything: every CLI, every GUI, every text field | Local model on this Mac (you picked Qwen3-ASR 1.7B during setup) |
| **Claude Code `/voice`** (built in) | hold Space | Inside `claude` only, with a claude.ai login | Anthropic's cloud speech-to-text |

Per harness:

| Harness | Use | Notes |
|---|---|---|
| `claude` (Claude Code CLI) | Space *or* Left Option | Space is the built-in one. It is enabled in `~/.claude/settings.json`; `/voice` toggles it. |
| `claude-lab`, `codex-lab`, other lab launchers | Left Option | `/voice` needs a claude.ai login, so lab sessions rely on Handy. |
| `codex` | Left Option | Codex's own voice key starts a spoken *conversation*, not dictation. Use Handy. |
| `grok`, `qwen`, `opencode` | Left Option | No built-in dictation. |
| Claude.app, ChatGPT.app, Cursor | Left Option | Works in any text box they show. |
| iTerm, Warp | Left Option | Handy pastes through the clipboard; check once in each terminal (drill step 2). |

Why Left Option and not the usual Option+Space: ChatGPT.app already owns Option+Space on this Mac (its launcher). Left Option on its own types nothing, so holding it can't leave junk in your prompt.

## A five-minute drill

Do this once and it sticks.

1. Open a terminal and start `claude`. Click into the prompt.
2. Hold Left Option, say "list the files in this folder and tell me which one is biggest", release. Read the text. Press Enter.
3. Hold **Space** (Claude's own voice), say the same thing, release. Compare the two transcripts. Use whichever reads better for you. Handy stays on this Mac; Claude's runs in Anthropic's cloud.
4. Tap Left Option (don't hold it). Talk for 30 seconds about something you want built. Tap again. This is how you write a long brief.
5. Hold Left Option, say something, then press **Esc** before releasing. Nothing gets pasted. That's your undo.
6. Open Claude.app or ChatGPT.app and repeat step 2. Same key, same result.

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
- **Start/stop chime in the AirPods** at 60% volume.
- **Mic = system default**, which is the AirPods whenever they're connected.

**Measured on this Mac on 30 Nov 2026** with `scripts/mic-check.sh`:

| | AirPods mic input | AirPods playback |
|---|---|---|
| Mic closed | 24 kHz | 48 kHz |
| Mic open (dictating) | 24 kHz | **24 kHz** |
| Roughly 20–25 s after it closes* | 24 kHz | 48 kHz again |

*Not timed precisely: playback was still 24 kHz 5 s after my test clip and back to 48 kHz about 20 s later, but Handy's onboarding test was also using the mic in that window.

That's Bluetooth headset mode: while the AirPods mic is live, playback drops to call quality. For dictation it doesn't matter, but if music sounds muddy for a few seconds after you dictate, this is why. It's also why "always-on microphone" stays **off** here, because it would keep your AirPods in call quality all day.

**If you want full-quality audio all the time,** dictate into a different mic and keep the AirPods for listening. In Handy's settings choose another microphone (a USB mic, or the MacBook's own if the lid is open). Compare first:
```bash
scripts/mic-check.sh --list                 # input devices
scripts/mic-check.sh "AirPods Pro" --play   # 5 s test, plays it back
scripts/mic-check.sh "USB Audio" --play
```

**Two settings to set yourself** in System Settings, then click your AirPods in the sidebar (from Apple's [Switch AirPods between devices](https://support.apple.com/guide/airpods/switch-airpods-between-apple-devices-dev228ba3df8/web) and [Change AirPods settings](https://support.apple.com/en-us/108764)):
- **Connect to This Mac: When Last Connected to This Mac.** Stops the AirPods jumping to your iPhone mid-sentence.
- **Microphone: Automatically Switch AirPods** (the default) is right if you wear both. If you often wear one bud, pick that side.

Not done: the AirPods stem press stays as play/pause. Turning it into a talk button would hijack media control everywhere, and Handy's hold-a-key flow is more reliable.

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

**Check it yourself any time:** `scripts/speed-test.sh` speaks a test sentence, runs it through Handy's own headless benchmark, and prints load, first-pass and warm times plus the transcript. It doesn't use the mic, doesn't paste anything, and leaves the running app alone.

## Make it smarter

**Custom words.** `config/handy.json` has a list (Claude, Codex, Tuist, Tailscale, Strix, and so on) that Handy nudges near-misses toward. Add the names you keep saying, then run `scripts/install.sh` again. Keep the list short: every entry is a word that a near-miss can be "corrected" into.

**Left Option and word-jumps.** You chose Left Option during Handy's setup, so it's kept. Handy fires the moment Left Option goes down, so Left Option + arrow (word jump) may also start a recording, and a quick tap locks one on. If that happens, press Esc to discard it, use **Right** Option for word jumps, or switch the talk key to `option_right`. Not tested by me.

**Change the key.** Edit `bindings.transcribe.current_binding` in `config/handy.json` (for example `"fn"` for the Globe key, which works because your Magic Keyboard is Apple's) and re-run the installer. Or set it in Handy's settings window.

**Claude Code tap mode.** `/voice tap` means tap Space with an empty prompt to start, tap again to stop and **send**. `/voice hold` puts it back. `/voice` turns it off.

## Setup and maintenance

```bash
scripts/install.sh --dry-run   # show what would change
scripts/install.sh             # apply: Handy settings, model on SSD, LaunchAgent, Claude Code voice
scripts/doctor.sh              # read-only health check
scripts/speed-test.sh          # how fast is transcription right now?
scripts/uninstall.sh           # voice off, LaunchAgent removed (add --remove-app to delete Handy)
```

The installer is safe to re-run. It enforces the values in `config/handy.json`, so if you change a setting in Handy's window, copy it into that file too, or the next install will undo it. It merges only the keys in `config/` and backs up every file first, to `~/.local/state/voice-by-default/backups`. It has to quit Handy briefly, because Handy rewrites its settings file when it exits.

Permissions you grant by hand (System Settings > Privacy & Security):
- **Handy:** Microphone and Accessibility (to paste).
- **Your terminal (iTerm, Warp):** Microphone, for Claude Code's Space-to-talk.

## When it doesn't work

| Symptom | Fix |
|---|---|
| Nothing happens on Left Option | `scripts/doctor.sh`. Is Handy running (menu bar icon)? Accessibility granted? (Password fields turn on secure input, which blocks key-combo shortcuts; Handy's log says a modifier-only key like Left Option is not affected.) |
| Text is transcribed but not pasted | Accessibility for Handy. Handy keeps a history, so open it from the menu bar and copy from there. |
| Silence or garbage | `scripts/mic-check.sh`. Check that the default input is really the AirPods, not a virtual device (this Mac has BlackHole, Zoom and iMobie devices). |
| AirPods went to the iPhone | Set "Connect to This Mac" (above). AirPods mode should recover a mid-recording grab. |
| `/voice` says it needs a claude.ai account | You're in an API-key or lab session. Use Left Option. |
| Space types spaces in Claude Code | Voice is off there. Run `/voice hold`. |

## Not verified yet

Verified: the slow first dictation was traced and fixed (see Speed, with measurements); the settings were applied and Handy registered Left Option (its log shows `Modifiers(OPT_LEFT), key: None`); Handy's log shows 6 successful pastes from your onboarding test; `scripts/uninstall.sh` and then `scripts/install.sh` were both run for real and `scripts/doctor.sh` passed after each; doctor exits 1 against a deliberately broken settings file; the AirPods sample rates above were measured; the merge helper has 7 passing tests (`python3 -m unittest discover tests`).

Not verified by me, because it needs your voice and hands: how accurate the transcription is in real use, whether Left Option paste works in every app listed, how AirPods mode behaves when the iPhone is holding the AirPods, and how Claude Code's Space-to-talk behaves in iTerm and Warp. The drill above checks all of it in five minutes.
