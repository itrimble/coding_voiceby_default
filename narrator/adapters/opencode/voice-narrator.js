// OpenCode plugin: speak a short plain-English summary when a turn finishes.
// Installed as ~/.config/opencode/plugins/voice-narrator/index.js by
// scripts/install-voice-out.sh. All decisions (mute, summary, dedupe) live in
// ~/.voice-stack/bin/voice; this file only forwards the final text.
//
// OpenCode 2 (checked on 2.4.4/2.4.5, 5 Dec 2026): plugins run in the shared
// `opencode serve` process, which has no terminal, so the narrator decides from
// the OpenCode client processes (a TUI on a terminal speaks; `opencode run`
// doesn't). Turn text arrives in `session.text.ended`; the turn ends with
// `session.execution.succeeded`. OpenCode 1 is supported through server().
import { spawn } from "node:child_process"
import { appendFileSync, existsSync } from "node:fs"
import { homedir } from "node:os"
import { join } from "node:path"

const VOICE = join(homedir(), ".voice-stack", "bin", "voice")
const DEBUG_LOG = join(homedir(), ".voice-stack", "logs", "opencode-debug.log")
// The OpenCode server is long-lived and shared, so debug is a flag file, not an env var.
const DEBUG_FLAG = join(homedir(), ".voice-stack", "debug-opencode")

function debug(label, value) {
  if (!existsSync(DEBUG_FLAG)) return
  try {
    appendFileSync(DEBUG_LOG, `${new Date().toISOString()} ${label} ${JSON.stringify(value).slice(0, 1500)}\n`)
  } catch {}
}

function callVoice(event, payload) {
  try {
    const child = spawn(VOICE, ["hook", "opencode", "--event", event], { stdio: ["pipe", "ignore", "ignore"] })
    child.on("error", () => {})
    child.stdin.end(JSON.stringify({ ...payload, adapter_interactive: true }))
  } catch {}
}

const unwrap = (res) => (res && typeof res === "object" && "data" in res && !Array.isArray(res) ? res.data : res)
const props = (event) => event?.properties ?? event?.data ?? event?.payload ?? {}

async function sessionInfo(getSession, sessionID) {
  try {
    const s = unwrap(await getSession(sessionID))
    return { sub: Boolean(s?.parentID ?? s?.parentId ?? s?.parent), cwd: s?.location?.directory ?? s?.directory }
  } catch {
    return { sub: false, cwd: undefined }
  }
}
const isSubagent = async (getSession, sessionID) => (await sessionInfo(getSession, sessionID)).sub

export default {
  id: "voice-narrator",

  // OpenCode 2
  async setup(ctx) {
    const lastMessage = new Map() // sessionID -> assistantMessageID
    const texts = new Map() // assistantMessageID -> Map(ordinal -> text)
    const controller = new AbortController()
    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({ signal: controller.signal })) {
          const p = props(event)
          if (event?.type === "session.text.ended" && p.assistantMessageID) {
            if (!texts.has(p.assistantMessageID)) texts.set(p.assistantMessageID, new Map())
            texts.get(p.assistantMessageID).set(p.ordinal ?? 0, p.text ?? "")
            lastMessage.set(p.sessionID, p.assistantMessageID)
          } else if (event?.type === "session.execution.succeeded" && p.sessionID) {
            const id = lastMessage.get(p.sessionID)
            const parts = id ? texts.get(id) : undefined
            lastMessage.delete(p.sessionID)
            if (id) texts.delete(id)
            if (!parts) continue
            const info = await sessionInfo((sessionID) => ctx.session.get({ sessionID }), p.sessionID)
            if (info.sub) continue
            const text = [...parts.entries()].sort((a, b) => a[0] - b[0]).map((e) => e[1]).join("\n")
            debug("turn", { sessionID: p.sessionID, chars: text.length, cwd: info.cwd })
            if (text.trim()) callVoice("stop", { text, session_id: p.sessionID, cwd: info.cwd })
          }
        }
      } catch (err) {
        debug("subscribe-error", String(err))
      }
    })()
    try {
      // Runs while the prompting client (TUI or `opencode run`) is certainly alive;
      // the narrator records whether this session is scripted. Never blocks admission.
      await ctx.session.hook("prompt", (event) => {
        const sessionID = event?.sessionID ?? event?.sessionId
        void (async () => {
          const info = sessionID ? await sessionInfo((id) => ctx.session.get({ sessionID: id }), sessionID) : {}
          debug("prompt", { sessionID, cwd: info.cwd })
          callVoice("prompt", { session_id: sessionID, cwd: info.cwd })
        })()
      })
    } catch (err) {
      debug("prompt-hook-error", String(err))
    }
    return () => controller.abort()
  },

  // OpenCode 1
  async server({ client }) {
    return {
      event: async ({ event }) => {
        const p = props(event)
        const idle = (event?.type === "session.status" && p?.status?.type === "idle") || event?.type === "session.idle"
        if (!idle || !p.sessionID) return
        try {
          if (await isSubagent((id) => client.session.get({ path: { id } }), p.sessionID)) return
          const msgs = unwrap(await client.session.messages({ path: { id: p.sessionID } })) || []
          const last = [...msgs].reverse().find((m) => m?.info?.role === "assistant")
          const text = (last?.parts || []).filter((x) => x.type === "text" && !x.synthetic).map((x) => x.text).join("\n")
          if (text.trim()) callVoice("stop", { text })
        } catch {}
      },
      "chat.message": async () => callVoice("prompt", {}),
    }
  },
}
