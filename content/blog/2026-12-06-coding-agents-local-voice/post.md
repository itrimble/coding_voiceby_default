---
project: Voice by Default
title: "Voice by Default: My Coding Agents Now Talk Back, Locally"
summary: My coding agents now tell me out loud what they finished, which project it was and what they need from me, in a voice that runs on my own machines.
format: longform
category: ai-local-models
stats: Real summaries spoken = 109 | Typical wait for speech = 1.06 s | Agents that have spoken = 6 of 9 | Unit tests = 105
---
My coding assistants now talk to me when they finish a job. Each one says which project it's working on, what it did and whether it needs me, while the full answer stays on screen. The voice runs entirely on machines I own, with no cloud speech service involved. In its first 18 hours of real use it spoke 109 times, but only after I worked out why the assistant I use most hadn't said a word.

## What I hear after every task

This is the second half of Voice by Default. The first half was dictation, where I talk and the words appear in any app, and I [fixed its half-minute first-sentence stall](/coding-voiceby-default/2026-11-30/) last week. This half is the agents talking back.

I spend a lot of time waiting on agents in other windows, and I'd rather hear "Done, the login helper is renamed, try signing in once" than keep checking. So every agent's global instructions now carry a short block asking it to end a finished task with a line that starts `Spoken summary:`, written for a smart person who doesn't program. Outcome first, then why it matters. If it's waiting on me, the first words should be "I need you to".

