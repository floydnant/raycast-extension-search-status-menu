import assert from "node:assert/strict";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { scanMenuBarItems } from "../dist/lib/status-menu-scanner.js";

async function helper(t, script) {
  const dir = await mkdtemp(join(tmpdir(), "status-menu-test-"));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const file = join(dir, "helper");
  await writeFile(file, "#!/bin/sh\nset -eu\n" + script);
  return file;
}

test("reads split and consecutive batches, passing previous owners as hints", async (t) => {
  const file = await helper(
    t,
    `
    test "$*" = "scan --stream com.example.previous"
    printf '{"permitted":true,"items":'
    sleep 0.02
    echo '[{"title":"Updated"}]}'
    echo '{"permitted":true,"items":[{"title":"New"}]}'
  `,
  );
  const batches = [];
  await scanMenuBarItems(
    file,
    ["com.example.previous"],
    new AbortController().signal,
    (batch) => batches.push(batch),
  );
  assert.deepEqual(
    batches.map((b) => b.items[0].title),
    ["Updated", "New"],
  );
});

test("can cancel on the first result before the other apps finish", async (t) => {
  const file = await helper(
    t,
    `
    echo '{"permitted":true,"items":[{"title":"First"}]}'
    echo '{"permitted":true,"items":[{"title":"Late"}]}'
    exec sleep 15
  `,
  );
  const controller = new AbortController();
  const titles = [];
  await assert.rejects(
    scanMenuBarItems(file, [], controller.signal, (batch) => {
      titles.push(batch.items[0].title);
      controller.abort();
    }),
    { name: "AbortError" },
  );
  assert.deepEqual(titles, ["First"]);
});

test("reports missing Accessibility permission", async (t) => {
  const file = await helper(t, `echo '{"permitted":false,"items":[]}'`);
  const batches = [];
  await scanMenuBarItems(file, [], new AbortController().signal, (batch) =>
    batches.push(batch),
  );
  assert.deepEqual(batches, [{ permitted: false, items: [] }]);
});

test("delivers earlier items even if the helper later fails", async (t) => {
  const file = await helper(
    t,
    `
    echo '{"permitted":true,"items":[{"title":"Live"}]}'
    echo 'scan failed' >&2
    exit 1
  `,
  );
  const batches = [];
  await assert.rejects(
    scanMenuBarItems(file, [], new AbortController().signal, (batch) =>
      batches.push(batch),
    ),
    /scan failed/,
  );
  assert.equal(batches[0].items[0].title, "Live");
});
