/// One run of the job: files go to storage, and what no one has any more is
/// deleted there. The database picks, locks and lets go (see
/// 20270208090000_file_store.sql); this only carries. Kept apart from
/// index.ts so it can be tried without a database or a bucket.

export type Rpc = (
  name: string,
  params?: Record<string, unknown>,
) => Promise<unknown>;

export type Next = { id: string; put: string; get: string } & ({
  /// Its contents, base64.
  body: string;
} | {
  /// Where they are now: it moves from another place.
  from: string;
});

/// Why storage didn't take or give a file, in a word the app knows.
export class Trouble extends Error {}

const troubleOf = (status: number) =>
  new Trouble(
    status === 401 || status === 403
      ? "refused"
      : status === 404
      ? "no_bucket"
      : "unreachable",
  );

export function bytesOf(base64: string): Uint8Array<ArrayBuffer> {
  const raw = atob(base64);
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out;
}

export async function sumOf(data: ArrayBuffer): Promise<string> {
  const sum = await crypto.subtle.digest("SHA-256", data);
  return Array.from(
    new Uint8Array(sum),
    (b) => b.toString(16).padStart(2, "0"),
  ).join("");
}

async function ask(
  send: typeof fetch,
  link: string,
  init: RequestInit,
): Promise<Response> {
  try {
    return await send(link, {
      ...init,
      redirect: "error",
      signal: AbortSignal.timeout(60000),
    });
  } catch {
    // Its message may hold the link: never passed on.
    throw new Trouble("unreachable");
  }
}

async function read(send: typeof fetch, link: string): Promise<ArrayBuffer> {
  const got = await ask(send, link, { method: "GET" });
  if (!got.ok) {
    await got.body?.cancel();
    throw troubleOf(got.status);
  }
  try {
    return await got.arrayBuffer();
  } catch {
    throw new Trouble("unreachable");
  }
}

/// Takes files out until there are none, [most] have gone, or [until] (a
/// time in ms) has passed. The first trouble with storage ends the run.
export async function run(
  rpc: Rpc,
  send: typeof fetch,
  { most = 20, until = Date.now() + 25000 } = {},
): Promise<{ stored: number; deleted: number; problem: string | null }> {
  let stored = 0;
  let deleted = 0;
  let problem: string | null = null;
  try {
    for (let i = 0; i < most && Date.now() < until; i++) {
      const next = (await rpc("file_store_next")) as Next | null;
      if (!next) break;
      const put = await ask(send, next.put, {
        method: "PUT",
        headers: { "Content-Type": "application/octet-stream" },
        body: "from" in next
          ? await read(send, next.from)
          : bytesOf(next.body),
      });
      await put.body?.cancel();
      if (!put.ok) throw troubleOf(put.status);
      // Read back: the database keeps its copy unless this is whole.
      const back = await read(send, next.get);
      const done = await rpc("file_store_done", {
        p_id: next.id,
        p_sum: await sumOf(back),
      });
      if (done === true) stored++;
    }
    const gone = (await rpc("file_store_gone")) as {
      id: string;
      delete: string | null;
    }[];
    const ids: string[] = [];
    try {
      for (const g of gone) {
        if (!g.delete) throw new Trouble("not_set_up");
        const reply = await ask(send, g.delete, { method: "DELETE" });
        await reply.body?.cancel();
        // Not there (404) is as good as deleted.
        if (!reply.ok && reply.status !== 404) throw troubleOf(reply.status);
        ids.push(g.id);
      }
    } finally {
      if (ids.length > 0) await rpc("file_store_erased", { p_ids: ids });
      deleted = ids.length;
    }
  } catch (e) {
    problem = e instanceof Trouble
      ? e.message
      : e instanceof Error && e.message.includes("files_away")
      ? "not_set_up"
      : "failed";
  }
  await rpc("file_store_report", { p_problem: problem });
  return { stored, deleted, problem };
}
