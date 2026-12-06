/**
 * DeepSeek Harness (dsh) plugin: speak a short plain-English summary when a turn completes.
 *
 * Installed by scripts/install-voice-adapters.sh and mounted host-level in the dsh-tui profile
 * with one `- insert:` row in ~/.dsh/profiles/dsh-tui/cordis.patch.yml. All decisions (mute,
 * summary, dedupe, terminal/headless, relay) live in ~/.voice-stack/bin/voice; this only forwards
 * text. The TUI runs on a terminal, so the narrator's own tty check applies: `dsh headless` and the
 * `dsh web` server stay quiet. Sub-agent sessions never speak or hush.
 * Shapes from dsh 0.2.2-rc.5 (docs/persistence-catalog.md, dsh-session types.d.ts):
 *   session { id, header: { cwd?, origin?: 'subagent', parentSession? } }; origin, not parentSession,
 *   marks a sub-agent (old forks keep a parentSession),
 *   user/message { content, source: { kind } }; kind 'user' is a typed prompt, 'subagent-settled' is a
 *   helper reporting in, which also starts a turn,
 *   command/run { name, source: { kind } }: a typed slash command such as /goal,
 *   assistant/message { turn, step, message, stream, interrupted? }, turn/end { turn, reason: { kind } }.
 */
import { spawn } from 'node:child_process'
import { homedir } from 'node:os'
import { join } from 'node:path'

export const name = 'voice-narrator'

const VOICE = join(homedir(), '.voice-stack', 'bin', 'voice')

function callVoice(event, payload) {
  try {
    const child = spawn(VOICE, ['hook', 'dsh', '--event', event], { stdio: ['pipe', 'ignore', 'ignore'] })
    child.on('error', () => {})
    child.stdin.on('error', () => {})
    child.stdin.end(JSON.stringify(payload))
  } catch {
    // a voice problem must never break dsh
  }
}

export function textOf(message) {
  const content = message?.content
  if (typeof content === 'string') return content
  if (!Array.isArray(content)) return typeof message?.text === 'string' ? message.text : ''
  return content
    .filter((part) => part && part.type === 'text' && typeof part.text === 'string')
    .map((part) => part.text)
    .join('\n')
}

// Typed input, and automatic /goal rounds: each round starts as the last one ends (one session ran 256),
// so hushing the previous round leaves only the final summary. A helper reporting in hushes nothing.
const HUSHES = new Set(['user', 'goal'])

function isSubagent(session) {
  return session?.header?.origin === 'subagent'
}

export function apply(ctx) {
  const lastText = new Map()

  ctx.on('session/event', (session, event) => {
    try {
      if (!event || isSubagent(session)) return
      const key = String(session?.id ?? 'default')
      const cwd = session?.header?.cwd
      if (event.type === 'turn/start') {
        lastText.delete(key)
      } else if (event.type === 'user/message' || event.type === 'command/run') {
        if (HUSHES.has(event.data?.source?.kind)) callVoice('prompt', { session_id: key, cwd })
      } else if (event.type === 'assistant/message') {
        const data = event.data ?? {}
        if (data.interrupted) return
        const text = textOf(data.message)
        if (text.trim()) lastText.set(key, text)
      } else if (event.type === 'turn/end') {
        const text = lastText.get(key) ?? ''
        lastText.delete(key)
        if (event.data?.reason?.kind !== 'completed' || !text.trim()) return
        callVoice('stop', { text, session_id: key, cwd })
      }
    } catch {
      // never let narration affect the agent loop
    }
  })
}
