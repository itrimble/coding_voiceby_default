---
project: Voice by Default
title: "Voice by Default: My Coding Agents Now Talk Back, Locally"
summary: My coding agents now read me a one- or two-sentence summary out loud when they finish a task, using a voice that runs entirely on my own Mac.
format: longform
category: ai-local-models
stats: Warm start of speech = 0.38–0.75 s | Agents speaking in tests = 5 of 8 | Unit tests = 64 | Kokoro voices = 54
---
My coding assistants now talk to me when they finish a job. Each one ends its answer with a sentence or two in plain English, and a voice on my MacBook Pro reads it aloud while the full answer stays on screen. Nothing leaves the machine. Five of the eight assistants I use have spoken in my tests so far; three still need a login or one more test.

## What I hear after every task

This is the second half of Voice by Default. The first half was dictation, where I talk and the words appear in any app, and I [fixed its half-minute first-sentence stall](/coding-voiceby-default/2026-11-30/) last week. This half is the agents talking back.

The idea is simple. I spend a lot of time waiting on agents in other windows, and I'd rather hear "Done, the login helper is renamed, try signing in once" than keep checking. So every agent's global instructions now carry a short block asking it to end a finished task with a line that starts `Spoken summary:`, written for a smart person who doesn't program: what changed, why it matters, what to check next, and a plain warning before anything risky. If an agent forgets the line, the narrator reads the first two prose sentences instead, with code, tables, links and file paths stripped, and never more than 320 characters.

The voice is [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M), an 82-million-parameter speech model under Apache 2.0, running in [MLX-Audio](https://github.com/Blaizzy/mlx-audio) 0.6.9 on the Apple Silicon GPU with the `af_heart` voice. A small server keeps it warm on 127.0.0.1 only, so nothing on my network can reach it. When a turn ends, a hook hands the reply to a shared `voice` command that decides whether to speak.

Most of the work is in deciding when to stay quiet. Scripted runs (`claude -p`, `grok -p`, `qwen -p`, `opencode run`, `hermes -z`), background agents with no terminal, sub-agents, code-only replies and anything already said in the last 10 seconds all stay silent. Sending my next prompt cuts the sentence off mid-word, `/voice-off` mutes it in Claude Code, and `voice off` works everywhere else. Every hook call writes one line to a narrator log saying what it did and why, which turned out to be the most useful thing I built all day.

![Terminal listing of all 54 Kokoro voices grouped by language, with af_heart marked as the one in use](voice-voices-kokoro-54-voices-2026-12-05.png)
*The `voice voices` command on my MacBook Pro, captured 5 Dec 2026 at 19:39: 54 Kokoro voices in nine languages. The first letter is the accent and the second is female or male; `voice try bf_emma` plays one without changing anything.*

## How fast Kokoro is on an M4 Max

Before wiring anything up, I timed Kokoro on its own. The first number is a fresh process loading the model from disk, which is what you'd get with no server. The rest went to the warm server with an 8.35-second test sentence.

| Kokoro on the MacBook Pro (M4 Max), 5 Dec | Time | Audio produced |
|---|---|---|
| Fresh process, model load included | 6.91 s | 6.93 s |
| Server, first request (loads the model) | 6.65 s | 8.35 s |
| Server, warm requests 2 to 4 | 0.19 to 0.23 s | 8.35 s each |

Warm, that's 36 to 44 times faster than real time (8.35 s of audio in 0.19 to 0.23 s; that ratio is my arithmetic, not a tool's output). The server hands back a whole WAV file at once, so the real wait before I hear anything is the full request time, not the first byte. That's why the server stays running from login, and why it warms itself up with a throwaway sentence when it starts.

The narrator log times the same step in real use: from the moment it has the sentence to the moment playback starts. My short "Test only" sentences started in 0.38 to 0.75 seconds. The only two real summaries in today's log, both from an OpenCode session working on something else, were two full sentences each and took 1.29 and 1.50 seconds, because Kokoro renders the whole clip before it plays.

## Five agents talk, three don't yet

