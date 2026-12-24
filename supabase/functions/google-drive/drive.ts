// What google-drive works out without calling anyone (kept apart so it
// can be tested).

export const folderMime = "application/vnd.google-apps.folder";

/// The most a file sent through the app may weigh.
export const maxUpload = 20 * 1024 * 1024;

/// Google's sign-in page for the office account: full Drive access (to see
/// the folders already there), a long-lived key, and always asking (so
/// Google sends that key again on a reconnect).
export function authUrl(
  clientId: string,
  redirect: string,
  state: string,
): string {
  const q = new URLSearchParams({
    client_id: clientId,
    redirect_uri: redirect,
    response_type: "code",
    scope: "https://www.googleapis.com/auth/drive",
    access_type: "offline",
    prompt: "consent",
    include_granted_scopes: "true",
    state,
  });
  return `https://accounts.google.com/o/oauth2/v2/auth?${q}`;
}

/// A value inside a Drive search: quotes and backslashes escaped.
export function quoted(value: string): string {
  return `'${value.replace(/\\/g, "\\\\").replace(/'/g, "\\'")}'`;
}

/// Drive ids are letters, digits, - and _.
export function isDriveId(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_-]{10,200}$/.test(value);
}

/// A folder's id from what was pasted: a Drive link
/// (".../folders/<id>", "...?id=<id>") or the id itself; null otherwise.
export function driveIdFrom(text: unknown): string | null {
  if (typeof text !== "string") return null;
  const t = text.trim();
  if (isDriveId(t)) return t;
  let u: URL;
  try {
    u = new URL(t);
  } catch {
    return null;
  }
  if (u.protocol !== "https:" || !/(^|\.)google\.com$/.test(u.hostname)) {
    return null;
  }
  const inPath = u.pathname.match(/\/folders\/([A-Za-z0-9_-]{10,200})/);
  if (inPath) return inPath[1];
  const id = u.searchParams.get("id");
  return isDriveId(id) ? id : null;
}

/// What the visa check reads in a client's folder: each file's name with
/// the folders it sits in ("Bank/March statement.pdf"), going [depth]
/// folders down and stopping at [max] names. [list] gives a folder's
/// children.
export async function namesUnder(
  root: string,
  list: (folder: string) => Promise<Item[]>,
  depth = 3,
  max = 1500,
): Promise<string[]> {
  const out: string[] = [];
  let level: { id: string; path: string }[] = [{ id: root, path: "" }];
  for (let d = 0; d <= depth && level.length > 0; d++) {
    const next: { id: string; path: string }[] = [];
    for (const f of level) {
      for (const i of await list(f.id)) {
        const name = `${f.path}${i.name}`;
        if (i.folder) {
          next.push({ id: i.id, path: `${name}/` });
        } else {
          out.push(name);
          if (out.length >= max) return out;
        }
      }
    }
    level = next;
  }
  return out;
}

