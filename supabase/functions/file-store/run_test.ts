function assertEquals(actual: unknown, expected: unknown) {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e) throw new Error(`Expected ${e}, got ${a}`);
}
import { type Next, run, sumOf } from "./run.ts";

/// A stand-in bucket and database.
function office(files: string[], opts: {
  put?: number;
  spoil?: boolean;
  down?: boolean;
  gone?: { id: string; delete: string | null }[];
  del?: (link: string) => number;
  away?: boolean;
  move?: boolean;
} = {}) {
  const bucket = new Map<string, Uint8Array<ArrayBuffer>>();
  const calls: [string, Record<string, unknown>][] = [];
  const waiting = [...files];
  const rpc = async (name: string, params: Record<string, unknown> = {}) => {
    calls.push([name, params]);
    if (name === "file_store_next") {
      if (opts.away) throw new Error("file_store_next: files_away");
      const f = waiting.shift();
      if (f === undefined) return null;
      const links = { put: `https://b/${f}?put`, get: `https://b/${f}?get` };
      const next: Next = opts.move
        ? { id: f, ...links, from: `https://old/${f}?get` }
        : { id: f, ...links, body: btoa(f.repeat(3)) };
      return next;
    }
    if (name === "file_store_done") {
      const whole = new TextEncoder().encode(`${params.p_id}`.repeat(3));
      return params.p_sum === await sumOf(whole.buffer);
    }
    if (name === "file_store_gone") return opts.gone ?? [];
    return null;
  };
  const send = (async (link: string, init: RequestInit) => {
    if (opts.down) throw new TypeError(`no route to ${link}`);
    const [at, what] = link.split("?");
    if (init.method === "PUT") {
      if (opts.put) return new Response("<Error/>", { status: opts.put });
      bucket.set(at, new Uint8Array(init.body as ArrayBuffer));
      return new Response(null, { status: 200 });
    }
    if (init.method === "DELETE") {
      return new Response(null, { status: opts.del?.(link) ?? 204 });
    }
    assertEquals(what, "get");
    const data = bucket.get(at)!;
    return new Response(opts.spoil ? data.slice(1) : data);
  }) as unknown as typeof fetch;
  return { bucket, calls, rpc, send };
}

Deno.test("files go, are read back, and it says all is well", async () => {
  const o = office(["a", "b"]);
  assertEquals(await run(o.rpc, o.send), {
    stored: 2,
    deleted: 0,
    problem: null,
  });
  assertEquals(new TextDecoder().decode(o.bucket.get("https://b/a")), "aaa");
  assertEquals(o.calls.at(-1), ["file_store_report", { p_problem: null }]);
});

Deno.test("one that moves is read from its old place", async () => {
  const o = office(["a"], { move: true });
  o.bucket.set("https://old/a", new TextEncoder().encode("aaa"));
  assertEquals((await run(o.rpc, o.send)).stored, 1);
  assertEquals(new TextDecoder().decode(o.bucket.get("https://b/a")), "aaa");
  assertEquals(o.bucket.has("https://old/a"), true);
});

Deno.test("one that comes back changed isn't counted; the rest still go", async () => {
  const o = office(["a", "b"], { spoil: true });
  assertEquals((await run(o.rpc, o.send)).stored, 0);
  assertEquals(o.calls.filter(([n]) => n === "file_store_done").length, 2);
});

Deno.test("trouble with storage ends the run, in a word and without the link", async () => {
  for (
    const [opts, word] of [
      [{ put: 403 }, "refused"],
      [{ put: 404 }, "no_bucket"],
      [{ put: 503 }, "unreachable"],
      [{ down: true }, "unreachable"],
      [{ away: true }, "not_set_up"],
    ] as const
  ) {
    const o = office(["a", "b"], opts);
    assertEquals((await run(o.rpc, o.send)).problem, word);
    assertEquals(o.calls.filter(([n]) => n === "file_store_next").length, 1);
    assertEquals(o.calls.some(([n]) => n === "file_store_done"), false);
    assertEquals(o.calls.at(-1), ["file_store_report", { p_problem: word }]);
  }
});

Deno.test("deletes what no one has; only what went is crossed off", async () => {
  const gone = ["x", "y", "z"].map((id) => ({ id, delete: `https://b/${id}?d` }));
  const o = office([], {
    gone,
    del: (l) => l.includes("/x") ? 204 : l.includes("/y") ? 404 : 500,
  });
  assertEquals(await run(o.rpc, o.send), {
    stored: 0,
    deleted: 2,
    problem: "unreachable",
  });
  assertEquals(o.calls.find(([n]) => n === "file_store_erased")?.[1], {
    p_ids: ["x", "y"],
  });
});

Deno.test("stops at its limits", async () => {
  const o = office(["a", "b", "c"]);
  assertEquals((await run(o.rpc, o.send, { most: 2 })).stored, 2);
  assertEquals((await run(o.rpc, o.send, { until: 0 })).stored, 0);
});
