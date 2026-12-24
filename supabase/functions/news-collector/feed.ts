// RSS 2.0 and Atom parsing without dependencies (the Edge runtime has no
// DOMParser). Only what the News Centre stores is read: link, id, title,
// a short summary, the date and a picture link. Full article bodies are
// never kept.

export interface FeedItem {
  url: string;
  guid: string;
  title: string;
  summary: string;
  publishedAt: string | null;
  /** A picture the feed gives for the item (https, not SVG), if any. */
  image: string | null;
}

const maxSummary = 600;

const entities: Record<string, string> = {
  amp: "&",
  lt: "<",
  gt: ">",
  quot: '"',
  apos: "'",
  nbsp: " ",
  ndash: "–",
  mdash: "—",
  lsquo: "‘",
  rsquo: "’",
  ldquo: "“",
  rdquo: "”",
  hellip: "…",
  euro: "€",
  pound: "£",
  auml: "ä",
  ouml: "ö",
  uuml: "ü",
  Auml: "Ä",
  Ouml: "Ö",
  Uuml: "Ü",
  szlig: "ß",
};

export function decodeEntities(text: string): string {
  return text.replace(/&(#x[0-9a-f]+|#[0-9]+|[a-z]+);/gi, (whole, code) => {
    if (code[0] === "#") {
      const n = code[1].toLowerCase() === "x"
        ? parseInt(code.slice(2), 16)
        : parseInt(code.slice(1), 10);
      return Number.isFinite(n) && n > 0 && n < 0x110000
        ? String.fromCodePoint(n)
        : "";
    }
    return entities[code] ?? whole;
  });
}

/**
 * Without halves of emoji (a text cut in the middle of one, or a bad
 * entity): the database refuses them, and the whole feed with them.
 */