/// Lower-case words, accents and punctuation gone.
export function words(text: string): string[] {
  return text
    .normalize("NFKD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .split(/[^a-z0-9]+/)
    .filter((w) => w.length > 0);
}

/// Whether a folder's name has every word of the client's name ("BRIAN
/// SAMPLE - Canada 2026" matches "Brian Sample").
export function nameMatches(folderName: string, clientName: string): boolean {
  const want = words(clientName);
  if (want.length === 0) return false;
  const have = new Set(words(folderName));
  return want.every((w) => have.has(w));
}

/// The destination folder a department names ("Application- Australia" →
/// "Australia"), else null.
export function guessDestination<T extends { name: string }>(
  department: string,
  destinations: T[],
): T | null {
  const dept = new Set(words(department));
  if (dept.size === 0) return null;
  const hits = destinations.filter((d) => {
    const w = words(d.name);
    return w.length > 0 && w.every((x) => dept.has(x));
  });
  return hits.length === 1 ? hits[0] : null;
}

/// A file or folder name Drive accepts: trimmed, no control characters or
/// slashes, at most 200 characters.
export function cleanName(name: unknown): string {
  return String(name ?? "")
    .replace(/[\u0000-\u001f\u007f/\\]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 200);
}

/// Endings Windows runs instead of opening (the same list as the
/// database's private.risky_file_name and the app's riskyFileName).
const riskyEndings = new Set([
  "exe", "com", "scr", "pif", "cpl", "msi", "msp", "mst", "msc", "dll", "sys",
  "drv", "bat", "cmd", "ps1", "ps1xml", "ps2", "psc1", "psm1", "psd1", "vb",
  "vbs", "vbe", "js", "jse", "ws", "wsf", "wsc", "wsh", "hta", "lnk", "url",
  "scf", "inf", "reg", "jar", "application", "appref-ms", "appx",
  "appxbundle", "msix", "msixbundle", "gadget", "chm", "iso", "img", "vhd",
  "vhdx", "apk", "sh", "settingcontent-ms", "library-ms", "search-ms", "xll",
  "xlam", "ppam", "docm", "dotm", "xlsm", "xltm", "xlsb", "pptm", "potm",
  "ppsm", "sldm", "html", "htm", "xhtml", "shtml", "mht", "mhtml", "svg",
  "svgz", "xla", "xlm", "msh", "msh1", "msh2", "mshxml", "appinstaller",
  "wsb", "diagcab", "jnlp", "py", "pyw", "pyc", "pyz", "mdb", "mde", "accdb",
  "accde", "accdr", "ade", "adp", "rdp", "iqy", "oqy", "dqy", "rqy", "slk",
  "theme", "themepack", "cab", "sct", "website", "searchconnector-ms",
  "contact", "hlp", "wll", "vsto", "xbap", "diagpkg", "pyzw",
]);

/// A program or script rather than a document: never stored. Trailing dots
/// and spaces are dropped first, as Windows does ("x.exe." runs), and so
/// are any other spaces or invisible characters at the end.
export function riskyFileName(name: unknown): boolean {
  const n = String(name ?? "").replace(
    /[\s.\u180e\u200b-\u200f\u202a-\u202e\u2060-\u2064\ufeff]+$/,
    "",
  );
  const dot = n.lastIndexOf(".");
  return dot >= 0 && riskyEndings.has(n.slice(dot + 1).toLowerCase());
}

/// Google Docs, Sheets and Slides have no file of their own: they're sent
/// as PDF. Null for an ordinary file.
export function exportAs(mime: string): string | null {
  return mime.startsWith("application/vnd.google-apps.") && mime !== folderMime
    ? "application/pdf"
    : null;
}

/// Base64 to bytes, or null when it isn't base64 or is too big.
export function decodeUpload(data: unknown): Uint8Array<ArrayBuffer> | null {
  if (typeof data !== "string" || data.length === 0) return null;
  if (data.length > Math.ceil(maxUpload / 3) * 4 + 4) return null;
  try {
    const raw = atob(data);
    const bytes = new Uint8Array(new ArrayBuffer(raw.length));
    for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    return bytes.length > 0 && bytes.length <= maxUpload ? bytes : null;
  } catch {
    return null;
  }
}

/// A file's id from what was pasted: a Drive or Docs link
/// (".../file/d/<id>/view", ".../document/d/<id>/edit", "...?id=<id>")
/// or the id itself; null otherwise.
export function fileIdFrom(text: unknown): string | null {
  if (typeof text !== "string") return null;
  const t = text.trim();
  if (isDriveId(t)) return t;
  let u: URL;
  try {
    u = new URL(t);
  } catch {
    return null;
  }
  if (u.protocol !== "https:" || !/(^|\.)google\.com$/.test(u.hostname)) {
    return null;
  }
  const inPath = u.pathname.match(/\/d\/([A-Za-z0-9_-]{10,200})(\/|$)/);
  if (inPath) return inPath[1];
  const id = u.searchParams.get("id");
  return isDriveId(id) ? id : null;
}

/// Drive shortcuts point at another file: they're left out (the file
/// itself is what gets linked, where it really is).
export const shortcutMime = "application/vnd.google-apps.shortcut";

/// Google's own kinds that open as a PDF here: Docs, Sheets, Slides and
/// Drawings. Forms, Sites, maps and the like can't be (nor folders or
/// shortcuts); any other file can.
export function linkable(mime: string): boolean {
  if (!mime.startsWith("application/vnd.google-apps.")) return true;
  return [
    "application/vnd.google-apps.document",
    "application/vnd.google-apps.spreadsheet",
    "application/vnd.google-apps.presentation",
    "application/vnd.google-apps.drawing",
  ].includes(mime);
}

/// What of a folder's contents someone who doesn't see every client is
/// shown inside the clients folder: everything once they're inside one of
/// their own clients' folders; before that only the folders on the way to
/// theirs ([onTheWay]: their folders and every folder above them).
export function visibleInClients<T extends { id: string }>(
  items: T[],
  insideMine: boolean,
  onTheWay: Set<string>,
): T[] {
  return insideMine ? items : items.filter((i) => onTheWay.has(i.id));
}

/// What a file looks like to the app.
export type Item = {
  id: string;
  name: string;
  mime: string;
  folder: boolean;
  size: number;
  modified: string | null;
};

export function item(f: Record<string, unknown>): Item {
  const mime = String(f.mimeType ?? "");
  return {
    id: String(f.id),
    name: String(f.name ?? ""),
    mime,
    folder: mime === folderMime,
    size: Number(f.size ?? 0) || 0,
    modified: typeof f.modifiedTime === "string" ? f.modifiedTime : null,
  };
}

/// The page shown in the browser after Google sends the admin back.
export function donePage(ok: boolean, message: string): string {
  const title = ok ? "Google Drive is connected" : "Couldn't connect";
  const safe = message.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
  return `<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>S&amp;A Hub</title>
<style>body{font:16px system-ui,sans-serif;background:#0f1115;color:#e8e8ea;
display:grid;place-items:center;min-height:100vh;margin:0}
main{max-width:420px;padding:32px;border:1px solid #2a2d35;border-radius:14px;
background:#171a20}h1{font-size:20px;margin:0 0 8px}p{color:#a4a7b0;margin:0}
.bar{height:4px;width:48px;border-radius:2px;margin-bottom:20px;
background:${ok ? "#d4a017" : "#e5484d"}}</style></head>
<body><main><div class="bar"></div><h1>${title}</h1><p>${safe}</p></main>
</body></html>`;
}

/// Whether [address] is one of Airtable's own for a file (they stop
/// working after a few hours): nothing else is ever fetched.
export function fromAirtable(address: unknown): address is string {
  if (typeof address !== "string") return false;
  try {
    const u = new URL(address);
    return u.protocol === "https:" &&
      /(^|\.)(airtableusercontent|airtable)\.com$/.test(u.hostname);
  } catch {
    return false;
  }
}
