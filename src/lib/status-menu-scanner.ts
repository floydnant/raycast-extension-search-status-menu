import { spawn } from "child_process";
import { chmod } from "fs/promises";
import { createInterface } from "readline";
import type { ScanResult } from "./types";

export async function scanMenuBarItems(
  helperPath: string,
  preferredBundles: string[],
  signal: AbortSignal,
  onBatch: (batch: ScanResult) => void,
): Promise<void> {
  // Raycast can strip the helper's executable bit during a build.
  await chmod(helperPath, 0o755).catch(() => {});
  signal.throwIfAborted();

  return new Promise((resolve, reject) => {
    const child = spawn(helperPath, ["scan", "--stream", ...preferredBundles], {
      signal,
      timeout: 10_000,
    });
    let stderr = "";
    child.stderr.setEncoding("utf8").on("data", (chunk) => {
      stderr += chunk;
    });

    // A read can contain part of a line, or several apps at once.
    const lines = createInterface({ input: child.stdout });
    lines.on("line", (line) => {
      if (signal.aborted || child.killed) return;
      try {
        onBatch(JSON.parse(line) as ScanResult);
      } catch (error) {
        child.kill();
        reject(error);
      }
    });
    lines.on("error", reject);
    child.on("error", reject);
    child.on("close", (code, exitSignal) => {
      if (code === 0) {
        resolve();
      } else {
        reject(
          new Error(
            stderr.trim() || `Menu scan stopped (${exitSignal ?? code})`,
          ),
        );
      }
    });
  });
}
