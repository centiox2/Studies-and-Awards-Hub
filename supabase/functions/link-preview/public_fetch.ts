// Reads pages out on the web, and only there: links come from feeds and
// search results, so an address inside a network (or one a page sends the
// reader on to) is refused. The same file in each function that reads pages:
// each function is deployed with its own folder only.

const maxHops = 5;

/** A named site on the public web: no bare addresses, no local names. */
export function publicSite(raw: string): boolean {
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return false;
  }
  if (url.protocol !== "https:" && url.protocol !== "http:") return false;
  if (url.username || url.password || url.port) return false;
  const host = url.hostname.toLowerCase().replace(/\.$/, "");
  // URL turns every way of writing an IPv4 address into 1.2.3.4.
  if (host.startsWith("[") || /^[\d.]+$/.test(host)) return false;
  return host.includes(".") &&
    !/\.(localhost|local|internal|intranet|lan|home|corp|arpa)$/.test(host);
}

/** fetch, checking each address on the way. */
export async function fetchPublic(
  url: string,
  init: RequestInit,
  fetcher: typeof fetch = fetch,
): Promise<Response> {
  let at = url;
  for (let hop = 0; hop <= maxHops; hop++) {
    if (!publicSite(at)) throw new Error("not_public");
    const response = await fetcher(at, { ...init, redirect: "manual" });
    const next = response.headers.get("location");
    if (![301, 302, 303, 307, 308].includes(response.status) || !next) {
      return response;
    }
    await response.body?.cancel();
    at = new URL(next, at).toString();
  }
  throw new Error("too_many_redirects");
}
