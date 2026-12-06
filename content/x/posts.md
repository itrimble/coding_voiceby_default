# X draft for 2026-12-05: my coding agents talk back, locally

Status: draft only. Checked locally for the 280-character limit and the takeaway (Gate 7 wording); not run through `x-publish.mjs` gates. Not queued and not posted; Ian reviews first. The blog URL below assumes the post is filed in product-diary as `posts/2026-12-05/coding-agents-local-voice.md`, so the live-URL gate will fail until that post is published. Queue it with `node ~/projects/product-diary/bin/x-queue.mjs add <draft.json>` only after that (save the JSON below as `content/x/2026-12-05-coding-agents-local-voice.json` first).

Takeaway: "If you add an SSH forward to a host that uses connection sharing, the forward lives as long as the master does." It appears verbatim in post 4.

Images: `narrator-log-harness-test-timings-2026-12-05.png` (post 2) and `narrator-log-relay-must-stay-silent-2026-12-05.png` (post 3), both in the blog draft's assets. They are filtered views of the narrator log, captured 5 Dec 2026 at 19:39, title bars cropped off.

Post lengths: 239, 234, 213, 272, 254 characters; link reply 159.

```json
{
  "id": "2026-12-05-coding-agents-local-voice",
  "lane": "ai-local-models",
  "takeaway": "If you add an SSH forward to a host that uses connection sharing, the forward lives as long as the master does.",
  "blog_url": "https://blog.remnantsecurity.com/coding-agents-local-voice/2026-12-05/",
  "link_reply": "The full write-up, with every timing, the OpenCode race bug and what still doesn't work: https://blog.remnantsecurity.com/coding-agents-local-voice/2026-12-05/",
  "posts": [
    {
      "text": "My coding agents now read me a one- or two-sentence summary out loud when they finish a task. The voice runs entirely on my MacBook, warm in under a second. Most of the work wasn't the talking. It was teaching the thing when to stay quiet."
    },
    {
      "text": "Five of my eight agents have spoken in tests so far. Short test sentences started playing 0.38 to 0.75 s after the turn ended. Scripted and background runs stay silent on purpose, and typing my next prompt cuts the voice off mid-word.",
      "media": [
        {
          "path": "/Users/ian/projects/coding_voiceby_default/content/blog/2026-12-05-coding-agents-local-voice/assets/narrator-log-harness-test-timings-2026-12-05.png",
          "alt": "Terminal showing narrator log lines, one per agent test sentence, each with the seconds from text to sound, mostly under 0.8 s."
        }
      ]
    },
    {
      "text": "My Linux lab boxes have nobody listening, so they speak through the Mac over a dedicated SSH alias. Then a test line sent over a plain connection, literally \"This must stay silent\", came out of my speakers anyway.",
      "media": [
        {
          "path": "/Users/ian/projects/coding_voiceby_default/content/blog/2026-12-05-coding-agents-local-voice/assets/narrator-log-relay-must-stay-silent-2026-12-05.png",
          "alt": "Terminal showing relay log lines, including the test sentence 'This must stay silent' spoken at 19:17:21, then a later retest."
        }
      ]
    },
    {
      "text": "Cause: my SSH config shares connections (ControlMaster auto, ControlPersist 10m). The voice alias matched, so its forward rode a master that outlived my logout. If you add an SSH forward to a host that uses connection sharing, the forward lives as long as the master does."
    },
    {
      "text": "Fix: ControlMaster no on the voice aliases, placed above the shared stanza, since ssh uses the first value it finds. Still open: Codex hooks, a logged-out Kimi, and Pi. Two-way voice works now, after three failed tests traced to an AirPods volume slider."
    }
  ]
}
```
