import { Cache, environment, showToast, Toast } from "@raycast/api";
import path from "path";
import { useEffect, useState } from "react";
import { scanMenuBarItems } from "./status-menu-scanner";
import type { ScanResult } from "./types";

const cache = new Cache();
const ownersKey = "status-menu-owners";
const helperPath = path.join(environment.assetsPath, "status-menu-helper");

interface ScanState extends ScanResult {
  isLoading: boolean;
  error?: Error;
}

const initialState: ScanState = { permitted: true, items: [], isLoading: true };

export function useMenuBarItems() {
  const [state, setState] = useState(initialState);
  const [revision, setRevision] = useState(0);

  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    setState(initialState);

    // Prioritize previous owners without showing any of their old menu items.
    const preferred = cache.get(ownersKey)?.split("\n").filter(Boolean) ?? [];
    const owners = new Set<string>();
    let result: ScanResult = initialState;
    let pending: NodeJS.Timeout | undefined;
    let finished = false;

    function onBatch(batch: ScanResult) {
      if (signal.aborted) return;
      for (const item of batch.items) {
        if (item.bundleId) owners.add(item.bundleId);
      }
      const first = result.items.length === 0;
      result = {
        permitted: batch.permitted,
        items: [...result.items, ...batch.items],
      };
      // Show the first app immediately, then group bursts of replies into fewer renders.
      if (first) {
        setState({ ...result, isLoading: true });
      } else if (!pending) {
        pending = setTimeout(() => {
          pending = undefined;
          setState({ ...result, isLoading: true });
        }, 32);
      }
    }

    async function scan() {
      try {
        await scanMenuBarItems(helperPath, preferred, signal, onBatch);
        if (signal.aborted) return;
        if (result.permitted) cache.set(ownersKey, [...owners].join("\n"));
        setState({ ...result, isLoading: false });
      } catch (cause) {
        if (signal.aborted) return;
        const error = cause instanceof Error ? cause : new Error(String(cause));
        if (result.items.length) {
          setState({ ...result, isLoading: false });
          void showToast({
            style: Toast.Style.Failure,
            title: "Menu scan incomplete",
            message: error.message,
          });
        } else {
          setState({ ...result, isLoading: false, error });
        }
      } finally {
        finished = true;
        clearTimeout(pending);
      }
    }

    void scan();
    return () => {
      controller.abort();
      clearTimeout(pending);
      // If the user opened an item early, keep hints for apps still in flight.
      if (!finished && owners.size) {
        cache.set(
          ownersKey,
          [...new Set([...owners, ...preferred])].join("\n"),
        );
      }
    };
  }, [revision]);

  return { ...state, revalidate: () => setRevision((value) => value + 1) };
}