The voice is [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M), an 82-million-parameter speech model under Apache 2.0, running in [MLX-Audio](https://github.com/Blaizzy/mlx-audio) 0.6.9 on the Apple Silicon GPU with the `af_heart` voice. A small server keeps it warm on 127.0.0.1 only, so nothing on my network can reach it. When a turn ends, a hook hands the reply to a shared `voice` command that decides whether to speak.

Most of the work is in deciding when to stay quiet. Scripted runs (`claude -p`, `grok -p`, `qwen -p`, `opencode run`, `hermes -z`), sub-agents, code-only replies and anything already said in the last 10 seconds all stay silent. `/voice-off` mutes it in Claude Code, and `voice off` works everywhere else. Every hook call writes one line to a narrator log saying what it did and why, which turned out to be the most useful thing I built all day.

![Terminal listing of all 54 Kokoro voices grouped by language, with af_heart marked as the one in use](voice-voices-kokoro-54-voices-2026-12-05.png)
*The `voice voices` command on my MacBook Pro, captured 5 Dec 2026 at 19:39: 54 Kokoro voices across nine languages and accents. The first letter is the accent and the second is female or male; `voice try bf_emma` plays one without changing anything.*

## Which window said that?

"How am I supposed to know that came from Escape from Butcher Bay?" I asked that on the first evening, right after a perfectly good summary played and I couldn't tell which of my open windows had said it. On screen you always know where you are. Out loud, you don't.

So every summary now opens with the project: "Butcher Bay. Done: the graphics-card path now works." The name comes from a short nickname list, then from my project index, then from the folder name read as words. It doesn't normally announce which agent is talking, because I care about the work and not who did it. If two sessions in the same project have both spoken in the last half hour, it adds a couple of words about the topic.

The second problem was agents interrupting each other. In my first version a new summary cut off whatever was playing, even when it came from a completely different project, so two agents finishing together meant I only heard one of them. Summaries now wait in line. One that's been waiting for two minutes gets dropped, a newer summary replaces an older one from the same session, and typing in a window hushes that window only. `voice stop` still shuts everybody up, and `voice again` repeats the last one if I missed it.

![Narrator log with three spoken summaries, each starting with its project name, one marked as queued](narrator-log-project-labels-and-queue-2026-12-06.png)
*Three real summaries from the narrator log on my MacBook Pro, captured 6 Dec 2026 at 14:28. Each starts with its project name. The middle one waited 13.2 seconds for another agent to finish talking.*

## Claude Code had never said a word

When I first drafted this post I had to admit that the Claude Code session I'd built all of this in had never spoken. By 20:27 that evening the log held 66 Claude replies marked "no terminal (background job)" and not one real summary out loud. The only Claude lines I'd heard were my own tests.

The narrator decides whether a person is there by asking for the hook's terminal, and Claude Code runs its hooks without one. I went through every open window on the Mac and found the same thing in all five Claude sessions. Now the narrator also looks at the Claude process that launched the hook and asks whether *that* has a terminal. A window I'm sitting at does. I kept Claude's own background agents quiet at first, then changed my mind on the 6th: those are jobs I start and walk away from, which is exactly when I want to be told. That switch is tested, but I haven't heard one speak yet.

The fix went in at 20:29, and at 20:30:42 a Claude window working on my [benchmark lab](/butcher-bay-linux-crash-ai-lab-two-boxes/2026-12-04/) spoke up without being prodded. Between 20:31 and 14:23 the next afternoon, the narrator read me 109 real summaries: 73 from Claude, 21 from Grok, 14 from DeepSeek's harness and one from OpenCode.

## When an agent forgets its line

Sessions that were already open don't know about the `Spoken summary:` rule, and some agents simply forget. My first fallback read out the first two sentences of the reply, which is usually throat-clearing. The bit I needed, "run this and tell me what it says", tends to be at the bottom.

Now a reply without the line goes to Qwen4 35B, the everyday model on my two Linux lab boxes, with orders to write one for me. That does mean the text of the reply leaves the MacBook, though only over SSH to my own hardware. It rewrote 47 replies in that same 18-hour window, taking 0.5 to 3.0 seconds with a median of 1.0. If the lab is busy or down, the narrator falls back to the first real sentence plus the last one that asks me for something.

I checked eight of those rewrites against what the agent had really written, all from one busy Claude project on the first evening. Six were right. One told me a benchmark tab had finished when it was still running, and another said some update packages were "staged and waiting" when the agent had only said they should be. That's two wrong out of eight, so a rewritten summary is a nudge to go and look, not something to act on. The agent's own line is better, and new sessions write it themselves.

## How fast Kokoro is on an M4 Max

Before wiring anything up, I timed Kokoro on its own. The first number is a fresh process loading the model from disk, which is what you'd get with no server. The rest went to the warm server with an 8.35-second test sentence.

| Kokoro on the MacBook Pro (M4 Max), 5 Dec | Time | Audio produced |
|---|---|---|
| Fresh process, model load included | 6.91 s | 6.93 s |
| Server, first request (loads the model) | 6.65 s | 8.35 s |
| Server, warm requests 2 to 4 | 0.19 to 0.23 s | 8.35 s each |

Warm, that's 36 to 44 times faster than real time (8.35 s of audio in 0.19 to 0.23 s; that ratio is my arithmetic, not a tool's output). The server hands back a whole WAV file at once, so the real wait before I hear anything is the full request time, not the first byte. That's why the server stays running from login, and why it warms itself up with a throwaway sentence when it starts.

The narrator log times the same step in real use: from the moment it has the words to the moment playback starts. My short "Test only" sentences started in 0.38 to 0.75 seconds. Real summaries are longer, and Kokoro renders the whole clip before it plays, so the 109 real ones took 0.45 to 1.81 seconds with a median of 1.06. That leaves out time spent waiting in line, and a rewritten summary adds its second or so on top.

## Six agents talk, three don't yet

Every agent hooks in differently. Claude Code, Grok and Qwen take hooks in their settings, OpenCode and Hermes take plugins, Pi takes a TypeScript extension, Codex and Kimi take hook blocks of their own, and DeepSeek's harness takes a small plugin. Here's how I tested each one on 5 December. Everything ran on the MacBook Pro except Pi, which only lives on the Strix boxes.

