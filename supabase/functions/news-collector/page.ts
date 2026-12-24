// Pictures for articles whose feed gives none. Only the start of the
// official page is read, for its preview picture (og:image) and its icon;
// nothing else from the page is kept.
import { decodeEntities, imageUrl } from "./feed.ts";
import { fetchPublic } from "./public_fetch.ts";

export interface PageMedia {
  image: string | null;
  icon: string | null;
}

const maxHeadBytes = 400_000;
const userAgent = "SAHubNewsCollector/1.0 (+official sources only)";

function attribute(element: string, name: string): string | null {
  const match = element.match(
    new RegExp(`\\s${name}\\s*=\\s*("([^"]*)"|'([^']*)')`, "i"),
  );
  return match ? decodeEntities(match[2] ?? match[3] ?? "") : null;
}

/** The preview picture and the best icon named in a page's <head>. */
export function pageMedia(html: string, pageUrl: string): PageMedia {
  const head = html.split(/<body\b/i)[0];
  let image: string | null = null;
  for (const name of ["og:image", "og:image:url", "twitter:image"]) {
    for (const meta of head.match(/<meta\b[^>]*>/gi) ?? []) {
      const key = attribute(meta, "property") ?? attribute(meta, "name");
      if (key?.toLowerCase() !== name) continue;
      image = imageUrl(attribute(meta, "content"), pageUrl);
      if (image) break;
    }
    if (image) break;
  }
  // Larger icons first; SVG icons are skipped by imageUrl.
  let icon: string | null = null;
  let best = -1;
  for (const link of head.match(/<link\b[^>]*>/gi) ?? []) {
    const rel = (attribute(link, "rel") ?? "").toLowerCase().split(/\s+/);
    const touch = rel.includes("apple-touch-icon") ||
      rel.includes("apple-touch-icon-precomposed");
    if (!touch && !rel.includes("icon")) continue;
    const url = imageUrl(attribute(link, "href"), pageUrl);
    if (!url) continue;
    // .ico files are the last choice: not every platform decodes them.
    const size = /\.ico(\?|$)/i.test(url) ? 0 : Number(
      (attribute(link, "sizes") ?? "").match(/^(\d+)x\d+$/i)?.[1] ??
        (touch ? 180 : 16),
    );
    if (size > best) {
      best = size;
      icon = url;
    }
  }
  return { image, icon };
}

/** Reads the start of an official page (HTML only) and returns its media. */
export async function fetchPageMedia(
  url: string,
  fetcher: typeof fetch = fetch,
  timeoutMs = 8000,
): Promise<PageMedia> {
  const response = await fetchPublic(url, {
    headers: { "User-Agent": userAgent, Accept: "text/html" },
    signal: AbortSignal.timeout(timeoutMs),
  }, fetcher);
  const type = response.headers.get("content-type") ?? "";
  if (!response.ok || !/text\/html|xhtml/i.test(type) || !response.body) {
    await response.body?.cancel();
    return { image: null, icon: null };
  }
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (size < maxHeadBytes) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(value);
      size += value.length;
      // The head is all that is needed.
      if (/<body\b/i.test(new TextDecoder().decode(value))) break;
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  return pageMedia(new TextDecoder("utf-8").decode(bytes), response.url || url);
}

/**
 * The site's /favicon.ico, for sites whose pages name no icon (USCIS and
 * IRCC). Only kept when the site really serves an image there.
 */
export async function probeFavicon(
  pageUrl: string,
  fetcher: typeof fetch = fetch,
  timeoutMs = 10000,
): Promise<string | null> {
  const url = new URL("/favicon.ico", pageUrl).toString();
  const response = await fetchPublic(url, {
    headers: { "User-Agent": userAgent, Accept: "image/*" },
    signal: AbortSignal.timeout(timeoutMs),
  }, fetcher);
  await response.body?.cancel();
  const type = response.headers.get("content-type") ?? "";
  return response.ok && /^image\//i.test(type) && !/svg/i.test(type)
    ? imageUrl(url)
    : null;
}
