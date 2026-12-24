// Opens a story's link to make sure it exists, and reads the publication
// date from the start of the page. Nothing else from the page is kept.
import type { Checked } from "./research.ts";
import { fetchPublic } from "./public_fetch.ts";

const maxBytes = 400_000;
const userAgent =
  "Mozilla/5.0 (compatible; SAHubNewsCheck/1.0; +link and date check only)";

/** The publication date a page states (YYYY-MM-DD), or null. */
export function pageDate(html: string): string | null {
  const head = html.slice(0, maxBytes);
  const patterns = [
    /<meta[^>]+(?:property|name|itemprop)\s*=\s*["'](?:article:published_time|og:published_time|datePublished|pubdate|publishdate|date|dc\.date|dcterms\.date|parsely-pub-date|sailthru\.date)["'][^>]*content\s*=\s*["']([^"']+)["']/i,
    /<meta[^>]+content\s*=\s*["']([^"']+)["'][^>]*(?:property|name|itemprop)\s*=\s*["'](?:article:published_time|og:published_time|datePublished|pubdate|publishdate|date|dc\.date|dcterms\.date|parsely-pub-date|sailthru\.date)["']/i,
    /"datePublished"\s*:\s*"([^"]+)"/i,
    /<time[^>]+datetime\s*=\s*["']([^"']+)["']/i,
  ];
  for (const pattern of patterns) {
    const match = head.match(pattern);
    if (!match) continue;
    const date = isoDay(match[1]);
    if (date) return date;
  }
  return null;
}

function isoDay(value: string): string | null {
  const m = value.trim().match(/^(\d{4})-(\d{2})-(\d{2})/);
  if (m) {
    const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
    return d.getUTCMonth() === +m[2] - 1 ? `${m[1]}-${m[2]}-${m[3]}` : null;
  }
  const parsed = Date.parse(value);
  return Number.isFinite(parsed)
    ? new Date(parsed).toISOString().slice(0, 10)
    : null;
}

/** Follows the link (redirects too) and reads the page's date. */
export async function checkLink(
  url: string,
  fetcher: typeof fetch = fetch,
  timeoutMs = 9000,
): Promise<Checked> {
  const response = await fetchPublic(url, {
    headers: { "User-Agent": userAgent, Accept: "text/html" },
    signal: AbortSignal.timeout(timeoutMs),
  }, fetcher);
  const finalUrl = response.url && response.url.startsWith("https://")
    ? response.url
    : url;
  const type = response.headers.get("content-type") ?? "";
  if (!response.ok || !response.body) {
    await response.body?.cancel();
    return { url: null, date: null };
  }
  if (!/text\/html|xhtml/i.test(type)) {
    // A PDF or similar: it exists, but gives no date to read.
    await response.body.cancel();
    return { url: finalUrl, date: null };
  }
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (size < maxBytes) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(value);
      size += value.length;
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
  const bytes = new Uint8Array(size);
  let at = 0;
  for (const c of chunks) {
    bytes.set(c, at);
    at += c.length;
  }
  return {
    url: finalUrl,
    date: pageDate(new TextDecoder("utf-8").decode(bytes)),
  };
}