function whole(text: string): string {
  return text.replace(
    /[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/g,
    "",
  );
}

function unwrapCdata(text: string): string {
  return text.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1");
}

/** Plain text from feed markup: CDATA, tags and entities removed. */
export function plainText(raw: string): string {
  let text = unwrapCdata(raw);
  // Summaries are often HTML escaped once inside the XML.
  if (/&lt;\/?[a-z]/i.test(text)) text = decodeEntities(text);
  text = text
    .replace(/<(script|style)\b[\s\S]*?<\/\1>/gi, " ")
    .replace(/<br\s*\/?>|<\/p>|<\/li>/gi, " ")
    .replace(/<[^>]+>/g, " ");
  text = decodeEntities(text);
  // Some feeds escape entities twice ("&amp;nbsp;").
  if (/&(#?[a-z0-9]+);/i.test(text)) text = decodeEntities(text);
  return text.replace(/\s+/g, " ").trim();
}

/** At most [max] characters, cut at a sentence or word boundary. */
export function shorten(text: string, max = maxSummary): string {
  if (text.length <= max) return text;
  const cut = text.slice(0, max);
  const sentence = cut.lastIndexOf(". ");
  if (sentence > max * 0.5) return cut.slice(0, sentence + 1);
  const space = cut.lastIndexOf(" ");
  return `${cut.slice(0, space > 0 ? space : max).trimEnd()}…`;
}

function tag(block: string, name: string): string | null {
  const match = block.match(
    new RegExp(`<${name}(?:\\s[^>]*)?>([\\s\\S]*?)</${name}>`, "i"),
  );
  return match ? match[1] : null;
}

function attr(element: string, name: string): string | null {
  const match = element.match(
    new RegExp(`\\s${name}\\s*=\\s*("([^"]*)"|'([^']*)')`, "i"),
  );
  return match ? decodeEntities(match[2] ?? match[3] ?? "") : null;
}

const months: Record<string, number> = {
  jan: 0,
  feb: 1,
  mar: 2,
  apr: 3,
  may: 4,
  jun: 5,
  jul: 6,
  aug: 7,
  sep: 8,
  oct: 9,
  nov: 10,
  dec: 11,
};

/**
 * ISO 8601 (Atom) or RFC 822 (RSS) dates, as ISO strings. Two-digit
 * years (seen in the USCIS feed) are read as 20xx.
 */
export function parseDate(raw: string | null): string | null {
  if (!raw) return null;
  const text = plainText(raw);
  const rfc = text.match(
    /^(?:[a-z]{3},\s*)?(\d{1,2})\s+([a-z]{3})[a-z]*\s+(\d{2,4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4}|gmt|utc|z|[a-z]{3})?/i,
  );
  if (rfc) {
    const month = months[rfc[2].toLowerCase()];
    if (month === undefined) return null;
    let year = Number(rfc[3]);
    if (year < 100) year += 2000;
    let offset = 0;
    const zone = (rfc[7] ?? "").toLowerCase();
    if (/^[+-]\d{4}$/.test(zone)) {
      const sign = zone[0] === "-" ? -1 : 1;
      offset = sign * (Number(zone.slice(1, 3)) * 60 + Number(zone.slice(3)));
    } else if (zone === "est") offset = -300;
    else if (zone === "edt") offset = -240;
    else if (zone === "pst") offset = -480;
    else if (zone === "pdt") offset = -420;
    else if (zone === "bst") offset = 60;
    else if (zone === "cet") offset = 60;
    else if (zone === "cest") offset = 120;
    const utc = Date.UTC(
      year,
      month,
      Number(rfc[1]),
      Number(rfc[4]),
      Number(rfc[5]),
      Number(rfc[6] ?? 0),
    ) - offset * 60000;
    return Number.isFinite(utc) ? new Date(utc).toISOString() : null;
  }
  if (/^\d{4}-\d{2}-\d{2}/.test(text)) {
    const time = Date.parse(text);
    return Number.isFinite(time) ? new Date(time).toISOString() : null;
  }
  return null;
}

/**
 * One form of each link, so the same article found twice (or through two
 * feeds) is stored once: https, lower-case host, no tracking parameters,
 * no fragment, no trailing slash.
 */
export function canonicalUrl(raw: string, base?: string): string | null {
  let url: URL;
  try {
    url = new URL(decodeEntities(raw.trim()), base);
  } catch {
    return null;
  }
  if (url.protocol === "http:") url.protocol = "https:";
  if (url.protocol !== "https:") return null;
  url.hash = "";
  url.hostname = url.hostname.toLowerCase();
  for (const key of [...url.searchParams.keys()]) {
    if (/^(utm_|fbclid|gclid|mc_)/i.test(key)) url.searchParams.delete(key);
  }
  if (url.pathname.length > 1 && url.pathname.endsWith("/")) {
    url.pathname = url.pathname.slice(0, -1);
  }
  return url.toString();
}

/**
 * A picture link the app can show: https, at most 600 characters, and not
 * SVG (Flutter's image decoders do not read SVG).
 */
export function imageUrl(raw: string | null, base?: string): string | null {
  if (!raw) return null;
  let url: URL;
  try {
    url = new URL(decodeEntities(unwrapCdata(raw).trim()), base);
  } catch {
    return null;
  }
  if (url.protocol === "http:") url.protocol = "https:";
  if (url.protocol !== "https:") return null;
  if (/\.svgz?$/i.test(url.pathname)) return null;
  const text = url.toString();
  return text.length <= 600 && !/\s/.test(text) ? text : null;
}

/** The item's picture: media tags, an image enclosure, or the first <img>. */
function itemImage(block: string, base: string): string | null {
  for (
    const element of block.match(/<media:(content|thumbnail)\b[^>]*>/gi) ?? []
  ) {
    const medium = attr(element, "medium");
    const type = attr(element, "type");
    const isImage = /^media:thumbnail/i.test(element.slice(1)) ||
      medium === "image" || (type ?? "").startsWith("image/") ||
      (!medium && !type);
    const url = isImage ? imageUrl(attr(element, "url"), base) : null;
    if (url) return url;
  }
  for (const element of block.match(/<enclosure\b[^>]*>/gi) ?? []) {
    if ((attr(element, "type") ?? "").startsWith("image/")) {
      const url = imageUrl(attr(element, "url"), base);
      if (url) return url;
    }
  }
  let markup = unwrapCdata(block);
  if (/&lt;img\b/i.test(markup)) markup = decodeEntities(markup);
  const img = markup.match(/<img\b[^>]*>/i);
  return img ? imageUrl(attr(img[0], "src"), base) : null;
}

/** The feed's own logo or icon (Atom <logo>/<icon>, RSS <image><url>). */
export function feedLogo(xml: string, feedUrl: string): string | null {
  const head = xml.split(/<(?:entry|item)\b/i)[0];
  const candidates = [
    tag(head, "logo"),
    tag(tag(head, "image") ?? "", "url"),
    tag(head, "icon"),
  ];
  for (const candidate of candidates) {
    const url = imageUrl(candidate, feedUrl);
    if (url) return url;
  }
  return null;
}

function atomLink(entry: string): string | null {
  const links = entry.match(/<link\b[^>]*>/gi) ?? [];
  let fallback: string | null = null;
  for (const link of links) {
    const href = attr(link, "href");
    if (!href) continue;
    const rel = attr(link, "rel");
    if (!rel || rel === "alternate") return href;
    fallback ??= href;
  }
  return fallback;
}

/** Items from an RSS or Atom document. Throws when it is neither. */
export function parseFeed(xml: string, feedUrl: string): FeedItem[] {
  const isAtom =
    /<feed\b[^>]*xmlns\s*=\s*["']http:\/\/www\.w3\.org\/2005\/Atom/i
      .test(xml);
  const isRss = /<rss\b|<rdf:RDF\b/i.test(xml);
  if (!isAtom && !isRss) throw new Error("not_a_feed");
  const blocks = isAtom
    ? xml.match(/<entry\b[\s\S]*?<\/entry>/gi) ?? []
    : xml.match(/<item\b[\s\S]*?<\/item>/gi) ?? [];
  const items: FeedItem[] = [];
  for (const block of blocks) {
    const rawLink = isAtom
      ? atomLink(block)
      : plainText(tag(block, "link") ?? "") || null;
    const guidText = plainText(tag(block, isAtom ? "id" : "guid") ?? "");
    const link = rawLink ??
      (/^https?:\/\//i.test(guidText) ? guidText : null);
    const url = link ? canonicalUrl(link, feedUrl) : null;
    const title = plainText(tag(block, "title") ?? "");
    if (!url || !title) continue;
    const summary = plainText(
      tag(block, isAtom ? "summary" : "description") ??
        (isAtom ? tag(block, "content") ?? "" : ""),
    );
    const date = isAtom
      ? tag(block, "published") ?? tag(block, "updated")
      : tag(block, "pubDate") ?? tag(block, "dc:date");
    items.push({
      url,
      guid: whole((guidText || url).slice(0, 500)),
      title: whole(title.slice(0, 400)),
      summary: whole(shorten(summary)),
      publishedAt: parseDate(date),
      image: itemImage(block, url),
    });
  }
  return items;
}
