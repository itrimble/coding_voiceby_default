# Your coding voice

When a coding agent finishes a turn, a voice on this Mac reads you one or two plain-English sentences about what happened. The full written answer is still on screen. Everything runs on this machine: no cloud, no account, no microphone recordings kept.

Installed from `~/projects/coding_voiceby_default` (`scripts/install-voice-out.sh`). Every command and file it touched is listed in `~/.voice-stack/CHANGELOG.md`, and every file it changed was backed up to `~/.voice-stack/backups/` first.

## Everyday use

| You want to | Do this |
|---|---|
| Silence it | `/voice-off` in Claude Code, or `~/.voice-stack/bin/voice off` anywhere |
| Turn it back on | `/voice-on`, or `voice on` |
| Stop the sentence playing now | Send your next prompt in that window (it hushes that window's summary only), or `voice stop` (everything) |
| Hear the last one again | `/voice-again` in Claude Code, or `voice again`; `voice again 2` is the one before |
| See what was said | `voice recent` (the last five, newest first) |
| Hear a test | `voice test` (it always starts with "Test only") |
| See if it's working | `voice status` (mute state, server, last five lines spoken) |

`voice` here means `~/.voice-stack/bin/voice`. The mute switch is the file `~/.voice-stack/muted`: if it exists, nothing speaks.

It stays quiet on purpose for scripted runs (`claude -p`, `codex exec`, `grok -p`, `qwen -p`, `opencode run`, `hermes -z`, `pi -p`), for background jobs with no terminal, for sub-agents, for replies that are only code, and for anything already said in the last 10 seconds. OpenCode and Hermes do their work in one shared background server, so for those two the narrator looks at which OpenCode or Hermes windows are open: a chat window on a terminal speaks, a scripted run doesn't. Claude Code's own background agents (the ones you start and come back to) do speak, terminal or not.

## What it says

Every summary starts with where it came from, then the update: *"Butcher Bay. The sliders work again."* The name is the project's nickname (`[labels]` in `config.toml`), else its name in `~/projects/PROJECTS.md`, else the folder name in words. When two sessions have spoken for the same project in the last 30 minutes, a topic is added so you can tell them apart: *"MacBook, NAS backup."* The topic is the one the agent wrote in brackets, else the session's own title (Claude), else the agent's name.

Summaries never talk over each other. One that arrives while another is playing waits its turn; one that has waited more than two minutes is dropped (it's still in `voice recent`). A newer summary from the same window replaces that window's older one.

Each agent has a short "Spoken summary" section in its global instructions (`~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`, `~/.grok/AGENTS.md`, `~/.config/opencode/AGENTS.md`, `~/.qwen/QWEN.md`, `~/.hermes/SOUL.md`, `~/.pi/agent/AGENTS.md`). It asks the agent to end a finished task with a line starting `Spoken summary:` and a short topic in brackets: the outcome first (and "I need you to…" when it's waiting on you), what changed, why it matters, what to check next, no paths or jargon, and a plain warning before anything risky. Say "explain" and you get an analogy.

If a reply has no such line (Kimi has no global instruction file, sessions started before the instruction existed, and agents forget), the lab's local model writes one from the reply (`[rewrite]` in `config.toml`; it goes to 127.0.0.1:18150 and the Strix boxes, nowhere else, and usually takes about a second). If the lab is busy or down, the voice reads the first prose sentence plus the last sentence that asks you for something, skipping sentences with code, tables, headings, links and file paths. It never reads more than 320 characters.

## Which agents speak

| Agent | How it's wired | Checked 5 Dec 2026 |
|---|---|---|
| Claude Code (and `claude-lab`) | Stop + UserPromptSubmit hooks in `~/.claude/settings.json` | Works on the MBP, strix1 and strix2. Remote-control windows speak since 5 Dec 20:30 (their hooks run without a terminal, so the narrator checks the Claude window's own terminal instead) |
| Grok | `~/.grok/hooks/voice-narrator.json` | Works (MBP) |
| Qwen Code | hooks in `~/.qwen/settings.json` | Works (MBP) |
| OpenCode | plugin `~/.config/opencode/plugins/voice-narrator/` | Works (MBP): chat window speaks, `opencode run` stays quiet |
| Hermes | plugin `~/.hermes/plugins/voice-narrator/` | Works (MBP): chat window speaks, `hermes -z` stays quiet |
| Pi | extension `~/.pi/agent/extensions/voice-narrator.ts` (Strix only; Pi isn't on the Macs) | Prompt side works; end of turn not yet heard, because Pi on strix1 couldn't reach the lab model during the test |
| Codex | hooks in `~/.codex/hooks.json` | Needs you once per machine: open `codex`, type `/hooks`, trust the three voice hooks |
| Kimi | `[[hooks]]` block in `~/.kimi-code/config.toml` (MBP) | Needs you once: Kimi is logged out; run `kimi`, then `/login` |

## Changing the voice

1. `voice voices` lists every voice (54 in Kokoro, in nine languages). The first letter is the accent (a = American, b = British), the second is f or m.
2. `voice try bf_emma` plays a sample without changing anything.
3. To keep one, edit `~/.voice-stack/config.toml`: set `voice = "bf_emma"` and `lang_code = "b"` (the voice's first letter). The next summary uses it; no restart.

`speed` (0.8 to 1.3 is comfortable) and `volume` (0 to 1) are in the same file.

## A different voice engine

The voice comes from Kokoro-82M (Apache-2.0) running in MLX-Audio on the Apple Silicon GPU. MLX-Audio can also run these, which I checked exist but have not tried on this Mac:

| Engine | Model to put in `model =` | Licence | Notes |
|---|---|---|---|
| Qwen3-TTS | `mlx-community/Qwen3-TTS-12Hz-1.7B-CustomVoice-bf16` (or the smaller `…-0.6B-Base-bf16`) | Apache-2.0 | Bigger and slower than Kokoro, more expressive |
| Chatterbox Turbo | `mlx-community/chatterbox-turbo-fp16` (or `…-8bit`) | Apache-2.0 | Can clone a voice from a short clip |

To switch: download the model once (`HF_HOME=~/.voice-stack/hf ~/.voice-stack/venv/bin/python -c "from huggingface_hub import snapshot_download as s; s('MODEL')"`, because the server runs offline), set `model` and a voice that model knows in `config.toml`, then run `voice test`. Voice names differ per engine; `voice voices` lists them when the model ships voice files. To go back, put the Kokoro line back.

## Two-way voice (optional)

[VoiceMode](https://github.com/mbailey/voicemode) (MIT) lets you talk to Claude Code and hear it answer. It's installed as a Claude Code plugin and uses the same local server:

- Speaking: the same Kokoro voice (`VOICEMODE_TTS_BASE_URLS=http://127.0.0.1:18761/v1`).
- Listening: Parakeet TDT 0.6B v3 (licence CC-BY-4.0, which is permissive but not MIT/Apache) in the same server. It transcribed a 7-second test sentence word for word in 0.49 seconds once loaded. whisper.cpp is installed too but switched off, because its server listens on your whole network rather than only this Mac.
- Privacy: `VOICEMODE_SAVE_AUDIO`, `SAVE_TRANSCRIPTIONS` and `SAVE_ALL` are off, the event log is off, and `~/.voicemode/logs/conversations` is locked read-only so VoiceMode can't keep a transcript of what you say (it otherwise does, with no setting to stop it). The voice server reads uploaded audio in memory and never writes it to disk.
- Its tool-call sound effects are off (`~/.voicemode/soundfonts-disabled`).

Try it in a terminal: `uvx --from voice-mode==9.2.1 voicemode converse "Test only. Say something." -d 10`, then talk. In Claude Code, the plugin adds a `voicemode` tool (`converse`): ask Claude "let's talk by voice" and it speaks, then listens for your answer. It listens on your default microphone (System Settings → Sound → Input).

## The Strix boxes and the Mac mini

On `strix1` and `strix2` the voice never plays on the box. It plays on the MacBook Pro you're SSH'd in from, provided you connect with the voice alias:

    ssh strix1-voice      # or strix2-voice, aimacmini-voice

Those aliases are your usual hosts plus one reverse forward (`127.0.0.1:18762` on the box back to `127.0.0.1:18762` here; loopback at both ends, protected by a shared token). `voice relay` runs on the MacBook Pro as a background service to receive them. Each `-voice` login is its own connection, so the forward ends when you log out. Connect with plain `ssh strix1` and the box stays silent rather than talking to an empty room. The plain aliases are untouched on purpose: the lab router's tunnels use them, and an extra forward could knock those tunnels over.

The Mac mini has its own voice. At the mini's own keyboard it speaks through the mini's speakers. In a session that came in over SSH it sends speech to the MacBook Pro through `aimacmini-voice`, or stays silent if you used plain `ssh aimacmini`.

## Removing it

`bash ~/projects/coding_voiceby_default/scripts/uninstall-voice-out.sh` removes every hook, plugin and instruction block and stops the background server. Add `--dry-run` to preview, `--voicemode` to remove the VoiceMode plugin too, and `--purge` to delete the engine and models (about 2.6 GB). Backups and this changelog stay. Agent sessions that are already open keep their hooks until they restart.

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| No sound at all | Muted, or the voice server is down | `voice status`. If it says MUTED, `voice on`. If the server is DOWN: `launchctl kickstart -k gui/$(id -u)/local.ian.voice-kokoro`, wait 20 seconds, `voice test`. Also check the Mac's output device and volume. |
| A robotic Mac voice instead of Kokoro | The server was unreachable, so it fell back to `say` | Same as above; `~/.voice-stack/logs/voice-server.log` shows why it stopped. |
| A Strix box or the mini (over SSH) never speaks | You connected with the plain alias | Reconnect with `ssh strix1-voice` (or `strix2-voice`, `aimacmini-voice`). The box's `narrator.log` says `relay unreachable` when this is the cause. |
| An agent never speaks | Hook not loaded, or the turn counts as scripted or background | `tail ~/.voice-stack/logs/narrator.log`: every hook call logs one line saying what it did and why (for example `quiet: no terminal (background job)`). No line at all means the agent didn't run the hook: restart the agent; in Codex, trust the hooks with `/hooks`. |
| It speaks for a background job | That job has a terminal, or it's a Claude Code background agent | Run it with `VOICE_STACK_SILENT=1`. |
| The first word is slow | The server just started and is loading the model | It warms both models at login (about 5 seconds). After that, a summary starts in roughly 0.2 to 0.8 seconds. A new accent's first sentence takes about 4 seconds. |
| VoiceMode hears nothing, or the wrong thing | Mic permission or the wrong input | Your terminal app needs System Settings → Privacy & Security → Microphone. Check System Settings → Sound → Input (AirPods count only when they're in your ears). |
| Two voices at once | Shouldn't happen: a newer summary stops the older one | `voice stop`, then report the two lines from `narrator.log`. |

## Files

| Path | What |
|---|---|
| `~/.voice-stack/config.toml` | Your settings |
| `~/.voice-stack/bin/voice` | The command every hook calls |
| `~/.voice-stack/lib/` | The narrator code (copied from the repo) |
| `~/.voice-stack/venv/`, `hf/` | MLX-Audio and the models |
| `~/.voice-stack/logs/narrator.log` | One line per hook call and per sentence spoken (text of the summary, never audio) |
| `~/Library/LaunchAgents/local.ian.voice-kokoro.plist` | Keeps the voice server running on `127.0.0.1:18761` |
| `~/Library/LaunchAgents/local.ian.voice-relay.plist` | MacBook Pro only: `voice relay` on `127.0.0.1:18762`, for speech from the Strix boxes and the mini |
| `~/.voice-stack/CHANGELOG.md`, `backups/` | What was changed, and the originals |