| Agent | How I tested it | Result |
|---|---|---|
| Claude Code (and `claude-lab`) | Scripted turn with a force-speak override; same turn without it stayed quiet | Spoke in 0.44 s (0.38 s via the lab launcher) |
| Grok | Same method | Spoke in 0.48 s; plain `grok -p` stayed quiet |
| Qwen Code | Same method | Spoke in 0.72 s; plain `qwen -p` stayed quiet |
| OpenCode | A script drove the real OpenCode terminal interface | Spoke in 0.48 s; `opencode run` stayed quiet |
| Hermes | A script drove the real Hermes chat interface | Spoke in 0.75 s; `hermes -z` stayed quiet |
| DeepSeek Harness | Real sessions, no script | Speaks; 14 real summaries by the next afternoon |
| Pi | A script drove Pi's terminal interface on strix1 | Prompt side fired; end of turn never heard |
| Codex | Not yet | Needs me to trust the hooks once with `/hooks` |
| Kimi | Not yet | Logged out (more on that below) |

The force-speak override matters to how you read that table, and it's exactly how the Claude problem got past me. For Claude, Grok and Qwen I proved the hook fires, the summary gets picked and the voice plays, plus the reverse: an unforced scripted run stays silent. I'd forced my way past the one check that was broken. Claude and Grok have since proved themselves in real windows; Qwen hasn't had its turn yet. OpenCode and Hermes got the stronger test: a script ran their real terminal interfaces through a pseudo-terminal and typed the prompt in, the way I would.

OpenCode and Hermes were the awkward ones. Both do their work in a single shared background server with no terminal of its own, so the usual "is a person watching?" check sees nothing. The narrator now looks at which OpenCode or Hermes client windows are open instead: a chat window on a terminal speaks, a one-shot scripted run doesn't.

