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
import { AsyncLocalStorage } from "node:async_hooks";
import {
  authUrl,
  cleanName,
  decodeUpload,
  donePage,
  driveIdFrom,
  exportAs,
  fileIdFrom,
  folderMime,
  fromAirtable,
  guessDestination,
  isDriveId,
  linkable,
  riskyFileName,
  item,
  type Item,
  nameMatches,
  namesUnder,
  quoted,
  shortcutMime,
  visibleInClients,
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
  // The tables' own (their files).
  "unknown_table",
  "unknown_column",
  "unknown_record",
  "unknown_file",
  "table_read_only",
  "file_missing",
  "airtable_unreachable",
  "code_needed",
  "code_setup_needed",
  "outside_hours",
  "confirm_needed",
]);

// Which device asks: a sign-in works only on its own (docs/safer-sign-in.md).
// The database checks it; "none" for an app that doesn't say.
const device = new AsyncLocalStorage<string>();
const deviceOf = (req: Request) => req.headers.get("x-sahub-device") || "none";

async function rpc(
  name: string,
  params: Record<string, unknown>,
  timeout = 20000,
) {
  const reply = await fetch(`${url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
      "Content-Type": "application/json",
      ...(device.getStore() ? { "x-sahub-device": device.getStore()! } : {}),
    },
    body: JSON.stringify(params),
    signal: AbortSignal.timeout(timeout),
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
  /// The folder of the tables' files: only reached through their tables.
  tables_id?: string | null;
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
  // Files in shared drives are reached too (it changes nothing for files
  // in My Drive).
  if (path.startsWith("/files") && !path.includes("/export?")) {
    path += `${path.includes("?") ? "&" : "?"}supportsAllDrives=true`;
  }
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
      includeItemsFromAllDrives: "true",
    });
    if (page) q.set("pageToken", page);
    const r = await drive(acc, `/files?${q}`);
    for (const f of r.files ?? []) {
      if (f.id !== acc.tables_id) out.push(item(f));
    }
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
    if (at === acc.tables_id) break;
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
  /// Linking folders to clients (missing: an older database, which still
  /// checks it when the folder is linked).
  may_link?: boolean;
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
    // Not their client, or linking folders was taken away from them.
    if (
      !(e instanceof Refusal) ||
      (e.code !== "no_access" && e.code !== "not_allowed")
    ) {
      throw e;
    }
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
    `https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&supportsAllDrives=true&fields=${fileFields}`,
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
  return fileAnswer(
    r.body,
    as ? `${f.name}.pdf` : String(f.name ?? "file"),
    as ?? String(f.mimeType ?? "application/octet-stream"),
  );
}

function fileAnswer(body: BodyInit | null, name: string, mime: string) {
  return new Response(body, {
    headers: {
      ...cors,
      "Content-Type": "application/octet-stream",
      "X-File-Name": encodeURIComponent(name),
      "X-File-Mime": mime,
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
    "authorization, x-client-info, apikey, content-type, x-sahub-device, x-sahub-version",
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

// ---- The whole office Drive, for files linked to a task ----

type Node = {
  id: string;
  name: string;
  mime: string;
  parent: string | null;
  trashed: boolean;
};

/// A file or folder's name and where it is. Kept for 10 minutes.
const nodes = new Map<string, { node: Node; until: number }>();

function keep(f: Record<string, unknown>, asked?: string): Node {
  const n: Node = {
    id: String(f.id),
    name: String(f.name ?? ""),
    mime: String(f.mimeType ?? ""),
    parent: ((f.parents as string[] | undefined) ?? [])[0] ?? null,
    trashed: f.trashed === true,
  };
  const until = Date.now() + 10 * 60_000;
  if (nodes.size > 5000) nodes.clear();
  nodes.set(n.id, { node: n, until });
  if (asked && asked !== n.id) nodes.set(asked, { node: n, until });
  return n;
}

async function node(acc: Account, id: string): Promise<Node> {
  const kept = nodes.get(id);
  if (kept && kept.until > Date.now()) return kept.node;
  const f = await drive(
    acc,
    `/files/${encodeURIComponent(id)}?fields=id,name,mimeType,parents,trashed`,
  );
  return keep(f, id);
}

/// My Drive's own id (what "root" stands for).
async function myDrive(acc: Account): Promise<string> {
  return (await node(acc, "root")).id;
}

/// The folders from [id] up to the top of its drive, [id] first. A
/// folder that can't be read ends it (the account can't see above it).
/// [deep] is true when the walk ran out before reaching the top.
async function upward(acc: Account, id: string) {
  const ids: string[] = [];
  let at: string | null = id;
  for (let depth = 0; depth < 40 && at; depth++) {
    let n: Node;
    try {
      n = await node(acc, at);
    } catch (e) {
      if (e instanceof Refusal && e.code === "drive_missing" && depth > 0) {
        return { ids, deep: false };
      }
      throw e;
    }
    ids.push(n.id);
    at = n.parent;
  }
  return { ids, deep: at !== null };
}

/// The folders from the top of the Drive (My Drive, or a shared drive
/// with My Drive before it) down to [id].
async function trail(acc: Account, id: string) {
  const top = await myDrive(acc);
  const { ids } = await upward(acc, id);
  const out = [];
  for (const i of ids.reverse()) {
    const n = await node(acc, i);
    out.push({ id: n.id, name: n.id === top ? "My Drive" : n.name });
  }
  if (out[0]?.id !== top) out.unshift({ id: top, name: "My Drive" });
  return out;
}

/// Where [id] is: "outside" the clients folder, "inside" it (or it), or
/// "unknown" (too deep to tell: treated as inside, so never opened up).
/// With the ids from [id] up to the clients folder when inside. Until an
/// admin has chosen the clients folder nothing can be told apart.
async function place(acc: Account, id: string) {
  if (!acc.root_id) return { at: "unknown" as const, ids: [] as string[] };
  const { ids, deep } = await upward(acc, id);
  const i = ids.indexOf(acc.root_id);
  if (i >= 0) return { at: "inside" as const, ids: ids.slice(0, i) };
  return { at: deep ? "unknown" as const : "outside" as const, ids };
}

/// Whether [id] is the tables' folder or in it (or too deep to tell).
async function inTables(acc: Account, id: string): Promise<boolean> {
  if (!acc.tables_id) return false;
  const { ids, deep } = await upward(acc, id);
  return deep || ids.includes(acc.tables_id);
}

/// May the person see [id]? Everyone (with Daily reports) sees the
/// office Drive; inside the clients folder only their own clients' folders
/// unless they see every client. Nobody reaches the tables' files this
/// way: who sees those is up to each table.
async function mayReach(acc: Account, me: Who, id: string) {
  if (await inTables(acc, id)) return false;
  if (me.sees_all) return true;
  const p = await place(acc, id);
  if (p.at === "outside") return true;
  if (p.at === "unknown") return false;
  const mine = new Set(me.folders ?? []);
  return p.ids.some((a) => mine.has(a));
}

/// The person's clients' folders and every folder above them, up to the
/// clients folder: what they're shown while making their way down. Walks
/// stop at a folder already known (the destinations are shared).
async function onTheWay(acc: Account, me: Who): Promise<Set<string>> {
  const out = new Set<string>();
  const root = acc.root_id;
  const folders = (me.folders ?? []).filter(isDriveId).slice(0, 500);
  const walk = async (f: string) => {
    let at: string | null = f;
    for (let depth = 0; depth < 40 && at && at !== root; depth++) {
      if (out.has(at)) return;
      out.add(at);
      try {
        at = (await node(acc, at)).parent;
      } catch {
        return;
      }
    }
  };
  for (let i = 0; i < folders.length; i += 16) {
    await Promise.all(folders.slice(i, i + 16).map(walk));
  }
  return out;
}

async function sharedDrives(acc: Account): Promise<Item[]> {
  const out: Item[] = [];
  try {
    let page: string | undefined;
    do {
      const q = new URLSearchParams({
        pageSize: "100",
        fields: "nextPageToken,drives(id,name)",
      });
      if (page) q.set("pageToken", page);
      const r = await drive(acc, `/drives?${q}`);
      for (const d of r.drives ?? []) {
        out.push({
          id: String(d.id),
          name: String(d.name ?? ""),
          mime: folderMime,
          folder: true,
          size: 0,
          modified: null,
        });
      }
      page = r.nextPageToken;
    } while (page && out.length < 500);
  } catch (e) {
    if (e instanceof Refusal && e.code === "drive_reconnect") throw e;
  }
  return out;
}

/// One folder of the office Drive ("root": My Drive, with the shared
/// drives beside it).
async function browse(acc: Account, me: Who, folder: unknown) {
  if (!me.sees_all && !acc.root_id) throw new Refusal("drive_no_root");
  const at = folder == null ? "root" : folder;
  if (at !== "root" && !isDriveId(at)) throw new Refusal("bad_request");
  const here = await node(acc, at);
  if (here.mime !== folderMime || here.trashed) throw new Refusal("bad_request");
  if (await inTables(acc, here.id)) throw new Refusal("no_access", 403);
  const top = here.id === (await myDrive(acc));
  let files = (await children(acc, here.id))
    .filter((f) => f.mime !== shortcutMime);
  if (!me.sees_all && !top) {
    const p = await place(acc, here.id);
    if (p.at === "unknown") throw new Refusal("no_access", 403);
    if (p.at === "inside") {
      const mine = new Set(me.folders ?? []);
      const inside = p.ids.some((a) => mine.has(a));
      const way = inside ? new Set<string>() : await onTheWay(acc, me);
      // Not theirs and not on the way to theirs: nothing to show.
      if (!inside && here.id !== acc.root_id && !way.has(here.id)) {
        throw new Refusal("no_access", 403);
      }
      files = visibleInClients(files, inside, way);
    }
  }
  return {
    folder: { id: here.id, name: top ? "My Drive" : here.name },
    trail: await trail(acc, here.id),
    files,
    drives: top ? await sharedDrives(acc) : [],
  };
}

/// A Drive link without "https://" ("drive.google.com/file/d/…").
function asLink(typed: string): string | null {
  if (/^https:\/\//i.test(typed)) return typed;
  if (/^(drive|docs)\.google\.com\//i.test(typed)) return `https://${typed}`;
  return null;
}

/// Files (and folders) in the office Drive named like [text], or the one
/// a pasted Drive link points at; each with the folder it's in.
async function findAll(acc: Account, me: Who, raw: unknown) {
  const typed = typeof raw === "string" ? raw.trim() : "";
  let found: Record<string, unknown>[] = [];
  const link = asLink(typed);
  if (link) {
    const id = fileIdFrom(link) ?? driveIdFrom(link);
    if (!id) return [];
    try {
      const f = await drive(
        acc,
        `/files/${encodeURIComponent(id)}?fields=${fileFields}`,
      );
      if (!f.trashed) found = [f];
    } catch (e) {
      if (e instanceof Refusal && e.code === "drive_missing") return [];
      throw e;
    }
  } else {
    const text = cleanName(typed).slice(0, 80);
    if (text.length < 2) return [];
    const q = new URLSearchParams({
      q: `name contains ${quoted(text)} and trashed = false` +
        ` and mimeType != ${quoted(shortcutMime)}`,
      fields: `files(${fileFields})`,
      orderBy: "modifiedTime desc",
      pageSize: "100",
      corpora: "allDrives",
      includeItemsFromAllDrives: "true",
    });
    found = (await drive(acc, `/files?${q}`)).files ?? [];
  }
  // What came back already says where each one is.
  for (const f of found) keep(f);
  const out: (Item & { where: string })[] = [];
  for (let i = 0; i < found.length && out.length < 30; i += 10) {
    const batch = await Promise.all(found.slice(i, i + 10).map(async (f) => {
      try {
        const it = item(f);
        if (it.mime === shortcutMime || !(await mayReach(acc, me, it.id))) {
          return null;
        }
        const parent = ((f.parents as string[] | undefined) ?? [])[0];
        const where = parent
          ? await node(acc, parent).then((p) => p.name, () => "")
          : "";
        return { ...it, where };
      } catch {
        // One that can't be read is left out, not the whole search.
        return null;
      }
    }));
    for (const f of batch) if (f && out.length < 30) out.push(f);
  }
  return out;
}

/// A file already in the office Drive that [me] may link: its name, kind
/// and size. Refuses folders, programs and what they may not see.
async function toLink(acc: Account, me: Who, file: unknown) {
  const id = fileIdFrom(file);
  if (!id) throw new Refusal("bad_request");
  const f = await drive(
    acc,
    `/files/${encodeURIComponent(id)}?fields=id,name,mimeType,size,trashed`,
  );
  if (f.trashed) throw new Refusal("drive_missing", 404);
  if (!linkable(String(f.mimeType ?? ""))) throw new Refusal("drive_not_a_file");
  if (!(await mayReach(acc, me, String(f.id)))) {
    throw new Refusal("no_access", 403);
  }
  const name = cleanName(f.name);
  if (!name) throw new Refusal("file_name_required");
  requireSafeName(name);
  return {
    p_name: name,
    p_mime: String(f.mimeType ?? ""),
    p_size: Number(f.size ?? 0) || 0,
    p_drive_id: String(f.id),
  };
}

/// Links a Drive file to a task: nothing is uploaded; whoever can see the
/// task opens it from Drive.
async function linkToTask(
  acc: Account,
  me: Who,
  token: string,
  report: unknown,
  file: unknown,
) {
  if (typeof report !== "number") throw new Refusal("bad_request");
  return await rpc("drive_task_file_link", {
    p_token: token,
    p_report: report,
    ...(await toLink(acc, me, file)),
  });
}

// ---- The tables' files (docs/tables.md) ----

async function makeFolder(acc: Account, name: string, parent: string) {
  const made = await drive(acc, "/files?fields=id", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ name, mimeType: folderMime, parents: [parent] }),
  });
  return String(made.id);
}

