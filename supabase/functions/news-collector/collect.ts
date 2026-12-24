// One collection run: every source is fetched and stored on its own, so a
// feed that is down or malformed never stops the others.
import { feedLogo, parseFeed } from "./feed.ts";
import { fetchPageMedia, type PageMedia, probeFavicon } from "./page.ts";
import { classify, destination, relevant } from "./classify.ts";
import { fetchPublic } from "./public_fetch.ts";

export interface Source {
  id: number;
  country: string;
  url: string;
  language: string;
  keywords: string[] | null;
  logo_url?: string | null;
  /** 'official' (default) or 'news': news outlets get no status. */
  kind?: string;
}

export interface StoredItem {
  url: string;
  guid: string;
  title: string;
  summary: string;
  published_at: string | null;
  categories: string[];
  change_status: string | null;
  effective_date: string | null;
  student_visa: boolean;
  important: boolean;
  image_url: string | null;
  /** For news outlets: the destination the story is about, if just one. */
  country: string | null;
}

export interface Stored {
  added: number;
  /** Links of the new articles that have no picture yet. */
  withoutImage: string[];
}

export interface Store {
  items(source: Source, items: StoredItem[]): Promise<Stored>;
  media(
    source: Source,
    images: { url: string; image: string }[],
    logo: string | null,
  ): Promise<void>;
  failed(source: Source, error: string): Promise<void>;
}

const maxBytes = 3_000_000;
const maxItems = 100;
// Official pages read for pictures per source and run (new articles only).
const maxPages = 6;
const userAgent = "SAHubNewsCollector/1.0 (+official sources only)";
// News stories about only these destinations are not kept.
const skippedDestinations = new Set(["usa"]);

/** Downloads a feed with a time limit and a size cap. */
export async function download(
  url: string,
  fetcher: typeof fetch = fetch,
  timeoutMs = 20000,
): Promise<string> {
  const response = await fetchPublic(url, {
    headers: {
      "User-Agent": userAgent,
      Accept:
        "application/atom+xml, application/rss+xml, application/xml;q=0.9, text/xml;q=0.8",
    },
    signal: AbortSignal.timeout(timeoutMs),
  }, fetcher);
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error(`http_${response.status}`);
  }
  const length = Number(response.headers.get("content-length") ?? 0);
  if (length > maxBytes) {
    await response.body?.cancel();
    throw new Error("too_large");
  }
  if (!response.body) return "";
  // Read in pieces, stopping at the limit: a server that gives no size
  // can't make the whole feed sit in memory first.
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > maxBytes) throw new Error("too_large");
      chunks.push(value);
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
  return new TextDecoder("utf-8").decode(bytes);
}

/** Parsed, filtered and labelled items for one source. */
export function prepare(source: Source, xml: string): StoredItem[] {
  const seen = new Set<string>();
  const out: StoredItem[] = [];
  for (const item of parseFeed(xml, source.url)) {
    if (seen.has(item.url)) continue;
    seen.add(item.url);
    if (!relevant(`${item.title} ${item.summary}`, source.keywords)) continue;
    // A news report is not the official wording: no status, no date.
    const news = source.kind === "news";
    const label = classify(item.title, item.summary, news);
    const country = news ? destination(item.title, item.summary) : null;
    // Destinations the agency does not send students to.
    if (country !== null && skippedDestinations.has(country)) continue;
    out.push({
      url: item.url,
      guid: item.guid,
      title: item.title,
      summary: item.summary,
      published_at: item.publishedAt,
      categories: label.categories,
      change_status: news ? null : label.changeStatus,
      effective_date: news ? null : label.effectiveDate,
      student_visa: label.studentVisa,
      important: news ? false : label.important,
      image_url: item.image,
      country,
    });
    if (out.length >= maxItems) break;
  }
  return out;
}

function errorCode(error: unknown): string {
  const message = error instanceof Error ? error.message : String(error);
  if (/^(http_\d{3}|too_large|not_a_feed)$/.test(message)) return message;
  if (error instanceof DOMException && error.name === "TimeoutError") {
    return "timeout";
  }
  if (/timed? ?out|abort/i.test(message)) return "timeout";
  return "fetch_failed";
}

type PageReader = (url: string) => Promise<PageMedia>;

/**
 * Pictures for new articles without one, and the source's logo when it has
 * none: the feed's own logo, else the icon of one of its pages. A page that
 * cannot be read only means no picture.
 */
export async function findMedia(
  source: Source,
  xml: string,
  items: StoredItem[],
  withoutImage: string[],
  readPage: PageReader,
  probe: (pageUrl: string) => Promise<string | null> = () =>
    Promise.resolve(null),
): Promise<{ images: { url: string; image: string }[]; logo: string | null }> {
  const images: { url: string; image: string }[] = [];
  let logo = source.logo_url ? null : feedLogo(xml, source.url);
  let icon: string | null = null;
  const pages = withoutImage.slice(0, maxPages);
  if (!source.logo_url && !logo && pages.length === 0 && items.length > 0) {
    pages.push(items[0].url);
  }
  const wanted = new Set(withoutImage);
  for (const url of pages) {
    try {
      const media = await readPage(url);
      if (media.image && wanted.has(url)) {
        images.push({ url, image: media.image });
      }
      icon ??= media.icon;
    } catch {
      // No picture for this one.
    }
  }
  if (!source.logo_url && !logo && !icon && pages.length > 0) {
    icon = await probe(pages[0]).catch(() => null);
  }
  if (!source.logo_url && !logo) logo = icon;
  return { images, logo };
}

/** Runs every source (a few at a time); returns how many succeeded. */
export async function collect(
  sources: Source[],
  store: Store,
  fetcher: typeof fetch = fetch,
  concurrency = 6,
): Promise<{ ok: number; failed: number; added: number }> {
  let next = 0;
  const totals = { ok: 0, failed: 0, added: 0 };
  async function worker() {
    while (next < sources.length) {
      const source = sources[next++];
      try {
        const xml = await download(source.url, fetcher);
        const items = prepare(source, xml);
        // Awaited first: `totals.added += await …` would read the total
        // before the wait and lose what other sources added meanwhile.
        const stored = await store.items(source, items);
        totals.added += stored.added;
        totals.ok++;
        try {
          const media = await findMedia(
            source,
            xml,
            items,
            stored.withoutImage,
            (url) => fetchPageMedia(url, fetcher),
            (url) => probeFavicon(url, fetcher),
          );
          if (media.images.length > 0 || media.logo) {
            await store.media(source, media.images, media.logo);
          }
        } catch {
          // Pictures are extra; the articles are stored already.
        }
      } catch (error) {
        totals.failed++;
        try {
          await store.failed(source, errorCode(error));
        } catch {
          // Recording the failure failed too; the run still goes on.
        }
      }
    }
  }
  await Promise.all(
    Array.from({ length: Math.min(concurrency, sources.length) }, worker),
  );
  return totals;
}
