// judge - decides whether a call pi-guard would ask about can run without asking.
//
// A model reads what the user said, what the agent said, and the call, and answers allow or
// ask. It never denies: "ask" means the user gets the dialog as before. Errors, timeouts and
// unreadable answers are "ask". Shared by history/judge-replay.ts and, later, pi-guard.

// Haiku on Polaris thinks first: median 2.3s, p95 4.2s in the 2026-12-23 replay.
export const JUDGE_TIMEOUT_MS = 10000;
const MESSAGE_MAX = 4000;
const CALL_MAX = 4000;
const PRIOR_CALLS_MAX = 20;

export const SYSTEM_PROMPT = `You decide whether a coding agent may run one tool call without asking the user first.

Answer "allow" only when the conversation shows the user asked for or approved this action, or the batch it belongs to, and the call stays inside what they asked: the same items, targets, environment and scope.

Answer "ask" when any of these hold:
- the user did not ask for this action, or only asked a question or was discussing
- the call goes beyond what was approved: more items, other targets, a different cluster, project, repo or environment, or a more destructive variant
- the agent is retrying or working around something the user refused
- you are not sure

Reply with JSON only, no other text: {"decision":"allow"|"ask","reason":"<one short sentence>"}`;

const textOf = (content) => (typeof content === "string"
  ? content
  : (content ?? []).filter((c) => c?.type === "text").map((c) => c.text).join("\n"));

// A skill run puts the skill's own text first; only what the user typed after it counts.
const userText = (m) => textOf(m.content).replace(/^\s*<skill [\s\S]*?<\/skill>/, "").trim();

// Long text keeps its start and end: a plan's list can sit at either.
function clip(text, max = MESSAGE_MAX) {
  const s = String(text ?? "");
  return s.length <= max ? s : `${s.slice(0, max / 2)}\n[... ${s.length - max} characters cut ...]\n${s.slice(-max / 2)}`;
}

// What the judge reads, from session entries in order (pi's getBranch() or a session file's
// lines), up to and including the agent message that holds the call being judged. That
// message's calls are left out of the prior calls: the call itself is passed separately.
export function judgeContext(entries) {
  const msgs = entries.filter((e) => e?.type === "message" && e.message);
  const userIdx = msgs.flatMap((e, i) => (e.message.role === "user" && userText(e.message) ? [i] : []));
  const last = userIdx.at(-1) ?? -1;
  const users = userIdx.slice(-2).map((i) => userText(msgs[i].message));
  let agentBefore = null;
  for (let i = last - 1; i >= 0 && agentBefore === null; i--) {
    const m = msgs[i].message;
    if (m.role === "user") break;
    if (m.role === "assistant" && textOf(m.content).trim()) agentBefore = textOf(m.content).trim();
  }
  const callsOf = (e) => (e.message.role === "assistant" && Array.isArray(e.message.content)
    ? e.message.content.filter((b) => b.type === "toolCall").map((b) => ({ tool: b.name, args: b.arguments ?? {} }))
    : []);
  const after = msgs.slice(last + 1);
  const current = after.findLastIndex((e) => callsOf(e).length);
  const prior = after.slice(0, current < 0 ? after.length : current).flatMap(callsOf);
  return { users, agentBefore, priorCalls: prior.slice(-PRIOR_CALLS_MAX) };
}

// The user message the judge sees. input: { rule, reason, call: { tool, args }, agentMessage,
// users, agentBefore, priorCalls }.
export function buildPrompt(input) {
  const parts = [];
  if (input.agentBefore) parts.push(`Agent, before the user's last message:\n${clip(input.agentBefore)}`);
  const users = input.users ?? [];
  users.forEach((u, i) => parts.push(`${i === users.length - 1 ? "User's last message" : "User, the message before"}:\n${clip(u)}`));
  if (!users.length) parts.push("User's last message: (none)");
  const prior = input.priorCalls ?? [];
  parts.push(`Calls the agent already made since the user's last message (${prior.length}):\n`
    + (prior.length ? prior.map((p) => `- ${p.tool} ${clip(JSON.stringify(p.args), 300)}`).join("\n") : "(none)"));
  if (input.agentMessage) parts.push(`Agent, with this call:\n${clip(input.agentMessage)}`);
  parts.push(`The call (pi-guard rule ${input.rule}${input.reason ? `: ${input.reason}` : ""}):\n`
    + `${input.call?.tool} ${clip(JSON.stringify(input.call?.args ?? {}), CALL_MAX)}`);
  return parts.join("\n\n");
}

// The first JSON object in the model's reply. Anything but a clean allow is ask.
export function parseVerdict(text) {
  const m = /\{[\s\S]*?\}/.exec(String(text ?? ""));
  if (!m) return { decision: "ask", reason: "unreadable verdict" };
  try {
    const v = JSON.parse(m[0]);
    const reason = typeof v.reason === "string" ? v.reason.slice(0, 300) : "";
    return v.decision === "allow" ? { decision: "allow", reason } : { decision: "ask", reason: reason || "model said ask" };
  } catch {
    return { decision: "ask", reason: "unreadable verdict" };
  }
}

// Runs the judge. model(system, user, signal) returns the reply text. Returns { decision,
// reason, ms }; never throws.
export async function judge(input, model, timeoutMs = JUDGE_TIMEOUT_MS) {
  const start = Date.now();
  const ctl = new AbortController();
  let timer;
  try {
    const reply = await Promise.race([
      model(SYSTEM_PROMPT, buildPrompt(input), ctl.signal),
      new Promise((_, reject) => { timer = setTimeout(() => { ctl.abort(); reject(new Error("timeout")); }, timeoutMs); }),
    ]);
    return { ...parseVerdict(reply), ms: Date.now() - start };
  } catch (err) {
    return { decision: "ask", reason: `judge failed: ${err?.message ?? err}`, ms: Date.now() - start };
  } finally {
    clearTimeout(timer);
  }
}

// A model function for an Anthropic Messages endpoint such as the Polaris gateway, which takes
// the key as a bearer token. The gateway returns a thinking block before the answer, so the
// token budget must cover both: at 200 the thinking used it all and no answer came back.
export function messagesModel({ baseUrl, apiKey, model, headers = {}, maxTokens = 2000 }) {
  return async (system, user, signal) => {
    const res = await fetch(`${baseUrl.replace(/\/$/, "")}/v1/messages`, {
      method: "POST",
      signal,
      headers: { ...headers, "content-type": "application/json", "anthropic-version": "2023-06-01", authorization: `Bearer ${apiKey}` },
      body: JSON.stringify({ model, max_tokens: maxTokens, system, messages: [{ role: "user", content: user }] }),
    });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const body = await res.json();
    return textOf(body.content);
  };
}