/// Whether folder [id] is still there.
async function folderThere(acc: Account, id: string | null | undefined) {
  if (!isDriveId(id)) return false;
  try {
    const f = await drive(
      acc,
      `/files/${encodeURIComponent(id)}?fields=mimeType,trashed`,
    );
    return f.mimeType === folderMime && f.trashed !== true;
  } catch (e) {
    if (e instanceof Refusal && e.code === "drive_missing") return false;
    throw e;
  }
}

/// The Drive folder of a table's files, made if it isn't there (any more).
async function tableFolder(
  acc: Account,
  table: number,
  name: string,
  folder: string | null,
): Promise<string> {
  // The one they're all in is looked for first: should it have been
  // deleted, so were the tables' in it. It's known to be closed off
  // before anything is put in it.
  if (!(await folderThere(acc, acc.tables_id))) {
    const was = acc.tables_id ?? null;
    acc.tables_id = await rpc("drive_grid_folder", {
      p_table: null,
      p_folder: await makeFolder(acc, "S&A Hub tables", "root"),
      p_was: was,
    });
  }
  if (await folderThere(acc, folder)) return folder!;
  return await rpc("drive_grid_folder", {
    p_table: table,
    p_folder: await makeFolder(
      acc,
      cleanName(name) || `Table ${table}`,
      acc.tables_id!,
    ),
    p_was: folder,
  });
}

