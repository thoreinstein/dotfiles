// @ts-nocheck -- Pi provides this API only when loading extensions.
import { execFileSync } from "node:child_process";
import { accessSync, constants, existsSync, lstatSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { delimiter, join } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Read-only environment doctor.
//
// /doctor prints tools as pi resolves them, direnv and mise state for the working directory, the
// model's limits against the compaction settings, package and settings notes, and MCP auth age.
// At start-up and on a model change it runs only the cheap local checks and says one line, only
// when something is wrong. After a run that ends in a provider error it names the kind of error
// and one safe next check. It never changes PATH, installs, retries or switches providers.

const TOOLS = ["git", "gh", "jq", "node", "nix", "direnv", "rtk", "engram"];
// The only commands the doctor runs. The test checks every command against this list.
export const READ_ONLY = ["direnv status", "mise ls --missing"];
const MISE_CONFIGS = ["mise.toml", ".mise.toml", ".tool-versions"];

const CLASSES = [
  ["auth", (s, m) => s === 401 || s === 403 || /api.?key|unauthori[sz]ed|forbidden|invalid.*token/.test(m),
    "Check the provider key or login for this model; nothing else will fix it."],
  ["rate-limit", (s, m) => s === 429 || s === 529 || /rate.?limit|overloaded|too many requests/.test(m),
    "Wait and retry later, or pick another model yourself. This is not a context problem."],
  ["context-overflow", (_s, m) => /context length|prompt is too long|maximum context|too many tokens|context window/.test(m),
    "Compact (/compact) or start a new session; check the model's declared context window with /doctor."],
  ["tool-contract", (_s, m) => /tool_use|tool schema|grammar|invalid.*tool|tool.*invalid/.test(m),
    "A tool definition or tool call was rejected by the provider; note which tool and model."],
  ["timeout", (_s, m) => /timed? ?out|timeout/.test(m),
    "Retry once; if it repeats, check the provider's status page."],
  ["connection", (_s, m) => /econn|fetch failed|socket hang up|network|enotfound|eai_again/.test(m),
    "Check the network or VPN, then retry."],
  ["server", (s) => s >= 500,
    "Provider-side failure; retry later."],
];

export function classifyProviderError(status, message) {
  const m = String(message ?? "").toLowerCase();
  const hit = CLASSES.find(([, test]) => test(status, m));
  return hit ? { kind: hit[0], next: hit[2] } : { kind: "unknown", next: "Read the error text; /doctor shows the model and environment." };
}

function realEnv(ctx, sessionStart) {
  return {
    home: homedir(),
    cwd: ctx.cwd,
    path: (process.env.PATH ?? "").split(delimiter).filter(Boolean),
    executable: (p) => { try { accessSync(p, constants.X_OK); return true; } catch { return false; } },
    exists: existsSync,
    readFile: (p) => readFileSync(p, "utf8"),
    lstat: lstatSync,
    exec: (cmd, args) => {
      try {
        return execFileSync(cmd, args, { cwd: ctx.cwd, encoding: "utf8", timeout: 5000, stdio: ["ignore", "pipe", "ignore"] });
      } catch { return ""; }
    },
    model: ctx.model,
    sessionStart,
  };
}

// Returns { lines, warnings }. full: false skips everything that runs a command.
export function diagnose(env, { full }) {
  const lines = [], warnings = [];
  const warn = (w) => { warnings.push(w); lines.push(`! ${w}`); };

  for (const name of TOOLS) {
    const found = env.path.map((d) => join(d, name)).find((p) => env.executable(p));
    lines.push(`${name.padEnd(8)} ${found ?? "missing"}`);
    if (!found) warn(`${name} is not on pi's PATH`);
  }

  if (full && env.exists(join(env.cwd, ".envrc"))) {
    const allowed = /Found RC allowed (\S+)/.exec(env.exec("direnv", ["status"]))?.[1];
    if (allowed !== undefined && allowed !== "0" && allowed !== "true") warn(`${join(env.cwd, ".envrc")} is not allowed (read it, then direnv allow)`);
  }
  if (full && MISE_CONFIGS.some((f) => env.exists(join(env.cwd, f)))) {
    for (const line of env.exec("mise", ["ls", "--missing"]).split("\n").map((l) => l.trimEnd()).filter(Boolean)) warn(`mise: ${line}`);
  }

  const settingsPath = join(env.home, ".pi", "agent", "settings.json");
  let settings = {};
  try { settings = JSON.parse(env.readFile(settingsPath)); } catch { /* none */ }
  const m = env.model;
  const window = m?.contextWindow;
  if (m && !window) warn(`model ${m.provider}/${m.id} has no declared context window`);
  else if (m) lines.push(`model ${m.provider}/${m.id}: context window ${window}, max output ${m.maxTokens ?? "unknown"}`);
  const { reserveTokens: reserve, keepRecentTokens: keep } = settings.compaction ?? {};
  if (window && reserve != null && keep != null && (reserve + keep) / window > 0.5) {
    warn(`compaction reserve ${reserve} + keep-recent ${keep} is ${Math.round(((reserve + keep) / window) * 100)}% of the window`);
  }

  const seen = new Set();
  for (const p of settings.packages ?? []) {
    if (seen.has(p)) warn(`duplicate package: ${p}`);
    seen.add(p);
  }
  try {
    if (env.lstat(settingsPath).isSymbolicLink()) lines.push("settings.json is a Nix link: change it in dotfiles, make switch, then restart pi");
  } catch { /* none */ }

  const auth = join(env.home, ".pi", "agent", "mcp-auth.json");
  if (env.exists(auth) && env.lstat(auth).mtimeMs > env.sessionStart) warn("MCP auth changed after this session started: restart pi to use it");

  return { lines, warnings };
}

export default function (pi: ExtensionAPI, override?) {
  let sessionStart = Date.now();
  let lastStatus, messages = [];
  const envFor = (ctx) => override ?? realEnv(ctx, sessionStart);

  const quick = (ctx) => {
    if (!ctx.hasUI) return;
    const { warnings } = diagnose(envFor(ctx), { full: false });
    if (warnings.length) ctx.ui.notify(`pi-doctor: ${warnings.join("; ")} (/doctor for more)`, "warning");
  };
  pi.on("session_start", async (_event, ctx) => { sessionStart = Date.now(); quick(ctx); });
  pi.on("model_select", async (_event, ctx) => quick(ctx));

  pi.registerCommand?.("doctor", {
    description: "Read-only check of tools, direnv, mise, model limits, packages and MCP auth",
    handler: async (_args, ctx) => {
      const { lines } = diagnose(envFor(ctx), { full: true });
      if (ctx.hasUI) ctx.ui.notify(["pi-doctor", ...lines].join("\n"), "info");
    },
  });

  pi.on("after_provider_response", async (event) => {
    if (event.status >= 400) lastStatus = event.status;
  });
  pi.on("agent_end", async (event) => {
    messages = event.messages ?? [];
  });
  pi.on("agent_settled", async (event, ctx) => {
    const last = [...messages].reverse().find((m) => m.role === "assistant");
    const status = lastStatus;
    lastStatus = undefined;
    messages = [];
    if (event.aborted || !ctx.hasUI || last?.stopReason !== "error") return;
    const { kind, next } = classifyProviderError(status, last.errorMessage);
    ctx.ui.notify(`pi-doctor: ${kind}${status ? ` (HTTP ${status})` : ""}. ${next}`, "warning");
  });
}
