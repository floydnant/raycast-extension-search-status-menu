import { execFile } from "child_process";
import { promisify } from "util";
import path from "path";
import { environment } from "@raycast/api";
import type { MenuBarItem } from "./types";

const execFileAsync = promisify(execFile);

function getHelperPath(): string {
  return path.join(environment.assetsPath, "status-menu-helper");
}

export async function activateMenuBarItem(
  item: MenuBarItem,
  button: "left" | "right" = "left",
): Promise<void> {
  const helperPath = getHelperPath();

  await execFileAsync(
    helperPath,
    [
      "activate",
      String(item.pid),
      String(item.menuBarIndex),
      button,
      item.title,
      item.bundleId ?? "",
      String(item.isOnlyItem),
      item.identifier ?? "",
    ],
    { timeout: 5000 },
  );
}