/// Where a table's cell is: the table, the record and the column.
// deno-lint-ignore no-explicit-any
function cellOf(body: any, token: string) {
  if (
    typeof body.table !== "number" || typeof body.column !== "number" ||
    typeof body.rec !== "string"
  ) {
    throw new Refusal("bad_request");
  }
  return {
    p_token: token,
    p_table: body.table,
    p_rec: body.rec,
    p_column: body.column,
  };
}

/// A file Airtable still has.
async function airtableFile(address: unknown): Promise<Response> {
  if (!fromAirtable(address)) throw new Refusal("file_missing");
  const r = await fetch(address, {
    signal: AbortSignal.timeout(90000),
    redirect: "error",
  });
  if (!r.ok) {
    await r.body?.cancel();
    throw new Refusal("airtable_unreachable", 502);
  }
  return r;
}

/// The most a file copied from Airtable may weigh.
const maxCopied = 60 * 1024 * 1024;

type Due = {
  id: string;
  url: string;
  name: string;
  mime: string;
  size: number;
  table: number;
  table_name: string;
  folder: string | null;
};

/// Copies the next of Airtable's files into Drive (called by the
/// database's timer with its key), for up to 100 seconds.
async function filesJob(): Promise<Response> {
  const acc = await account();
  if (!acc.refresh_token) return json({ skipped: true });
  // Before any file is taken: nothing is counted as tried if Drive is out.
  await accessToken(acc);
  const start = Date.now();
  const folders = new Map<number, string>();
  let copied = 0;
  let failed = 0;
  const due: Due[] = await rpc("drive_grid_due", {}, 70000);
  for (const f of due) {
    // Not reached this time: tried again next time.
    if (Date.now() - start > 100_000) break;
    try {
      if (f.size > maxCopied) throw new Refusal("file_too_big");
      let folder = folders.get(f.table);
      if (!folder) {
        folder = await tableFolder(acc, f.table, f.table_name, f.folder);
        folders.set(f.table, folder);
      }
      const bytes = new Uint8Array(await (await airtableFile(f.url)).arrayBuffer());
      if (bytes.length === 0 || (f.size > 0 && bytes.length !== f.size)) {
        throw new Refusal("file_incomplete");
      }
      const put = await upload(
        acc,
        folder,
        cleanName(f.name) || "File",
        f.mime || "application/octet-stream",
        bytes,
      );
      if (put.size !== bytes.length) throw new Refusal("file_incomplete");
      await rpc("drive_grid_copied", { p_file: f.id, p_drive_id: put.id });
      copied++;
    } catch (e) {
      failed++;
      const code = e instanceof Refusal ? e.code : "drive_failed";
      await rpc("drive_grid_copied", {
        p_file: f.id,
        p_drive_id: null,
        p_error: code,
      }).catch(() => {});
      if (["drive_reconnect", "drive_not_connected"].includes(code)) break;
      if (!(e instanceof Refusal)) {
        console.error("table file", e instanceof Error ? e.message : e);
      }
    }
  }
  return json({ copied, failed, left: due.length - copied - failed });
}

