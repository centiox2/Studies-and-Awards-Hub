// What a link in a task's conversation shows: the page's own title, line
// about it and picture. Only the start of the page is read, and nothing
// else from it is kept.
import { fetchPublic } from "./public_fetch.ts";

export interface Preview {
  title: string;
  about: string;
  /** Base64, with its type; null when the page has none that's small enough. */
  image: string | null;
  mime: string | null;
}

const maxHeadBytes = 400_000;
const maxImageBytes = 250_000;
const agent = "SAHubLinkPreview/1.0";

const entities: Record<string, string> = {
  amp: "&",
  lt: "<",
  gt: ">",
  quot: '"',
  apos: "'",
  nbsp: " ",
  ndash: "–",
  mdash: "—",
  hellip: "…",
  lsquo: "‘",
  rsquo: "’",
  ldquo: "“",
  rdquo: "”",
  pound: "£",
  euro: "€",
  copy: "©",
  reg: "®",
};

function decode(text: string): string {
  return text.replace(/&(#x[0-9a-f]+|#[0-9]+|[a-z]+);/gi, (all, code) => {
    if (code[0] !== "#") return entities[code.toLowerCase()] ?? all;
    const n = code[1].toLowerCase() === "x"
      ? parseInt(code.slice(2), 16)
      : parseInt(code.slice(1), 10);
    return n > 0 && n < 0x110000 ? String.fromCodePoint(n) : "";
  });
}

/** Plain words on one line, at most [max] characters. */
export function clean(text: string | null, max: number): string {
  const words = decode((text ?? "").replace(/<[^>]*>/g, " "))
    // Control characters (the database refuses a zero one) and halves of
    // emoji.
    // deno-lint-ignore no-control-regex
    .replace(/[\u0000-\u001f\u007f\u200b-\u200f\u202a-\u202e\u2066-\u2069]/g, " ")
    .replace(
      /[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/g,
      "",
    )
    .replace(/\s+/g, " ").trim();
  const letters = [...words];
  return letters.length <= max
    ? words
    : `${letters.slice(0, max - 1).join("").trimEnd()}…`;
}

function attribute(element: string, name: string): string | null {
  const m = element.match(
    new RegExp(`\\s${name}\\s*=\\s*("([^"]*)"|'([^']*)'|([^\\s"'>]+))`, "i"),
  );
  return m ? m[2] ?? m[3] ?? m[4] ?? "" : null;
}

/** The title, line and picture's address named in a page's head. */
export function readHead(html: string, pageUrl: string) {
  const head = html.split(/<body\b/i)[0];
  const named = new Map<string, string>();
  for (const meta of head.match(/<meta\b(?:"[^"]*"|'[^']*'|[^'">])*>/gi) ?? []) {
    const key = (attribute(meta, "property") ?? attribute(meta, "name"))
      ?.toLowerCase();
    const value = attribute(meta, "content");
    if (key && value?.trim() && !named.has(key)) named.set(key, value);
  }
  const first = (...keys: string[]) =>
    keys.map((k) => named.get(k)).find((v) => v) ?? null;
  let image: string | null = null;
  const picture = first("og:image:secure_url", "og:image", "og:image:url", "twitter:image");
  if (picture) {
    try {
      image = new URL(decode(picture.trim()), pageUrl).toString();
    } catch { /* not an address */ }
  }
  return {
    title: clean(
      first("og:title", "twitter:title") ??
        head.match(/<title\b[^>]*>([\s\S]*?)<\/title>/i)?.[1] ?? null,
      200,
    ),
    about: clean(first("og:description", "description", "twitter:description"), 300),
    image,
  };
}

/** At most [max] bytes of an answer; [whole]: null when there's more. */
async function read(
  response: Response,
  max: number,
  whole: boolean,
): Promise<Uint8Array | null> {
  if (!response.body) return new Uint8Array();
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (size <= max) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(value);
      size += value.length;
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
  if (size > max && whole) return null;
  const bytes = new Uint8Array(size);
  let at = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, at);
    at += chunk.length;
  }
  return bytes.subarray(0, max);
}

function charset(type: string, bytes: Uint8Array): string {
  const start = new TextDecoder("latin1").decode(bytes.subarray(0, 2048));
  const name = type.match(/charset\s*=\s*"?([\w-]+)/i)?.[1] ??
    start.match(/<meta\b[^>]*charset\s*=\s*["']?([\w-]+)/i)?.[1] ?? "utf-8";
  try {
    new TextDecoder(name);
    return name;
  } catch {
    return "utf-8";
  }
}

/** What kind of picture it really is, by its first bytes. */
export function pictureType(bytes: Uint8Array): string | null {
  const starts = (...b: number[]) => b.every((v, i) => bytes[i] === v);
  if (starts(0xff, 0xd8, 0xff)) return "image/jpeg";
  if (starts(0x89, 0x50, 0x4e, 0x47)) return "image/png";
  if (
    starts(0x52, 0x49, 0x46, 0x46) && bytes[8] === 0x57 && bytes[9] === 0x45 &&
    bytes[10] === 0x42 && bytes[11] === 0x50
  ) return "image/webp";
  return null;
}

function base64(bytes: Uint8Array): string {
  let text = "";
  for (let i = 0; i < bytes.length; i += 0x8000) {
    text += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(text);
}

/** The preview of [url]; an empty title when there's nothing to show. */
export async function preview(
  url: string,
  fetcher: typeof fetch = fetch,
  timeoutMs = 8000,
): Promise<Preview> {
  const nothing: Preview = { title: "", about: "", image: null, mime: null };
  let page: { title: string; about: string; image: string | null };
  try {
    const response = await fetchPublic(url, {
      headers: { "User-Agent": agent, Accept: "text/html" },
      signal: AbortSignal.timeout(timeoutMs),
    }, fetcher);
    const type = response.headers.get("content-type") ?? "";
    if (!response.ok || !/text\/html|xhtml/i.test(type)) {
      await response.body?.cancel();
      return nothing;
    }
    const bytes = (await read(response, maxHeadBytes, false))!;
    page = readHead(
      new TextDecoder(charset(type, bytes)).decode(bytes),
      response.url || url,
    );
  } catch {
    return nothing; // Not public, gone, or too slow.
  }
  const found: Preview = { ...nothing, title: page.title, about: page.about };
  if (!page.title || !page.image) return found;
  try {
    const response = await fetchPublic(page.image, {
      headers: { "User-Agent": agent, Accept: "image/jpeg,image/png,image/webp" },
      signal: AbortSignal.timeout(timeoutMs),
    }, fetcher);
    if (!response.ok) {
      await response.body?.cancel();
      return found;
    }
    const bytes = await read(response, maxImageBytes, true);
    const mime = bytes && pictureType(bytes);
    if (mime) return { ...found, image: base64(bytes), mime };
  } catch { /* Shown without it. */ }
  return found;
}
