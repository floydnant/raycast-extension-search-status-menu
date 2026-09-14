import { execFile } from "child_process";
import { promisify } from "util";
import path from "path";
import { environment } from "@raycast/api";

const execFileAsync = promisify(execFile);

function getHelperPath(): string {
  return path.join(environment.assetsPath, "status-menu-helper");
}

export async function activateMenuBarItem(
  pid: number,
  menuBarIndex: number,
  title: string,
  button: "left" | "right" = "left",
): Promise<void> {
  const helperPath = getHelperPath();

  await execFileAsync(
    helperPath,
    ["activate", String(pid), String(menuBarIndex), button, title],
    { timeout: 5000 },
  );
}