/// Puts a file someone chose in their table's Drive folder, and on the
/// record.
async function addToTable(
  acc: Account,
  token: string,
  // deno-lint-ignore no-explicit-any
  body: any,
) {
  const cell = cellOf(body, token);
  const name = cleanName(body.name);
  if (!name) throw new Refusal("file_name_required");
  requireSafeName(name);
  const t: { table: number; name: string; folder: string | null } = await rpc(
    "drive_grid_may_add",
    cell,
  );
  const bytes = decodeUpload(body.data);
  if (!bytes) throw new Refusal("file_too_big");
  const mime = cleanName(body.mime) || "application/octet-stream";
  const folder = await tableFolder(acc, t.table, t.name, t.folder);
  const file = await upload(acc, folder, name, mime, bytes);
  try {
    return await rpc("drive_grid_add", {
      ...cell,
      p_name: name,
      p_mime: mime,
      p_size: bytes.length,
      p_drive_id: file.id,
      p_linked: false,
    });
  } catch (e) {
    // Refused after all (the record was just deleted): not left behind. An
    // answer that got lost may have been a yes, so then it stays.
    if (e instanceof Refusal && passOn.has(e.code)) {
      await drive(acc, `/files/${encodeURIComponent(file.id)}?fields=id`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ trashed: true }),
      }).catch(() => {});
    }
    throw e;
  }
}

