# X draft for 2026-12-05: my coding agents talk back, locally

Status: draft only. Checked locally for the 280-character limit and the takeaway (Gate 7 wording); not run through `x-publish.mjs` gates. Not queued and not posted; Ian reviews first. The blog URL below assumes the post is filed in product-diary as `posts/2026-12-05/coding-agents-local-voice.md`, so the live-URL gate will fail until that post is published. Queue it with `node ~/projects/product-diary/bin/x-queue.mjs add <draft.json>` only after that (save the JSON below as `content/x/2026-12-05-coding-agents-local-voice.json` first).

Takeaway: "If you add an SSH forward to a host that uses connection sharing, the forward lives as long as the master does." It appears verbatim in post 4.

Images: `narrator-log-project-labels-and-queue-2026-12-06.png` (post 2, captured 6 Dec 2026 at 14:28) and `narrator-log-relay-must-stay-silent-2026-12-05.png` (post 3, captured 5 Dec 2026 at 19:39), both in the blog draft's assets. They are filtered views of the narrator log, title bars cropped off.

Post lengths: 242, 253, 213, 272, 257 characters; link reply 175.

```json
{
  "id": "2026-12-05-coding-agents-local-voice",
  "lane": "ai-local-models",
  "takeaway": "If you add an SSH forward to a host that uses connection sharing, the forward lives as long as the master does.",
  "blog_url": "https://blog.remnantsecurity.com/coding-agents-local-voice/2026-12-05/",
  "link_reply": "The full write-up, with every timing, why Claude Code never spoke at first, and what still doesn't work: https://blog.remnantsecurity.com/coding-agents-local-voice/2026-12-05/",
  "posts": [
    {
      "text": "My coding agents now tell me out loud what they finished, which project it was and what they need from me. The voice runs on my own machines, no cloud service. Most of the work wasn't the talking. It was teaching the thing when to stay quiet."
    },
    {
      "text": "In the first 18 hours it read me 109 real summaries, typically starting about a second after it had the words. Each one opens with the project name, because out loud you can't see which window is talking. If two agents finish together, the second waits.",
      "media": [
        {
          "path": "/Users/ian/projects/coding_voiceby_default/content/blog/2026-12-05-coding-agents-local-voice/assets/narrator-log-project-labels-and-queue-2026-12-06.png",
          "alt": "Terminal showing three spoken summaries from the narrator log, each starting with its project name; one waited 13.2 seconds in the queue."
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
      "text": "Fix: ControlMaster no on the voice aliases, placed above the shared stanza, since ssh uses the first value it finds. Then a security review found four more holes in the same relay, including one in my fix for the first three. All four are closed and tested."
    }
  ]
}
```
