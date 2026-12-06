/**
 * DeepSeek Harness (dsh) plugin: speak a short plain-English summary when a turn completes.
 *
 * Installed by scripts/install-voice-adapters.sh and mounted host-level in the dsh-tui profile
 * with one `- insert:` row in ~/.dsh/profiles/dsh-tui/cordis.patch.yml. All decisions (mute,
 * summary, dedupe, terminal/headless, relay) live in ~/.voice-stack/bin/voice; this only forwards
 * text. The TUI runs on a terminal, so the narrator's own tty check applies: `dsh headless` and the
 * `dsh web` server stay quiet. Sub-agent sessions (with a parentSession) never speak.
 * Event shapes from dsh 0.2.2-rc.5 docs/persistence-catalog.md (5 Dec 2026):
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

function sessionKey(session) {
  return String(session?.id ?? session?.sessionId ?? 'default')
}

function isChild(session) {
  return Boolean(session?.parentSession ?? session?.parentSessionId ?? session?.parent)
}

export function apply(ctx) {
  const lastText = new Map()

  ctx.on('session/event', (session, event) => {
    try {
      if (!event || isChild(session)) return
      const key = sessionKey(session)
      const cwd = typeof session?.cwd === 'string' ? session.cwd : undefined
      if (event.type === 'turn/start') {
        lastText.delete(key)
        callVoice('prompt', { session_id: key, cwd })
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