![Narrator log lines showing each agent's test sentence and how long it took to start speaking](narrator-log-harness-test-timings-2026-12-05.png)
*Filtered narrator log on the MacBook Pro, captured 5 Dec 2026 at 19:39. Each line is one test sentence and the seconds from text to sound. The 0.14 and 0.15 s lines are the mute and interrupt tests; the last three came from other machines.*

## OpenCode ran my plugin three times

The first live OpenCode test said nothing at all. The log showed one copy of the summary marked as a duplicate, then a "No such file or directory" error, then "superseded before playback".

A debug pass explained the first half. OpenCode 2.4 started my plugin three times, so three copies saw every event and fired three hook processes within 2 milliseconds of each other. In that run one copy was thrown out as a duplicate, one hit the file error, and the one that got as far as speaking was cancelled. My reading of the code is that all three were racing to write the same small state file, one renamed it out from under another, and the survivor then believed a newer summary had arrived and stood down.

Whatever the exact interleaving, the fix was a file lock around the check-and-claim step, so only one process at a time can decide "this one is mine". A new test fires six identical calls at once and expects exactly one spoken sentence and no errors. It passes, and the rerun of the live OpenCode turn spoke in 0.58 seconds with the two extra copies logged as duplicates.

## The sentence that was supposed to stay silent

The two Strix boxes are the [pair of Bosgame M5 Linux machines](/two-m5s-one-deepseek/2026-11-25/) in my lab, with nobody listening to them, so their agents shouldn't speak in the room. They speak on the MacBook Pro I'm connected from. The trick is a special connection alias, `strix1-voice`, that carries one extra reverse forward from the box's loopback port back to a relay on my Mac's loopback port. Connect with plain `ssh strix1` and the box is supposed to stay silent.

So I tested exactly that. A plain `ssh strix1` session ran `voice say "Test only. This must stay silent."`, and the narrator log on my Mac shows it playing four seconds after the previous test line. (My AirPods were on the charger, so the desk speakers got it.)

![Narrator log showing a relay test sentence that was meant to stay silent being spoken anyway](narrator-log-relay-must-stay-silent-2026-12-05.png)
*Filtered narrator log on the MacBook Pro, captured 5 Dec 2026 at 19:39. At 19:17:21 the sentence sent over a plain connection was spoken anyway; at 19:18:37 the retest after the fix went through the voice alias as intended.*

The culprit was SSH connection sharing. My SSH config has a fleet-wide stanza for every lab host, `strix1-*` included, that turns on `ControlMaster auto` with `ControlPersist 10m`. My new `strix1-voice` alias matched that pattern, so its forward rode on a shared master connection, and a master that persists for ten minutes after logout keeps its forwards open with it. The relay port on strix1 was still listening when the plain session came along and found it.

The fix has two parts. The voice aliases now say `ControlMaster no`, so each voice login gets a connection of its own that dies when I log out. And the block sits above the fleet-wide stanza, because [ssh_config uses the first value it finds](https://man.openbsd.org/ssh_config) for each setting. Put it below and the shared stanza wins again. On the retest, the forward was gone after logout (zero listeners on the relay port), and the plain session logged "relay unreachable, not speaking here" and kept its mouth shut. strix2 also drops its forward at logout.

## The Strix boxes and the Mac mini speak through the MacBook

Once the forward behaved, a Claude turn on strix1 was spoken on the Mac in 0.38 seconds and one on strix2 in 0.49 seconds. The first relayed clip of the day was cold at 3.27 seconds; the warm ones after it took 0.26. Like the MacBook tests, these were scripted turns with the force-speak override, so they prove the relay path, not the live-window detection on Linux.

The Mac mini took two tries. The first install died when a folder in the shared uv download cache vanished mid-install (os error 2), and the retry with a private cache folder went through cleanly. The mini runs its own Kokoro server, which made a test clip in 0.88 seconds cold and 0.14 seconds warm. It only relays when I've come in over SSH: a forced Claude turn over the `aimacmini-voice` alias was spoken on the MacBook in 0.36 seconds, and over plain `ssh aimacmini` it logged "relay unreachable" and stayed quiet. Nobody has heard the mini's own speakers yet; nothing was played out loud there.

## Then a security review found four more holes

An automated review runs over my code when I push it, and it didn't like the relay. Three findings came back on the first pass, and all three were real.

The worst was the token. The box proved itself to my Mac by sending a shared secret with every message, but nothing proved the Mac to the box. If any other program on the box grabbed that port while I was logged out, it would have been handed the secret and the summaries. The other two were smaller: a malformed request could leave the relay reading until the connection closed, and a summary beginning with a dash could be taken as an option by the Mac's built-in `say` command, which is only used when Kokoro is down.

I fixed those by having each side prove it knows the secret without sending it. Then the reviewer looked at the fix and found a fourth. A program squatting on one box could pass the greeting along to my real Mac through the *other* box, collect a genuine proof, and read the summary anyway. Fair point. Messages are now encrypted with a key that's used once, so a go-between gets scrambled bytes and my Mac still gets its sentence.

![Terminal showing seven relay security tests passing, including the squatter and middleman cases](relay-security-tests-2026-12-06.png)
*The relay's security tests on my MacBook Pro, captured 6 Dec 2026 at 14:27. The squatter and middleman tests each run a hostile server on a spare port and check that it never sees the secret or the text.*

I have no sign that anyone exploited any of this, and it would have taken a hostile program already running on my own lab box. Please don't lift the encryption for your own project, either. It's put together from Python's standard library, and it's had an automated reviewer but no cryptographer. For something that guards more than "the tests pass now", a private socket file carried over SSH is the boring and better answer.

## Talking back took a volume slider

The other half is two-way voice, through [VoiceMode](https://github.com/mbailey/voicemode) 9.2.1 (MIT) installed as a Claude Code plugin and pointed at the same local server. Listening is [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), which is CC-BY-4.0: permissive, but not the MIT or Apache terms the rest of the stack uses. On a 7.15-second test sentence it transcribed every word in 0.49 seconds warm, after a 38.8-second first load. The catch is that the test sentence was Kokoro's own synthetic voice, not mine.

My first three live round trips failed. One heard only "A", and two came back "no speech detected". The likely cause is about as mundane as it gets: my AirPods volume was all the way down, so I couldn't hear VoiceMode's cue telling me when to talk. Three failed tests, one volume slider. On the fourth try, at 19:37, it spoke the prompt in 0.3 seconds, recorded for 10.9, and Parakeet transcribed my sentence in 0.4 seconds. I checked it against what I'd said, and it matched word for word.

You can hear the exchange below, with one honest asterisk. VoiceMode keeps nothing, so there was no recording to hand you. This clip is a re-creation: the narrator's line is Kokoro, generated by the same local server, and my answer was recorded separately on purpose, through the same AirPods, for this post. Getting it took four takes, because the first came in early, the second caught me unready, and for the third the Mac's sound output was muted. I still don't know how that happened. Nothing I'd installed touches the system volume.

<audio controls preload="metadata">
  <source src="/assets/2026-12-06/voice-two-way-exchange-2026-12-05.m4a" type="audio/mp4">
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

I also promised that sub-agents stay silent, and in DeepSeek's harness they didn't. At 20:22 on the 5th, a background helper's report got as far as the speech queue and was only cancelled because the same report woke the main window a second later. My plugin was looking for the "I'm a helper" marker in the wrong place, and my test had invented a session that kept it there, so the test passed. I fixed it on the 6th and replayed both real transcripts through the old and new versions: the old one sends the helper's report to the voice, the new one doesn't. I haven't watched a fresh helper finish in a live window yet.

Kimi is logged out. I upgraded it from 2.8.1 to 2.9.0 at the start of the session, and when I went to test it, its credentials file had empty tokens, rewritten at 18:19. I can't tell you the upgrade did it, and I didn't back up that file first, so I can't put it back either. It needs `/login`.

Pi is unfinished. The extension caught my prompt on strix1, but Pi couldn't reach the lab model during the test (a scripted turn died with ECONNRESET), so no turn ever ended for it to speak. Codex needs me to approve the three voice hooks once with `/hooks`, and I haven't heard it speak yet.

The repo now has 105 unit tests, and they run on both macOS and Linux for every change. One uninstaller pulls every hook, plugin, instruction block and SSH alias back out, and the installers back up what they change.

## Where this leaves tomorrow

The voice itself was the easy part. Nearly everything after that was manners: say who you are, wait your turn, ask for what you need first, and don't speak when nobody's there.

The bug I'd want someone else to steal is still the SSH one. If you add a forward to a host that already uses connection sharing, the forward lives as long as the master does. The one I'm taking personally is the forced test: I made Claude speak by skipping the very check that was keeping it silent.

What's left is the dull list: approve the Codex hooks, log Kimi back in, finish the Pi test, and listen to the mini's own speakers at least once. I also want to run that rewrite check on more than eight summaries, because two wrong out of eight is a number I'd like to see move.

## Sources

Read on 5 Dec 2026:

- [Kokoro-82M model card](https://huggingface.co/hexgrad/Kokoro-82M) on Hugging Face: 82 million parameters, Apache-2.0 licence.
- [MLX-Audio on GitHub](https://github.com/Blaizzy/mlx-audio): MIT licence, OpenAI-compatible server, Parakeet support listed.
- [VoiceMode on GitHub](https://github.com/mbailey/voicemode): MIT licence and the Claude Code plugin install route.
- [NVIDIA Parakeet TDT 0.6B v3 model card](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3): CC-BY-4.0 licence. I ran the MLX conversion, `mlx-community/parakeet-tdt-0.6b-v3`.
- [OpenBSD ssh_config manual](https://man.openbsd.org/ssh_config): "the first obtained value for each directive is used", and how `ControlPersist` keeps a master connection open after the first client leaves.

Every timing above comes from my own narrator log and the session's command output on 5 and 6 Dec; the 109 summaries run from 20:31 on the 5th to 14:23 on the 6th and leave out my test lines. I didn't benchmark Kokoro against any other voice engine, and I didn't test the narrator on any Mac but the MacBook Pro and the Mac mini.
