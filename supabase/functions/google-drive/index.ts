// google-drive: the office's Google Drive, for the app. An admin connects
// the office Google account once (Settings › Google Drive); Google's key
// stays in the database vault and never reaches the app. Each request
// carries the person's own sign-in token, checked by the database, and
// only the folder an admin chose (the clients folder) and what's inside it
// can be seen.
//
// Needs the GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET secrets (an OAuth
// "Web application" client whose redirect URI is this function's
// /callback), set in the Supabase dashboard.
import {
  authUrl,
  cleanName,
  decodeUpload,
  donePage,
  driveIdFrom,
  exportAs,
  folderMime,
  guessDestination,
  isDriveId,
  riskyFileName,
  item,
  type Item,
  nameMatches,
  namesUnder,
  quoted,
  words,
} from "./drive.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const clientId = Deno.env.get("GOOGLE_CLIENT_ID") ?? "";
const clientSecret = Deno.env.get("GOOGLE_CLIENT_SECRET") ?? "";
const redirect = `${url}/functions/v1/google-drive/callback`;
const api = "https://www.googleapis.com/drive/v3";

/// A refusal the app shows in words of its own.
class Refusal extends Error {
  constructor(readonly code: string, readonly status = 400) {
    super(code);
  }
}

const passOn = new Set([
  "not_signed_in",
  "not_allowed",
  "no_access",
  "not_found",
  "too_many_files",
  "file_name_required",
  "bad_file",
  "no_visa_folder",
  "blocked_file_type",
]);

