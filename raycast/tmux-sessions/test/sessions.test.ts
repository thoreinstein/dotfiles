import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { existsSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { LIST_ARGS, parseSessions, toolPath } from "../src/sessions.ts";

test("sorts most recently attached first", () => {
  assert.deepEqual(parseSessions("100\t2\told\n300\t1\tnew\n").map((s) => s.name), ["new", "old"]);
});

test("blank slot becomes null", () => {
  assert.equal(parseSessions("1\t\thome\n")[0].slot, null);
});

test("parses names with spaces and brackets", () => {
  assert.deepEqual(parseSessions("5\t3\tdotfiles [dotfiles]\n"), [{ name: "dotfiles [dotfiles]", slot: "3", lastAttached: 5 }]);
});

test("empty output gives no sessions", () => {
  assert.deepEqual(parseSessions(""), []);
});

test("toolPath reaches aerospace in the system profile", () => {
  assert.ok(toolPath().split(":").includes("/run/current-system/sw/bin"));
});

test("LIST_ARGS keeps tab separators when the caller has no locale", () => {
  // Raycast runs extensions with no LANG; without -u tmux prints tabs as "_".
  const dir = mkdtempSync(join(tmpdir(), "tmux-"));
  const env = { PATH: process.env.PATH ?? "", SHELL: "/bin/sh", TMUX_TMPDIR: dir };
  const tmux = (...args: string[]) => execFileSync("tmux", ["-L", "test", "-f", "/dev/null", ...args], { env, encoding: "utf8" });
  tmux("new-session", "-d", "-s", "a b", "sleep 30");
  try {
    assert.deepEqual(parseSessions(tmux(...LIST_ARGS)).map((s) => s.name), ["a b"]);
  } finally {
    try { tmux("kill-server"); } catch { /* already gone */ }
  }
});

test("launch outlives the caller's process group", async () => {
  // Raycast kills the extension's process group when it unloads the command.
  const flag = join(mkdtempSync(join(tmpdir(), "launch-")), "ran");
  const mod = new URL("../src/sessions.ts", import.meta.url).href;
  const script = `import { launch } from ${JSON.stringify(mod)};
    launch("/bin/sh", ["-c", 'sleep 0.5; touch "$0"', ${JSON.stringify(flag)}], process.env);
    console.log("ready"); setInterval(() => {}, 1000);`;
  const caller = spawn(process.execPath, ["--input-type=module", "-e", script], { detached: true, stdio: ["ignore", "pipe", "inherit"] });
  await new Promise((resolve) => caller.stdout.once("data", resolve));
  process.kill(-caller.pid!, "SIGKILL");
  for (let i = 0; i < 20 && !existsSync(flag); i++) await sleep(100);
  assert.ok(existsSync(flag), "launched command was killed with its caller");
});
