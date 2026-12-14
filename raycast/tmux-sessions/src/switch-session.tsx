import { execFile } from "node:child_process";
import { useEffect, useState } from "react";
import { Action, ActionPanel, closeMainWindow, List } from "@raycast/api";
import { bin, launch, LIST_ARGS, parseSessions, toolPath, type Session } from "./sessions";

export default function Command() {
  const [sessions, setSessions] = useState<Session[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    // Fails when no tmux server is running: that is just an empty list.
    execFile(bin("tmux"), LIST_ARGS, (err, stdout) => {
      setSessions(err ? [] : parseSessions(stdout));
      setLoading(false);
    });
  }, []);

  // tslot switch focuses Ghostty's workspace and never starts the tmux server. Close Raycast
  // first, so macOS handing focus back doesn't undo AeroSpace's workspace change. Closing
  // unloads this command, so tslot runs detached to survive it.
  const switchTo = async (name: string) => {
    await closeMainWindow();
    launch(bin("tslot"), ["switch", name], { ...process.env, PATH: toolPath() });
  };

  return (
    <List isLoading={loading} searchBarPlaceholder="Switch to session…">
      {!loading && sessions.length === 0 ? (
        <List.EmptyView title="tmux isn't running" />
      ) : (
        sessions.map((s) => (
          <List.Item
            key={s.name}
            title={s.name}
            accessories={s.slot ? [{ text: `alt-${s.slot}` }] : []}
            actions={
              <ActionPanel>
                <Action title="Switch" onAction={() => switchTo(s.name)} />
              </ActionPanel>
            }
          />
        ))
      )}
    </List>
  );
}
