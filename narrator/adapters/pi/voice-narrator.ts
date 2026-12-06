// Pi extension: speak a short plain-English summary when a turn settles.
// Installed as ~/.pi/agent/extensions/voice-narrator.ts by scripts/install-voice-adapters.sh.
// All decisions (mute, summary, dedupe, relay) live in ~/.voice-stack/bin/voice;
// this only forwards the turn's final text. Only the terminal UI speaks
// (`ctx.mode === "tui"`): `pi -p`, JSON and RPC runs stay quiet. Checked against
// Pi 1.8.0's docs/extensions.md (5 Dec 2026). Benchmarks run Pi with their own
// PI_CODING_AGENT_DIR, so they never load this file.
import { spawn } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";

const VOICE = join(homedir(), ".voice-stack", "bin", "voice");

function callVoice(event: string, payload: Record<string, unknown>): void {
  try {
    const child = spawn(VOICE, ["hook", "pi", "--event", event], { stdio: ["pipe", "ignore", "ignore"] });
    child.on("error", () => {});
    child.stdin.end(JSON.stringify(payload));
  } catch {
    // a voice problem must never break Pi
  }
}

function textOf(message: any): string {
  const content = message?.content;
  if (typeof content === "string") return content;
  if (!Array.isArray(content)) return "";
  return content
    .filter((part: any) => part?.type === "text" && typeof part.text === "string")
    .map((part: any) => part.text)
    .join("\n");
}

export default function (pi: any) {
  let lastText = "";

  pi.on("input", async (event: any, ctx: any) => {
    if (ctx?.mode === "tui" && event?.source === "interactive") callVoice("prompt", {});
  });

  pi.on("message_end", async (event: any) => {
    if (event?.message?.role !== "assistant") return;
    const text = textOf(event.message);
    if (text.trim()) lastText = text;
  });

  pi.on("agent_settled", async (event: any, ctx: any) => {
    const text = lastText;
    lastText = "";
    if (event?.aborted || ctx?.mode !== "tui" || !text.trim()) return;
    callVoice("stop", { text, cwd: ctx?.cwd });
  });
}