Every agent hooks in differently. Claude Code, Grok and Qwen take hooks in their settings, OpenCode and Hermes take plugins, Pi takes a TypeScript extension, Codex and Kimi take hook blocks of their own. Here's where each one stood tonight, with how I tested it. Everything ran on the MacBook Pro except Pi, which only lives on the Strix boxes.

| Agent | How I tested it | Result |
|---|---|---|
| Claude Code (and `claude-lab`) | Scripted turn with a force-speak override; same turn without it stayed quiet | Spoke in 0.44 s (0.38 s via the lab launcher) |
| Grok | Same method | Spoke in 0.48 s; plain `grok -p` stayed quiet |
| Qwen Code | Same method | Spoke in 0.72 s; plain `qwen -p` stayed quiet |
| OpenCode | A script drove the real OpenCode terminal interface | Spoke in 0.48 s; `opencode run` stayed quiet |
| Hermes | A script drove the real Hermes chat interface | Spoke in 0.75 s; `hermes -z` stayed quiet |
| Pi | A script drove Pi's terminal interface on strix1 | Prompt side fired; end of turn never heard |
| Codex | Not yet | Needs me to trust the hooks once with `/hooks` |
| Kimi | Not yet | Logged out (more on that below) |

The force-speak override matters to how you read that table. For Claude, Grok and Qwen I proved the hook fires, the summary gets picked and the voice plays, plus the reverse: an unforced scripted run stays silent. OpenCode and Hermes got the stronger test: a script ran their real terminal interfaces through a pseudo-terminal and typed the prompt in, the way I would.

OpenCode and Hermes were the awkward ones. Both do their work in a single shared background server with no terminal of its own, so the usual "is a person watching?" check sees nothing. The narrator now looks at which OpenCode or Hermes client windows are open instead: a chat window on a terminal speaks, a one-shot scripted run doesn't.