async function rpc(name: string, params: Record<string, unknown>) {
  const reply = await fetch(`${url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(params),
    signal: AbortSignal.timeout(20000),
  });
  const text = await reply.text();
  if (!reply.ok) {
    let code = "database_request_failed";
    try {
      const m = JSON.parse(text)?.message;
      if (typeof m === "string" && passOn.has(m)) code = m;
    } catch { /* not JSON */ }
    throw new Refusal(code, code === "not_signed_in" ? 401 : 403);
  }
  return text ? JSON.parse(text) : null;
}

type Account = {
  email?: string | null;
  refresh_token?: string | null;
  access_token?: string | null;
  access_expires?: string | null;
  root_id?: string | null;
  root_name?: string | null;
};

async function account(): Promise<Account> {
  return (await rpc("drive_account_get", {})) ?? {};
}

// The short-lived key, kept while this copy of the function runs.
let cached: { token: string; until: number } | null = null;

async function accessToken(acc: Account): Promise<string> {
  if (!acc.refresh_token) throw new Refusal("drive_not_connected");
  const now = Date.now();
  if (cached && cached.until > now + 60_000) return cached.token;
  const stored = acc.access_expires ? Date.parse(acc.access_expires) : 0;
  if (acc.access_token && stored > now + 60_000) {
    cached = { token: acc.access_token, until: stored };
    return acc.access_token;
  }
  const reply = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "refresh_token",
      refresh_token: acc.refresh_token,
      client_id: clientId,
      client_secret: clientSecret,
    }),
    signal: AbortSignal.timeout(15000),
  });
  const body = await reply.json().catch(() => ({}));
  if (!reply.ok || typeof body.access_token !== "string") {
    // Revoked or expired at Google: an admin connects again.
    if (body.error === "invalid_grant") throw new Refusal("drive_reconnect");
    throw new Refusal("drive_unreachable", 502);
  }
  const until = now + (Number(body.expires_in) || 3600) * 1000;
  cached = { token: body.access_token, until };
  await rpc("drive_account_save", {
    p: {
      access_token: body.access_token,
      access_expires: new Date(until).toISOString(),
    },
  });
  return body.access_token;
}

/// One Drive call. [init] as for fetch; JSON back unless [raw].
async function drive(
  acc: Account,
  path: string,
  init: RequestInit = {},
  raw = false,
  // deno-lint-ignore no-explicit-any
): Promise<any> {
  const token = await accessToken(acc);
  const reply = await fetch(path.startsWith("http") ? path : `${api}${path}`, {
    ...init,
    headers: { ...(init.headers ?? {}), Authorization: `Bearer ${token}` },
    signal: init.signal ?? AbortSignal.timeout(60000),
  });
  if (reply.status === 404) {
    await reply.body?.cancel();
    throw new Refusal("drive_missing", 404);
  }
  if (reply.status === 401) {
    cached = null;
    await reply.body?.cancel();
    throw new Refusal("drive_reconnect");
  }
  if (!reply.ok) {
    await reply.body?.cancel();
    throw new Refusal("drive_unreachable", 502);
  }
  return raw ? reply : reply.json();
}

const fileFields = "id,name,mimeType,size,modifiedTime,parents,trashed";

async function children(
  acc: Account,
  parent: string,
  onlyFolders = false,
): Promise<Item[]> {
  const out: Item[] = [];
  let page: string | undefined;
  do {
    const q = new URLSearchParams({
      q: `${quoted(parent)} in parents and trashed = false` +
        (onlyFolders ? ` and mimeType = ${quoted(folderMime)}` : ""),
      fields: `nextPageToken,files(${fileFields})`,
      orderBy: "folder,name_natural",
      pageSize: "500",
    });
    if (page) q.set("pageToken", page);
    const r = await drive(acc, `/files?${q}`);
    for (const f of r.files ?? []) out.push(item(f));
    page = r.nextPageToken;
  } while (page && out.length < 2000);
  return out;
}

// Where something sits under the clients folder: the names of the folders
// on the way ([] for the clients folder itself), or null when it's
// elsewhere in the Drive. Kept for 10 minutes.
const placed = new Map<string, { path: string[] | null; until: number }>();

async function pathUnderRoot(
  acc: Account,
  id: string,
): Promise<string[] | null> {
  const root = acc.root_id;
  if (!root) throw new Refusal("drive_no_root");
  const key = `${root}:${id}`;
  const kept = placed.get(key);
  if (kept && kept.until > Date.now()) return kept.path;
  let path: string[] | null = null;
  const names: string[] = [];
  let at = id;
  for (let depth = 0; depth < 12; depth++) {
    if (at === root) {
      path = names.reverse().slice(0, -1);
      break;
    }
    const f = await drive(
      acc,
      `/files/${encodeURIComponent(at)}?fields=id,name,parents,trashed`,
    );
    if (f.trashed) break;
    names.push(String(f.name ?? ""));
    const parent = (f.parents ?? [])[0];
    if (!parent) break;
    at = parent;
  }
  placed.set(key, { path, until: Date.now() + 10 * 60_000 });
  if (placed.size > 5000) placed.clear();
  return path;
}

async function requireInside(acc: Account, id: unknown): Promise<string> {
  if (!isDriveId(id)) throw new Refusal("bad_request");
  if (id === acc.root_id) return id;
  if ((await pathUnderRoot(acc, id)) === null) {
    throw new Refusal("not_allowed", 403);
  }
  return id;
}

/// The person, from the database. Without sees_all they only reach the
/// folders of the clients they're the contact for (folders).
type Who = {
  uid: number;
  admin: boolean;
  students: boolean;
  reports: boolean;
  sees_all: boolean;
  folders: string[];
};

/// The folders a file or folder sits in, from itself up to (not including)
/// the clients folder. Kept for 10 minutes.
const above = new Map<string, { ids: string[]; until: number }>();

async function ancestry(acc: Account, id: string): Promise<string[]> {
  const root = acc.root_id;
  if (!root) throw new Refusal("drive_no_root");
  const key = `${root}:${id}`;
  const kept = above.get(key);
  if (kept && kept.until > Date.now()) return kept.ids;
  const ids: string[] = [];
  let at = id;
  for (let depth = 0; depth < 12 && at !== root; depth++) {
    ids.push(at);
    const f = await drive(
      acc,
      `/files/${encodeURIComponent(at)}?fields=id,parents`,
    );
    const parent = (f.parents ?? [])[0];
    if (!parent) break;
    at = parent;
  }
  above.set(key, { ids, until: Date.now() + 10 * 60_000 });
  if (above.size > 5000) above.clear();
  return ids;
}

/// [id] inside the clients folder and, for someone who doesn't see every
/// client, inside one of their own clients' folders.
async function requireMine(acc: Account, me: Who, id: unknown): Promise<string> {
  const inside = await requireInside(acc, id);
  if (me.sees_all) return inside;
  if (inside === acc.root_id) throw new Refusal("no_access", 403);
  const mine = new Set(me.folders ?? []);
  if (!(await ancestry(acc, inside)).some((a) => mine.has(a))) {
    throw new Refusal("no_access", 403);
  }
  return inside;
}

function requireSafeName(name: string) {
  if (riskyFileName(name)) throw new Refusal("blocked_file_type");
}

async function who(token: string): Promise<Who> {
  return await rpc("drive_who", { p_token: token });
}

async function destinations(acc: Account): Promise<Item[]> {
  if (!acc.root_id) throw new Refusal("drive_no_root");
  return await children(acc, acc.root_id, true);
}

/// Folders named like [name] directly inside a destination folder.
async function matches(acc: Account, name: string, dests: Item[]) {
  const first = words(name).sort((a, b) => b.length - a.length)[0];
  if (!first || dests.length === 0) return [];
  const byId = new Map(dests.map((d) => [d.id, d]));
  const q = new URLSearchParams({
    q: `name contains ${quoted(first)} and mimeType = ${
      quoted(folderMime)
    } and trashed = false`,
    fields: "files(id,name,mimeType,parents)",
    pageSize: "200",
  });
  const r = await drive(acc, `/files?${q}`);
  const out: { id: string; name: string; destination: string }[] = [];
  for (const f of r.files ?? []) {
    const parent = (f.parents ?? [])[0];
    const dest = byId.get(parent);
    if (dest && nameMatches(String(f.name ?? ""), name)) {
      out.push({ id: f.id, name: f.name, destination: dest.name });
    }
  }
  return out.slice(0, 20);
}

type Student = {
  rec: string;
  name: string;
  department: string;
  folder_id: string | null;
  folder_name: string | null;
  destination: string | null;
  /// From drive_task_students: false when the person may not see this
  /// client (no folder is looked up for them).
  allowed?: boolean;
};

async function link(
  token: string,
  rec: string,
  folder: { id: string; name: string; destination: string } | null,
) {
  await rpc("drive_student_link", {
    p_token: token,
    p_rec: rec,
    p_folder: folder?.id ?? null,
    p_name: folder?.name ?? "",
    p_destination: folder?.destination ?? "",
  });
}

/// [link], but someone who doesn't open Student tracker (attaching to a
/// task) only finds the folder: it's linked when someone who does opens it.
async function linkIfAllowed(
  token: string,
  rec: string,
  folder: { id: string; name: string; destination: string } | null,
) {
  try {
    await link(token, rec, folder);
  } catch (e) {
    if (!(e instanceof Refusal) || e.code !== "no_access") throw e;
  }
}

/// A client's folder: the linked one if it's still there, else the one
/// folder named like them (then linked), else what could be theirs.
async function clientFolder(acc: Account, token: string, s: Student) {
  if (s.folder_id) {
    try {
      const f = await drive(
        acc,
        `/files/${encodeURIComponent(s.folder_id)}?fields=${fileFields}`,
      );
      if (!f.trashed && (await pathUnderRoot(acc, s.folder_id)) !== null) {
        return {
          folder: {
            id: s.folder_id,
            name: String(f.name ?? s.folder_name ?? ""),
            destination: s.destination ?? "",
          },
          matches: [],
          destinations: [] as Item[],
        };
      }
    } catch (e) {
      if (!(e instanceof Refusal) || e.code !== "drive_missing") throw e;
    }
    await linkIfAllowed(token, s.rec, null); // moved out, deleted or binned
  }
  const dests = await destinations(acc);
  // A folder already linked to another client is never offered for this
  // one, even when it's named the same (two clients can share a name).
  const named = await matches(acc, s.name, dests);
  const taken = new Set<string>(
    named.length === 0 ? [] : await rpc("drive_folders_taken", {
      p_ids: named.map((m) => m.id),
      p_rec: s.rec,
    }) ?? [],
  );
  const found = named.filter((m) => !taken.has(m.id));
  if (found.length === 1) {
    await linkIfAllowed(token, s.rec, found[0]);
    return { folder: found[0], matches: [], destinations: dests };
  }
  return { folder: null, matches: found, destinations: dests };
}

async function upload(
  acc: Account,
  parent: string,
  name: string,
  mime: string,
  bytes: Uint8Array<ArrayBuffer>,
): Promise<Item> {
  const start = await drive(
    acc,
    `https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&fields=${fileFields}`,
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json; charset=UTF-8",
        "X-Upload-Content-Type": mime,
        "X-Upload-Content-Length": String(bytes.length),
      },
      body: JSON.stringify({ name, parents: [parent] }),
    },
    true,
  ) as Response;
  const location = start.headers.get("Location");
  await start.body?.cancel();
  if (!location) throw new Refusal("drive_unreachable", 502);
  const done = await drive(acc, location, {
    method: "PUT",
    headers: { "Content-Type": mime },
    body: bytes,
    signal: AbortSignal.timeout(120000),
  });
  return item(done);
}

async function download(acc: Account, id: string): Promise<Response> {
  const f = await drive(
    acc,
    `/files/${encodeURIComponent(id)}?fields=id,name,mimeType,trashed`,
  );
  if (f.trashed) throw new Refusal("drive_missing", 404);
  const as = exportAs(String(f.mimeType ?? ""));
  if (String(f.mimeType) === folderMime) throw new Refusal("bad_request");
  const r = await drive(
    acc,
    as
      ? `/files/${encodeURIComponent(id)}/export?mimeType=${
        encodeURIComponent(as)
      }`
      : `/files/${encodeURIComponent(id)}?alt=media`,
    {},
    true,
  ) as Response;
  const name = as ? `${f.name}.pdf` : String(f.name ?? "file");
  return new Response(r.body, {
    headers: {
      ...cors,
      "Content-Type": "application/octet-stream",
      "X-File-Name": encodeURIComponent(name),
      "X-File-Mime": as ?? String(f.mimeType ?? "application/octet-stream"),
      "Access-Control-Expose-Headers": "X-File-Name, X-File-Mime",
    },
  });
}

async function taskFolder(acc: Account, token: string, report: unknown) {
  if (typeof report !== "number") throw new Refusal("bad_request");
  const named: Student[] = await rpc("drive_task_students", {
    p_token: token,
    p_report: report,
  });
  // Only clients the person may see (or was given the task for by someone
  // who may): the others get no folder, not even one found by name.
  const allowed = named.filter((s) => s.allowed !== false);
  for (const s of allowed) {
    if (!s.folder_id) continue;
    const found = await clientFolder(acc, token, s);
    if (found.folder) return { student: s.name, folder: found.folder };
  }
  for (const s of allowed) {
    if (s.folder_id) continue;
    const found = await clientFolder(acc, token, s);
    if (found.folder) return { student: s.name, folder: found.folder };
  }
  return { student: named[0]?.name ?? null, folder: null };
}

/// Looks in a visa task's folder and lets the database tick (or untick)
/// its documents. A folder that's gone, or was moved out of the clients
/// folder, is noted on the task instead.
async function checkVisa(
  acc: Account,
  task: { id: number; folder_id: string },
): Promise<unknown> {
  let names: string[] = [];
  let error: string | null = null;
  try {
    if (!isDriveId(task.folder_id)) {
      error = "folder_missing";
    } else if (
      task.folder_id === acc.root_id ||
      (await pathUnderRoot(acc, task.folder_id)) === null
    ) {
      error = "folder_missing";
    } else if (
      !(await rpc("drive_visa_allowed", {
        p_report: task.id,
        p_folders: await ancestry(acc, task.folder_id),
      }))
    ) {
      // Not a folder of a client the people on the task may see: its file
      // names (and so the ticks) aren't theirs to learn.
      error = "no_access";
    } else {
      names = await namesUnder(task.folder_id, (id) => children(acc, id));
    }
  } catch (e) {
    if (!(e instanceof Refusal) || e.code !== "drive_missing") throw e;
    error = "folder_missing";
  }
  return await rpc("drive_visa_apply", {
    p_report: task.id,
    p_names: names,
    p_error: error,
  });
}

/// The hourly check (called by the database's timer with its key): the
/// open visa tasks checked longest ago first, for up to 100 seconds.
async function visaJob(): Promise<Response> {
  const acc = await account();
  if (!acc.refresh_token || !acc.root_id) return json({ skipped: true });
  const due: { id: number; folder_id: string }[] = await rpc(
    "drive_visa_due",
    { p_limit: 200 },
  );
  const start = Date.now();
  let checked = 0;
  let failed = 0;
  for (const t of due) {
    if (Date.now() - start > 100_000) break;
    try {
      await checkVisa(acc, t);
      checked++;
    } catch (e) {
      failed++;
      const code = e instanceof Refusal ? e.code : "";
      // Drive itself is unreachable or disconnected: try again next hour.
      if (["drive_reconnect", "drive_not_connected", "drive_unreachable"].includes(code)) {
        break;
      }
      console.error("visa check", t.id, e instanceof Error ? e.message : e);
    }
  }
  return json({ checked, failed, left: due.length - checked - failed });
}

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

function html(body: string, status = 200): Response {
  return new Response(body, {
    status,
    headers: { "Content-Type": "text/html; charset=utf-8" },
  });
}

async function callback(req: Request): Promise<Response> {
  const q = new URL(req.url).searchParams;
  if (q.get("error")) {
    return html(donePage(false, "Google was asked not to connect. Try again from the app."));
  }
  const uid = await rpc("drive_state_take", { p_state: q.get("state") ?? "" });
  if (!uid) {
    return html(
      donePage(false, "This link has expired. Start again from the app."),
      400,
    );
  }
  const reply = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "authorization_code",
      code: q.get("code") ?? "",
      redirect_uri: redirect,
      client_id: clientId,
      client_secret: clientSecret,
    }),
    signal: AbortSignal.timeout(15000),
  });
  const body = await reply.json().catch(() => ({}));
  if (!reply.ok || typeof body.refresh_token !== "string") {
    return html(
      donePage(false, "Google didn't give access. Start again from the app."),
      400,
    );
  }
  const scopes = String(body.scope ?? "").split(" ");
  if (!scopes.includes("https://www.googleapis.com/auth/drive")) {
    return html(
      donePage(
        false,
        "Drive access was unticked on Google's page. Start again and leave it ticked.",
      ),
      400,
    );
  }
  const about = await fetch(`${api}/about?fields=user(emailAddress)`, {
    headers: { Authorization: `Bearer ${body.access_token}` },
  }).then((r) => r.json()).catch(() => ({}));
  const email = String(about?.user?.emailAddress ?? "");
  const before = await account();
  if (before.email && before.email !== email) {
    // Another Google account: folders and links from the last one go.
    await rpc("drive_account_save", {
      p: { refresh_token: null, root_id: null, root_name: null },
    });
  }
  cached = null;
  await rpc("drive_account_save", {
    p: {
      refresh_token: body.refresh_token,
      access_token: body.access_token,
      access_expires: new Date(
        Date.now() + (Number(body.expires_in) || 3600) * 1000,
      ).toISOString(),
      email,
      connected_by: uid,
      connected_at: new Date().toISOString(),
    },
  });
  return html(
    donePage(true, `${email || "The account"} is connected. You can close this page and go back to S&A Hub.`),
  );
}

// deno-lint-ignore no-explicit-any
async function handle(body: any): Promise<Response> {
  const token = typeof body?.token === "string" ? body.token : "";
  if (!token) throw new Refusal("not_signed_in", 401);
  const me = await who(token);
  const acc = await account();
  const action = String(body.action ?? "");
  const adminOnly = new Set(["connect", "disconnect", "folders", "set_root"]);
  if (adminOnly.has(action) && !me.admin) throw new Refusal("not_allowed", 403);
  // Browsing the clients folder is for whoever opens Student tracker;
  // the whole of it (every client) only for those who see every client.
  const browsing = new Set(["destinations", "list", "upload", "download", "search"]);
  if (browsing.has(action) && !me.students) throw new Refusal("no_access", 403);
  const everyClient = new Set(["destinations"]);
  if (everyClient.has(action) && !me.sees_all) {
    throw new Refusal("no_access", 403);
  }

  switch (action) {
    case "status":
      return json({
        configured: clientId !== "" && clientSecret !== "",
        connected: !!acc.refresh_token,
        email: acc.email ?? null,
        root: acc.root_id ? { id: acc.root_id, name: acc.root_name ?? "" } : null,
        admin: me.admin,
      });

    case "connect": {
      if (!clientId || !clientSecret) throw new Refusal("drive_not_configured");
      const state = await rpc("drive_state_new", { p_token: token });
      return json({ url: authUrl(clientId, redirect, state) });
    }

    case "disconnect": {
      if (acc.refresh_token) {
        await fetch("https://oauth2.googleapis.com/revoke", {
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({ token: acc.refresh_token }),
        }).catch(() => {});
      }
      cached = null;
      placed.clear();
      await rpc("drive_account_save", {
        p: { refresh_token: null, email: null, root_id: null, root_name: null },
      });
      return json({ ok: true });
    }

    case "folders": {
      // Admins picking the clients folder: one level at a time.
      const parent = body.parent == null ? "root" : body.parent;
      if (parent !== "root" && !isDriveId(parent)) {
        throw new Refusal("bad_request");
      }
      const f = await drive(
        acc,
        `/files/${encodeURIComponent(parent)}?fields=id,name,parents`,
      );
      return json({
        folder: {
          id: f.id,
          name: parent === "root" ? "My Drive" : f.name,
          parent: (f.parents ?? [])[0] ?? null,
        },
        folders: await children(acc, parent, true),
      });
    }

    case "set_root": {
      if (!isDriveId(body.folder)) throw new Refusal("bad_request");
      const f = await drive(
        acc,
        `/files/${encodeURIComponent(body.folder)}?fields=id,name,mimeType`,
      );
      if (f.mimeType !== folderMime) throw new Refusal("bad_request");
      placed.clear();
      await rpc("drive_account_save", {
        p: { root_id: f.id, root_name: f.name },
      });
      return json({ root: { id: f.id, name: f.name } });
    }

    case "destinations":
      return json({ destinations: await destinations(acc) });

    case "student": {
      const s: Student = await rpc("drive_student", {
        p_token: token,
        p_rec: String(body.rec ?? ""),
      });
      const found = await clientFolder(acc, token, s);
      const guess = found.folder
        ? null
        : guessDestination(s.department, found.destinations);
      return json({
        student: { rec: s.rec, name: s.name, department: s.department },
        folder: found.folder,
        matches: found.matches,
        destinations: found.folder ? [] : found.destinations,
        guess: guess?.id ?? null,
        files: found.folder ? await children(acc, found.folder.id) : [],
      });
    }

    case "link": {
      const s: Student = await rpc("drive_student", {
        p_token: token,
        p_rec: String(body.rec ?? ""),
      });
      const id = await requireInside(acc, body.folder);
      const f = await drive(
        acc,
        `/files/${encodeURIComponent(id)}?fields=id,name,mimeType`,
      );
      if (f.mimeType !== folderMime || id === acc.root_id) {
        throw new Refusal("bad_request");
      }
      const path = (await pathUnderRoot(acc, id)) ?? [];
      // Someone who doesn't see every client links only a client's own
      // folder (one inside a destination), never a destination itself or
      // anything that would open other clients' folders to them. The
      // database also refuses a folder already linked to another client.
      // It must also be named like the client: an unlinked folder of
      // another client is not theirs to open.
      if (
        !me.sees_all &&
        (path.length !== 1 || !nameMatches(String(f.name ?? ""), s.name))
      ) {
        throw new Refusal("no_access", 403);
      }
      const folder = { id, name: f.name, destination: path[0] ?? "" };
      await link(token, s.rec, folder);
      return json({ folder, files: await children(acc, id) });
    }

    case "unlink": {
      const s: Student = await rpc("drive_student", {
        p_token: token,
        p_rec: String(body.rec ?? ""),
      });
      await link(token, s.rec, null);
      return json({ ok: true });
    }

    case "create": {
      const s: Student = await rpc("drive_student", {
        p_token: token,
        p_rec: String(body.rec ?? ""),
      });
      const dests = await destinations(acc);
      const dest = dests.find((d) => d.id === body.destination);
      if (!dest) throw new Refusal("bad_request");
      const name = cleanName(body.name ?? s.name);
      if (!name) throw new Refusal("file_name_required");
      const existing = (await matches(acc, s.name, [dest]))[0];
      const made = existing ?? item(
        await drive(acc, `/files?fields=${fileFields}`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            name,
            mimeType: folderMime,
            parents: [dest.id],
          }),
        }),
      );
      const folder = { id: made.id, name: made.name, destination: dest.name };
      await link(token, s.rec, folder);
      return json({
        folder,
        files: existing ? await children(acc, made.id) : [],
      });
    }

    case "list": {
      const id = await requireMine(acc, me, body.folder);
      return json({
        path: id === acc.root_id ? [] : (await pathUnderRoot(acc, id)) ?? [],
        files: await children(acc, id),
      });
    }

    case "upload": {
      const parent = await requireMine(acc, me, body.folder);
      const name = cleanName(body.name);
      if (!name) throw new Refusal("file_name_required");
      requireSafeName(name);
      const bytes = decodeUpload(body.data);
      if (!bytes) throw new Refusal("file_too_big");
      const mime = cleanName(body.mime) || "application/octet-stream";
      return json({ file: await upload(acc, parent, name, mime, bytes) });
    }

    case "download": {
      const id = await requireMine(acc, me, body.file);
      return await download(acc, id);
    }

    case "search": {
      const text = cleanName(body.query).slice(0, 80);
      if (text.length < 2) return json({ files: [] });
      if (!acc.root_id) throw new Refusal("drive_no_root");
      const q = new URLSearchParams({
        q: `name contains ${quoted(text)} and trashed = false`,
        fields: `files(${fileFields})`,
        orderBy: "modifiedTime desc",
        pageSize: "100",
      });
      const r = await drive(acc, `/files?${q}`);
      const out: (Item & { path: string[] })[] = [];
      // Someone who doesn't see every client finds only what's in their
      // own clients' folders.
      const mine = new Set(me.folders ?? []);
      for (const f of r.files ?? []) {
        if (out.length >= 30) break;
        const path = await pathUnderRoot(acc, f.id);
        if (path === null) continue;
        if (!me.sees_all &&
          !(await ancestry(acc, f.id)).some((a) => mine.has(a))) continue;
        out.push({ ...item(f), path });
      }
      return json({ files: out });
    }

    case "task_folder":
      return json(await taskFolder(acc, token, body.report));

    case "visa_folder": {
      // A folder chosen for a visa task (pasted link or picked): it must
      // be inside the clients folder.
      if (!me.reports) throw new Refusal("no_access", 403);
      const id = await requireMine(acc, me, driveIdFrom(body.folder));
      const f = await drive(
        acc,
        `/files/${encodeURIComponent(id)}?fields=id,name,mimeType,trashed`,
      );
      if (f.mimeType !== folderMime || f.trashed || id === acc.root_id) {
        throw new Refusal("bad_request");
      }
      const path = (await pathUnderRoot(acc, id)) ?? [];
      return json({
        folder: {
          id,
          name: String(f.name ?? ""),
          destination: path[0] ?? "",
          path: [acc.root_name ?? "", ...path, String(f.name ?? "")]
            .filter((p) => p !== ""),
        },
      });
    }

    case "visa_check": {
      if (!me.reports) throw new Refusal("no_access", 403);
      if (typeof body.report !== "number") throw new Refusal("bad_request");
      if (!acc.root_id) throw new Refusal("drive_no_root");
      const t = await rpc("drive_visa_task", {
        p_token: token,
        p_report: body.report,
      });
      return json({ task: await checkVisa(acc, t) });
    }

    case "task_upload": {
      const target = await taskFolder(acc, token, body.report);
      if (!target.folder) throw new Refusal("drive_no_client_folder");
      const name = cleanName(body.name);
      if (!name) throw new Refusal("file_name_required");
      requireSafeName(name);
      const bytes = decodeUpload(body.data);
      if (!bytes) throw new Refusal("file_too_big");
      const mime = cleanName(body.mime) || "application/octet-stream";
      const file = await upload(acc, target.folder.id, name, mime, bytes);
      const saved = await rpc("drive_task_file_add", {
        p_token: token,
        p_report: body.report,
        p_name: name,
        p_mime: mime,
        p_size: bytes.length,
        p_drive_id: file.id,
      });
      return json({ file: saved, folder: target.folder });
    }

    case "task_download": {
      if (typeof body.file !== "number") throw new Refusal("bad_request");
      const f = await rpc("report_file_get", {
        p_token: token,
        p_file: body.file,
      });
      if (!isDriveId(f?.drive_id)) throw new Refusal("bad_request");
      return await download(acc, f.drive_id);
    }
  }
  throw new Refusal("bad_request");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  try {
    if (req.method === "GET" && new URL(req.url).pathname.endsWith("/callback")) {
      return await callback(req);
    }
    if (req.method !== "POST") return json({ error: "bad_request" }, 405);
    const body = await req.json().catch(() => null);
    if (body?.action === "visa_job") {
      const key = req.headers.get("x-drive-job") ?? "";
      if (!(await rpc("drive_job_ok", { p_key: key }))) {
        return json({ error: "not_allowed" }, 403);
      }
      return await visaJob();
    }
    return await handle(body);
  } catch (e) {
    if (e instanceof Refusal) return json({ error: e.code }, e.status);
    console.error("google-drive", e instanceof Error ? e.message : e);
    return json({ error: "drive_failed" }, 500);
  }
});
