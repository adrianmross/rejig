import { Action, ActionPanel, Icon, List, Toast, closeMainWindow, confirmAlert, showHUD, showToast } from "@raycast/api";
import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { useEffect, useState } from "react";

/** One entry of `rejig items`. */
type Item = {
  kind: "notice" | "window" | "command";
  title: string;
  subtitle: string;
  command: string;
  app?: string;
  keys?: string;
  confirm?: boolean;
};

// Raycast has no shell's PATH: where Homebrew and `make install` put it
const bin =
  ["/opt/homebrew/bin/rejig", "/usr/local/bin/rejig", `${homedir()}/.local/bin/rejig`].find((p) => existsSync(p)) ??
  "rejig";

function rejig(command: string): Promise<string> {
  return new Promise((resolve, reject) =>
    execFile(bin, [command], { timeout: 15_000, maxBuffer: 1 << 24 }, (error, out, why) =>
      error ? reject(new Error(why.trim() || error.message)) : resolve(out),
    ),
  );
}

async function run(item: Item) {
  if (item.confirm && !(await confirmAlert({ title: `${item.title}?` }))) return;
  await closeMainWindow(); // the command is about the window underneath
  try {
    await rejig(item.command);
  } catch (e) {
    await showHUD((e as Error).message);
  }
}

export default function Command() {
  const [items, setItems] = useState<Item[]>();

  useEffect(() => {
    rejig("items")
      .then((out) => setItems(JSON.parse(out)))
      .catch((e: Error) => {
        setItems([]);
        showToast({ style: Toast.Style.Failure, title: "Rejig did not answer", message: e.message });
      });
  }, []);

  const section = (title: string, kind: Item["kind"]) => (
    <List.Section title={title}>
      {items
        ?.filter((i) => i.kind === kind)
        .map((i) => (
          <List.Item
            key={i.command}
            title={i.title}
            subtitle={i.subtitle}
            icon={i.app ? { fileIcon: i.app } : Icon.AppWindow}
            // found by the app's name, and by the command as it is written
            keywords={`${i.subtitle} ${i.kind === "command" ? i.command : ""}`.split(/[\s·-]+/).filter(Boolean)}
            accessories={i.keys ? [{ text: i.keys }] : []}
            actions={
              <ActionPanel>
                <Action title={kind === "command" ? "Run" : "Go to Window"} icon={Icon.ArrowRight} onAction={() => run(i)} />
                <Action.CopyToClipboard title="Copy Command" content={`rejig "${i.command}"`} />
              </ActionPanel>
            }
          />
        ))}
    </List.Section>
  );

  return (
    <List isLoading={!items} searchBarPlaceholder="Go to a window or run a command">
      {section("Needs You", "notice")}
      {section("Windows", "window")}
      {section("Commands", "command")}
    </List>
  );
}