![Narrator log lines showing each agent's test sentence and how long it took to start speaking](narrator-log-harness-test-timings-2026-12-05.png)
*Filtered narrator log on the MacBook Pro, captured 5 Dec 2026 at 19:39. Each line is one test sentence and the seconds from text to sound. The 0.14 and 0.15 s lines are the mute and interrupt tests; the last three came from other machines.*

## OpenCode ran my plugin three times

The first live OpenCode test said nothing at all. The log showed one copy of the summary marked as a duplicate, then a "No such file or directory" error, then "superseded before playback".

A debug pass explained the first half. OpenCode 2.4 started my plugin three times, so three copies saw every event and fired three hook processes within 2 milliseconds of each other. In that run one copy was thrown out as a duplicate, one hit the file error, and the one that got as far as speaking was cancelled. My reading of the code is that all three were racing to write the same small state file, one renamed it out from under another, and the survivor then believed a newer summary had arrived and stood down.

Whatever the exact interleaving, the fix was a file lock around the check-and-claim step, so only one process at a time can decide "this one is mine". A new test fires six identical calls at once and expects exactly one spoken sentence and no errors. It passes, and the rerun of the live OpenCode turn spoke in 0.58 seconds with the two extra copies logged as duplicates.

## The sentence that was supposed to stay silent

The two Strix boxes are the [pair of Bosgame M5 Linux machines](/two-m5s-one-deepseek/2026-11-25/) in my lab, with nobody listening to them, so their agents shouldn't speak in the room. They speak on the MacBook Pro I'm connected from. The trick is a special connection alias, `strix1-voice`, that carries one extra reverse forward from the box's loopback port back to a relay on my Mac's loopback port, guarded by a shared token. Connect with plain `ssh strix1` and the box is supposed to stay silent.

So I tested exactly that. A plain `ssh strix1` session ran `voice say "Test only. This must stay silent."`, and the narrator log on my Mac shows it playing four seconds after the previous test line. (My AirPods were on the charger, so the desk speakers got it.)

![Narrator log showing a relay test sentence that was meant to stay silent being spoken anyway](narrator-log-relay-must-stay-silent-2026-12-05.png)
*Filtered narrator log on the MacBook Pro, captured 5 Dec 2026 at 19:39. At 19:17:21 the sentence sent over a plain connection was spoken anyway; at 19:18:37 the retest after the fix went through the voice alias as intended.*

The culprit was SSH connection sharing. My SSH config has a fleet-wide stanza for every lab host, `strix1-*` included, that turns on `ControlMaster auto` with `ControlPersist 10m`. My new `strix1-voice` alias matched that pattern, so its forward rode on a shared master connection, and a master that persists for ten minutes after logout keeps its forwards open with it. The relay port on strix1 was still listening when the plain session came along and found it.

The fix has two parts. The voice aliases now say `ControlMaster no`, so each voice login gets a connection of its own that dies when I log out. And the block sits above the fleet-wide stanza, because [ssh_config uses the first value it finds](https://man.openbsd.org/ssh_config) for each setting. Put it below and the shared stanza wins again. On the retest, the forward was gone after logout (zero listeners on the relay port), and the plain session logged "relay unreachable, not speaking here" and kept its mouth shut. strix2 also drops its forward at logout.

## The Strix boxes and the Mac mini speak through the MacBook

Once the forward behaved, a Claude turn on strix1 was spoken on the Mac in 0.38 seconds and one on strix2 in 0.49 seconds. The first relayed clip of the day was cold at 3.27 seconds; the warm ones after it took 0.26. Like the MacBook tests, these were scripted turns with the force-speak override, so they prove the relay path, not the live-window detection on Linux.

The Mac mini took two tries. The first install died when a folder in the shared uv download cache vanished mid-install (os error 2), and the retry with a private cache folder went through cleanly. The mini runs its own Kokoro server, which made a test clip in 0.88 seconds cold and 0.14 seconds warm. It only relays when I've come in over SSH: a forced Claude turn over the `aimacmini-voice` alias was spoken on the MacBook in 0.36 seconds, and over plain `ssh aimacmini` it logged "relay unreachable" and stayed quiet. Nobody has heard the mini's own speakers yet; nothing was played out loud there.

## Talking back took a volume slider

The other half is two-way voice, through [VoiceMode](https://github.com/mbailey/voicemode) 9.2.1 (MIT) installed as a Claude Code plugin and pointed at the same local server. Listening is [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), which is CC-BY-4.0: permissive, but not the MIT or Apache terms the rest of the stack uses. On a 7.15-second test sentence it transcribed every word in 0.49 seconds warm, after a 38.8-second first load. The catch is that the test sentence was Kokoro's own synthetic voice, not mine.

My first three live round trips failed. One heard only "A", and two came back "no speech detected". The likely cause is about as mundane as it gets: my AirPods volume was all the way down, so I couldn't hear VoiceMode's cue telling me when to talk. Three failed tests, one volume slider. On the fourth try, at 19:37, it spoke the prompt in 0.3 seconds, recorded for 10.9, and Parakeet transcribed my sentence in 0.4 seconds. I checked it against what I'd said, and it matched word for word.

You can hear the exchange below, with one honest asterisk. VoiceMode keeps nothing, so there was no recording to hand you. This clip is a re-creation: the narrator's line is Kokoro, generated by the same local server, and my answer was recorded separately on purpose, through the same AirPods, for this post. Getting it took four takes, because the first came in early, the second caught me unready, and for the third the Mac's sound output was muted. I still don't know how that happened. Nothing I'd installed touches the system volume.

<audio controls preload="metadata">
  <source src="/assets/2026-12-05/voice-two-way-exchange-2026-12-05.m4a" type="audio/mp4">
</audio>

*The narrator (Kokoro, voice af_heart) and my reply, recorded on my MacBook Pro through AirPods Pro on 5 Dec 2026 at 19:52. The two parts were recorded separately, joined with a half-second gap and matched for loudness; 20 seconds.*

> **Narrator:** "Your coding agents on all four machines now tell you out loud what they did when they finish, and you can talk back to Claude with everything kept on your own Mac. Anything you want to say to the people reading this?"
>
> **Me:** "This is going to be the future of interacting with technology. Voice first, second."

The screenshot is a real VoiceMode round trip, run straight afterwards in its own Terminal window: it spoke the question, heard my one-sentence answer, and transcribed it on this Mac.

![Terminal window showing VoiceMode speaking a question, the sentence it heard, and its timings](voicemode-two-way-exchange-2026-12-05.png)
*A VoiceMode round trip in Terminal on my MacBook Pro, captured with Peekaboo on 5 Dec 2026 at 19:55. Speech started 0.3 seconds after the request, and Parakeet transcribed my sentence locally in 0.5 seconds.*

Privacy is set to keep nothing. VoiceMode's audio and transcript saving and its event log are off. It also writes a transcript of what you say to a conversations folder with no setting to stop it, so that folder is now read-only. The round trips logged "Permission denied" trying to write there, and the folder is still empty. The MLX-Audio server reads uploaded audio in memory and never writes it to disk. I haven't checked whether the AirPods mic picks up the narrator's own voice, which matters the first time both run at once.

## What I got wrong, and what's still open

VoiceMode's whisper.cpp service went in first, and nobody read its start script until it was already running. That wrapper hard-codes `--host 0.0.0.0`, so the speech-to-text server listened on every network interface, not just this Mac, from the end of its build around 18:44 until I stopped and disabled it at 18:45:47. I didn't test whether anything on the network could actually reach it in those two minutes. whisper.cpp is still installed but switched off; Parakeet does the listening.

Kimi is logged out. I upgraded it from 2.8.1 to 2.9.0 at the start of the session, and when I went to test it, its credentials file had empty tokens, rewritten at 18:19. I can't tell you the upgrade did it, and I didn't back up that file first, so I can't put it back either. It needs `/login`.

Pi is unfinished. The extension caught my prompt on strix1, but Pi couldn't reach the lab model during the test (a scripted turn died with ECONNRESET), so no turn ever ended for it to speak. Codex needs me to approve the three voice hooks once with `/hooks`; until I do, it's unverified.

And the biggest gap, which I only spotted while writing this: the Claude Code session I built all of this in has never spoken a summary. Every one of its turns, including replies to prompts I typed, logged "no terminal (background job)" and stayed quiet. The narrator decides that by trying to open the process's controlling terminal, and that session's hooks don't have one. The session is attached through Claude's remote session bridge, which is my best guess at why, but I haven't confirmed it. Until I do, the plain Claude Code case, the one I'll use most, is proven only by forced tests. That's first on tomorrow's list.

The repo has 64 unit tests covering summary picking, mute, dedupe, the OpenCode race, the headless rules, the relay rules and a clean uninstall, all passing on the last run in the session log. One uninstaller pulls every hook, plugin, instruction block and SSH alias back out, and every changed file was backed up first.

## Where this leaves tomorrow

The voice half works, and a short sentence starts playing in well under a second. Most of today's effort went into silence: scripted runs, background jobs, duplicate events and one shared SSH connection that kept a door open after I'd left. That last one is the bug I'd want someone else to steal. If you add a forward to a host that already uses connection sharing, the forward lives as long as the master does.

Next up: find out why my own Claude Code session counts as a background job, then the dull list: approve the Codex hooks, log Kimi back in, finish the Pi test once the lab model answers, and listen to the mini's own speakers at least once. None of that is hard. It just needs me at the keyboard.

## Sources

Read on 5 Dec 2026:

- [Kokoro-82M model card](https://huggingface.co/hexgrad/Kokoro-82M) on Hugging Face: 82 million parameters, Apache-2.0 licence.
- [MLX-Audio on GitHub](https://github.com/Blaizzy/mlx-audio): MIT licence, OpenAI-compatible server, Parakeet support listed.
- [VoiceMode on GitHub](https://github.com/mbailey/voicemode): MIT licence and the Claude Code plugin install route.
- [NVIDIA Parakeet TDT 0.6B v3 model card](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3): CC-BY-4.0 licence. I ran the MLX conversion, `mlx-community/parakeet-tdt-0.6b-v3`.
- [OpenBSD ssh_config manual](https://man.openbsd.org/ssh_config): "the first obtained value for each directive is used", and how `ControlPersist` keeps a master connection open after the first client leaves.

Every timing above comes from my own narrator log and the session's command output on 5 Dec. I didn't benchmark Kokoro against any other voice engine, and I didn't test the narrator on any Mac but the MacBook Pro and the Mac mini.
