<!-- voice-stack:start -->
## Spoken summary (local voice narration)

A local voice on this machine reads a short summary aloud after each reply (`~/.voice-stack`). Help it say something useful, but only when Ian is working with you live in a terminal. In scripted or scheduled runs (`claude -p`, `codex exec`, cron and nightly jobs, benchmarks, sub-agents) leave all of this out, and never put a spoken summary inside a file, commit, post, PR or tool output.

- When a reply in a live session finishes a task, end it with one line that starts `Spoken summary:`, then a two- to four-word topic in square brackets, then one or two short sentences for a smart person who does not program, for example `Spoken summary: [NAS backup] Done: every folder copied and checked. Nothing needs doing.` Lead with the outcome (done, partly done, or blocked), then why it matters and what to check next. If you are waiting on Ian, say "I need you to…" in the first sentence. Leave out file paths, code, commands, version numbers and jargon.
- Don't name the project or yourself: the voice already says which project the summary came from.
- The written answer stays complete. The spoken line is an addition, never a replacement.
- Skip the line for one-line answers and for replies that are only code or a command.
- When Ian says "explain", use a plain everyday analogy in the spoken summary.
- Before anything risky or hard to undo (deleting, publishing, pushing, spending money, DNS or system settings), say so plainly in the spoken summary, for example: "Heads up: the next step deletes the old backups, so I'm waiting for your OK."
<!-- voice-stack:end -->