/// A file on a record: from Drive, or from Airtable until it's copied.
async function openFromTable(
  acc: Account,
  token: string,
  // deno-lint-ignore no-explicit-any
  body: any,
): Promise<Response> {
  const f: { name: string; type: string; drive_id?: string; url?: string } =
    await rpc("drive_grid_file", {
      ...cellOf(body, token),
      p_file: String(body.file ?? ""),
    }, 35000);
  if (f.drive_id) return await download(acc, f.drive_id);
  return fileAnswer(
    (await airtableFile(f.url)).body,
    f.name,
    f.type || "application/octet-stream",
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
      nodes.clear();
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
      if (f.mimeType !== folderMime || (await inTables(acc, String(f.id)))) {
        throw new Refusal("bad_request");
      }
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
      // Before anything is made in Drive.
      if (me.may_link === false) throw new Refusal("not_allowed", 403);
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

    case "browse":
      if (!me.reports) throw new Refusal("no_access", 403);
      return json(await browse(acc, me, body.folder));

    case "drive_find":
      if (!me.reports) throw new Refusal("no_access", 403);
      return json({ files: await findAll(acc, me, body.query) });

    case "task_link":
      if (!me.reports) throw new Refusal("no_access", 403);
      return json({
        file: await linkToTask(acc, me, token, body.report, body.file),
      });

    // The tables' files: the database says who may, table by table.
    case "grid_open":
      return await openFromTable(acc, token, body);

    case "grid_add":
      return json({ row: await addToTable(acc, token, body) });

    case "grid_link": {
      if (!me.reports) throw new Refusal("no_access", 403);
      const cell = cellOf(body, token);
      await rpc("drive_grid_may_add", cell);
      return json({
        row: await rpc("drive_grid_add", {
          ...cell,
          ...(await toLink(acc, me, body.file)),
          p_linked: true,
        }),
      });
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
    if (body?.action === "visa_job" || body?.action === "files_job") {
      const key = req.headers.get("x-drive-job") ?? "";
      if (!(await rpc("drive_job_ok", { p_key: key }))) {
        return json({ error: "not_allowed" }, 403);
      }
      return await (body.action === "visa_job" ? visaJob() : filesJob());
    }
    return await device.run(deviceOf(req), () => handle(body));
  } catch (e) {
    if (e instanceof Refusal) return json({ error: e.code }, e.status);
    console.error("google-drive", e instanceof Error ? e.message : e);
    return json({ error: "drive_failed" }, 500);
  }
});
