import {
  List,
  Action,
  ActionPanel,
  showHUD,
  closeMainWindow,
  Icon,
  getApplications,
  Color,
  Keyboard,
  open,
} from "@raycast/api";
import { useCachedPromise } from "@raycast/utils";
import { useMemo } from "react";
import { activateMenuBarItem } from "./lib/status-menu-activator";
import { useMenuBarItems } from "./lib/use-menu-bar-items";
import type { MenuBarItem } from "./lib/types";

// Map bundleId → app icon path via Raycast's getApplications
function useAppIcons() {
  const { data: apps } = useCachedPromise(getApplications);
  return useMemo(() => {
    const map = new Map<string, string>();
    if (apps) {
      for (const app of apps) {
        if (app.bundleId) {
          map.set(app.bundleId, app.path);
        }
      }
    }
    return map;
  }, [apps]);
}

// Keep the rightmost item when an app exposes duplicate status items.
function deduplicateItems(items: MenuBarItem[]): MenuBarItem[] {
  const seen = new Map<string, MenuBarItem>();
  for (const item of items) {
    const key = `${item.title}::${item.bundleId ?? item.pid}`;
    const existing = seen.get(key);
    if (!existing || item.position[0] > existing.position[0]) {
      seen.set(key, item);
    }
  }
  return Array.from(seen.values()).sort(
    (a, b) => a.position[0] - b.position[0],
  );
}

// Trim whitespace and replace an empty title with the app name.
function displayTitle(item: MenuBarItem): string {
  const trimmed = item.title.trim();
  if (trimmed.length === 0) {
    return (
      item.processName ||
      (item.bundleId
        ? item.bundleId.split(".").pop()!.replace(/-/g, " ")
        : `PID ${item.pid}`)
    );
  }
  return trimmed;
}

// Get a subtitle showing the process name (when title differs)
function subtitle(item: MenuBarItem): string | undefined {
  const title = displayTitle(item);
  if (!item.processName) return undefined;
  if (title.toLowerCase() === item.processName.toLowerCase()) return undefined;
  return item.processName;
}

function searchKeywords(item: MenuBarItem): string[] {
  return [item.processName, item.bundleId ?? ""]
    .map((keyword) => keyword.trim())
    .filter(
      (keyword, index, keywords) =>
        keyword.length > 0 &&
        keyword.toLowerCase() !== item.title.toLowerCase() &&
        keywords.indexOf(keyword) === index,
    );
}

async function performClick(item: MenuBarItem, button: "left" | "right") {
  await closeMainWindow();
  // Let Raycast dismiss before the native menu or popover opens.
  await new Promise((r) => setTimeout(r, 150));
  try {
    await activateMenuBarItem(item, button);
  } catch {
    await showHUD(
      button === "left"
        ? "Could not open status item"
        : "Could not open status item context menu",
    );
  }
}

export default function SearchStatusMenu() {
  const { items, permitted, isLoading, error, revalidate } = useMenuBarItems();
  const appIcons = useAppIcons();

  // Handle accessibility permission denied
  if (!permitted) {
    return (
      <List>
        <List.EmptyView
          icon={{ source: Icon.Lock, tintColor: Color.Red }}
          title="Accessibility Permission Required"
          description={
            "Search Status Menu needs Accessibility access to read menu bar items.\n\n" +
            "Open System Settings → Privacy & Security → Accessibility → Enable Raycast"
          }
          actions={
            <ActionPanel>
              <Action
                title="Open Accessibility Settings"
                icon={Icon.Gear}
                onAction={async () => {
                  await open(
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
                  );
                }}
              />
              <Action
                title="Retry"
                icon={Icon.ArrowClockwise}
                shortcut={Keyboard.Shortcut.Common.Refresh}
                onAction={revalidate}
              />
            </ActionPanel>
          }
        />
      </List>
    );
  }

  // Handle errors
  if (error) {
    return (
      <List>
        <List.EmptyView
          icon={{ source: Icon.ExclamationMark, tintColor: Color.Red }}
          title="Failed to scan menu bar"
          description={error.message}
          actions={
            <ActionPanel>
              <Action
                title="Retry"
                icon={Icon.ArrowClockwise}
                onAction={revalidate}
              />
            </ActionPanel>
          }
        />
      </List>
    );
  }

  return (
    <List
      isLoading={isLoading}
      searchBarPlaceholder="Search status menu items..."
    >
      <List.EmptyView
        title={
          isLoading ? "Checking menu bar items…" : "No matching menu items"
        }
        actions={
          <ActionPanel>
            <Action
              title="Refresh"
              icon={Icon.ArrowClockwise}
              shortcut={Keyboard.Shortcut.Common.Refresh}
              onAction={revalidate}
            />
          </ActionPanel>
        }
      />
      {deduplicateItems(items).map((item) => {
        const id = `${item.pid}:${item.menuBarIndex}`;
        const title = displayTitle(item);
        const appPath = item.bundleId ? appIcons.get(item.bundleId) : undefined;

        return (
          <List.Item
            key={id}
            id={id}
            title={title}
            subtitle={subtitle(item)}
            keywords={searchKeywords(item)}
            icon={
              appPath
                ? { fileIcon: appPath }
                : { source: Icon.CircleFilled, tintColor: Color.SecondaryText }
            }
            accessories={[
              {
                text: item.processName || undefined,
                tooltip: item.bundleId ?? undefined,
              },
            ]}
            actions={
              <ActionPanel>
                <Action
                  title="Open Menu (Left Click)"
                  icon={Icon.Mouse}
                  onAction={() => performClick(item, "left")}
                />
                <Action
                  title="Open Context Menu (Right Click)"
                  icon={Icon.List}
                  shortcut={{ modifiers: ["cmd"], key: "return" }}
                  onAction={() => performClick(item, "right")}
                />
                <Action
                  title="Refresh"
                  icon={Icon.ArrowClockwise}
                  shortcut={Keyboard.Shortcut.Common.Refresh}
                  onAction={revalidate}
                />
              </ActionPanel>
            }
          />
        );
      })}
    </List>
  );
}
