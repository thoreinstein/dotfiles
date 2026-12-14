import { spawn } from "node:child_process";
import { userInfo } from "node:os";

// Type annotations only, so `node --test` can run this file by stripping them.

export type Session = { name: string; slot: string | null; lastAttached: number };

// @slot is tslot's number (alt-<n>); empty when the session has none.
export const FORMAT = "#{session_last_attached}\t#{@slot}\t#S";

// -u: Raycast sets no locale, and without UTF-8 tmux prints FORMAT's tabs as "_".
export const LIST_ARGS = ["-u", "list-sessions", "-F", FORMAT];

// One session per line of `tmux list-sessions -F FORMAT`, most recently attached first.
export function parseSessions(output: string): Session[] {
  return output
    .split("\n")
    .filter((line) => line !== "")
    .map((line) => {
      const [attached, slot, ...name] = line.split("\t");
      return { name: name.join("\t"), slot: slot || null, lastAttached: Number(attached) };
    })
    .sort((a, b) => b.lastAttached - a.lastAttached);
}

// Raycast's PATH has no nix profile, so call binaries by absolute path.
export function bin(name: "tmux" | "tslot"): string {
  return `/etc/profiles/per-user/${userInfo().username}/bin/${name}`;
}

// PATH for tslot: it calls aerospace, which lives in the system profile. Same as AeroSpace's
// own exec.env-vars.PATH in modules/darwin/aerospace.nix.
export function toolPath(): string {
  return `/etc/profiles/per-user/${userInfo().username}/bin:/run/current-system/sw/bin:/usr/bin:/bin`;
}

// Start a command that keeps running after Raycast unloads this extension.
export function launch(file: string, args: string[], env: NodeJS.ProcessEnv): void {
  spawn(file, args, { env, detached: true, stdio: "ignore" }).unref();
}
