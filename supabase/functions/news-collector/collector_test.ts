import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1";
import {
  canonicalUrl,
  feedLogo,
  imageUrl,
  parseDate,
  parseFeed,
  plainText,
  shorten,
} from "./feed.ts";
import { classify, effectiveDate, relevant } from "./classify.ts";
import {
  collect,
  download,
  findMedia,
  prepare,
  type Source,
  type StoredItem,
} from "./collect.ts";
import { pageMedia, probeFavicon } from "./page.ts";
import { fetchPublic, publicSite } from "./public_fetch.ts";

// Shaped like the real feeds (GOV.UK and IRCC Atom; USCIS, WordPress,
// BAMF and Beehive RSS), with made-up content.
const govUk = `<?xml version="1.0" encoding="UTF-8"?>
<feed xml:lang="en-US" xmlns="http://www.w3.org/2005/Atom">
  <id>tag:www.gov.uk,2005:/search/news-and-communications</id>
  <entry>
    <id>tag:www.gov.uk,2005:/government/news/student-visa-update</id>
    <updated>2026-10-29T17:30:00+00:00</updated>
    <link rel="alternate" type="text/html" href="https://www.gov.uk/government/news/student-visa-update"/>
    <title>Student visa financial requirement to rise</title>
    <summary type="html">The maintenance funds requirement for the Student route will increase from 1 July 2027.</summary>
  </entry>
  <entry>
    <id>tag:www.gov.uk,2005:/government/news/second</id>
    <updated>2026-10-28T09:00:00+01:00</updated>
    <link rel="self" href="https://www.gov.uk/ignored.atom"/>
    <link rel="alternate" type="text/html" href="https://www.gov.uk/government/news/second?utm_source=feed#top"/>
    <title>Graduate route consultation opens</title>
    <summary type="html">We propose changes to the Graduate route.</summary>
  </entry>
</feed>`;

const uscis = `<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel>
<item>
  <title>USCIS Updates Fee Schedule for F-1 Students</title>
  <link>https://www.uscis.gov/newsroom/news-releases/fee-update</link>
  <description>New fees for international students are now in effect.&amp;nbsp;See details.</description>
  <pubDate>Mon, 23 Nov 26 09:56:22 -0500</pubDate>
  <guid isPermaLink="false">97e76201-4069-42c3-829d-ec045b3dd1dd</guid>
</item>
<item>
  <title>Fraud ringleader sentenced</title>
  <link>https://www.uscis.gov/newsroom/news-releases/fraud</link>
  <description>A court sentenced a man.</description>
  <pubDate>Mon, 23 Nov 26 08:00:00 -0500</pubDate>
</item>
</channel></rss>`;

const wordpress =
  `<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel>
<item>
  <title>Stamp 2 registration renewals now online</title>
  <link>https://www.irishimmigration.ie/stamp-2-renewals/</link>
  <pubDate>Thu, 26 Nov 2026 13:23:48 +0000</pubDate>
  <guid isPermaLink="false">https://www.irishimmigration.ie/?p=22585</guid>
  <description><![CDATA[<p>Students on Stamp 2 can renew online. <a href="x">Read more</a></p>]]></description>
  <content:encoded><![CDATA[<p>The whole article must never be stored.</p>]]></content:encoded>
</item></channel></rss>`;

const bamf = `<?xml version="1.0" encoding="utf-8"?><rss version="2.0"><channel>
<item>
  <title>Neue Regeln f&#252;r Studierende ab dem 1. M&#228;rz 2027</title>
  <link>https://www.BAMF.de/SharedDocs/Meldungen/DE/2026/studium.html</link>
  <pubDate>Tue, 17 Nov 2026 00:00:00 +0100</pubDate>
  <description>Das Aufenthaltsgesetz &#8211; neue Regeln f&#252;r das Studium.</description>
</item></channel></rss>`;

const beehive =
  `<?xml version="1.0" encoding="utf-8"?><rss version="2.0"><channel>
<item>
  <title>Literacy support in schools</title>
  <link>https://www.beehive.govt.nz/release/literacy</link>
  <description>&lt;p&gt;Minister of Education says&amp;hellip;&lt;/p&gt;</description>
  <pubDate>Mon, 30 Nov 2026 10:00:00 +1300</pubDate>
</item>
<item>
  <title>Changes to international student work rights</title>
  <link>https://www.beehive.govt.nz/release/student-work-rights</link>
  <description>&lt;p&gt;International students will be able to work 25 hours a week.&lt;/p&gt;</description>
  <pubDate>Mon, 30 Nov 2026 09:00:00 +1300</pubDate>
</item></channel></rss>`;

function source(url: string, keywords: string[] | null = null): Source {
  return { id: 1, country: "uk", url, language: "en", keywords };
}

Deno.test("Atom: alternate link, tracking removed, dates in UTC", () => {
  const items = parseFeed(govUk, "https://www.gov.uk/search.atom");
  assertEquals(items.length, 2);
  assertEquals(
    items[0].url,
    "https://www.gov.uk/government/news/student-visa-update",
  );
  assertEquals(items[0].publishedAt, "2026-10-29T17:30:00.000Z");
  assertEquals(items[1].url, "https://www.gov.uk/government/news/second");
  assertEquals(items[1].publishedAt, "2026-10-28T08:00:00.000Z");
});

Deno.test("RSS: two-digit years, entities and time zones", () => {
  const items = parseFeed(uscis, "https://www.uscis.gov/news/rss-feed/59144");
  assertEquals(items[0].publishedAt, "2026-11-23T14:56:22.000Z");
  assertEquals(
    items[0].summary,
    "New fees for international students are now in effect. See details.",
  );
  assertEquals(items[0].guid, "97e76201-4069-42c3-829d-ec045b3dd1dd");
});

Deno.test("RSS: CDATA summaries, never the full content", () => {
  const [item] = parseFeed(wordpress, "https://www.irishimmigration.ie/feed/");
  assertEquals(item.summary, "Students on Stamp 2 can renew online. Read more");
  assert(!item.summary.includes("whole article"));
  assertEquals(item.url, "https://www.irishimmigration.ie/stamp-2-renewals");
});

Deno.test("escaped HTML in descriptions becomes plain text", () => {
  const items = parseFeed(beehive, "https://www.beehive.govt.nz/rss.xml");
  assertEquals(items[0].summary, "Minister of Education says…");
});

Deno.test("anything that isn't a feed is refused", () => {
  let error = "";
  try {
    parseFeed("<html><body>Not found</body></html>", "https://x.example/");
  } catch (e) {
    error = (e as Error).message;
  }
  assertEquals(error, "not_a_feed");
});

Deno.test("dates: ISO, RFC 822 with zone names, rubbish", () => {
  assertEquals(
    parseDate("2026-11-30T09:00:00-05:00"),
    "2026-11-30T14:00:00.000Z",
  );
  assertEquals(
    parseDate("Tue, 17 Nov 2026 00:00:00 +0100"),
    "2026-11-16T23:00:00.000Z",
  );
  assertEquals(
    parseDate("Wed, 02 Dec 2026 10:00:00 GMT"),
    "2026-12-02T10:00:00.000Z",
  );
  assertEquals(
    parseDate("Wed, 02 Dec 2026 10:00:00 EST"),
    "2026-12-02T15:00:00.000Z",
  );
  assertEquals(parseDate("soon"), null);
  assertEquals(parseDate(null), null);
});

Deno.test("canonical links make duplicates match", () => {
  assertEquals(
    canonicalUrl("http://WWW.GOV.UK/a/b/?utm_medium=x&id=2#frag"),
    "https://www.gov.uk/a/b?id=2",
  );
  assertEquals(
    canonicalUrl("/news/x", "https://www.uscis.gov/feed"),
    "https://www.uscis.gov/news/x",
  );
  assertEquals(canonicalUrl("javascript:alert(1)"), null);
  assertEquals(canonicalUrl("ftp://example.com/x"), null);
});

Deno.test("summaries are short and end cleanly", () => {
  const long = "First sentence here. " + "word ".repeat(200);
  const short = shorten(long, 100);
  assert(short.length <= 101);
  assertEquals(plainText("<p>a&amp;b</p>"), "a&b");
});

Deno.test("categories from the source's own words", () => {
  const a = classify(
    "Student visa financial requirement to rise",
    "The maintenance funds requirement for the Student route will increase from 1 July 2027.",
  );
  assertEquals(a.categories.sort(), [
    "financial_requirements",
    "student_visas",
  ]);
  assertEquals(a.changeStatus, "announced");
  assertEquals(a.effectiveDate, "2027-07-01");
  assert(a.important);

  const b = classify(
    "Graduate route consultation opens",
    "We propose changes to the Graduate route.",
  );
  assertEquals(b.changeStatus, "proposed");
  assertEquals(b.effectiveDate, null);

  const c = classify(
    "USCIS Updates Fee Schedule for F-1 Students",
    "New fees for international students are now in effect.",
  );
  assert(c.categories.includes("visa_fees"));
  assertEquals(c.changeStatus, "in_effect");

  const d = classify("Fraud ringleader sentenced", "A court sentenced a man.");
  assertEquals(d.categories, []);
  assertEquals(d.changeStatus, null);
  assert(!d.important);
});

Deno.test("German items and dates", () => {
  const [item] = parseFeed(bamf, "https://www.bamf.de/feed.xml");
  assertEquals(item.title, "Neue Regeln für Studierende ab dem 1. März 2027");
  const label = classify(item.title, item.summary);
  assert(label.studentVisa);
  assertEquals(label.effectiveDate, "2027-03-01");
  assertEquals(effectiveDate("ab dem 31. Februar 2027"), null);
});

Deno.test("keyword filter keeps only relevant items from broad feeds", () => {
  assert(relevant("Anything", null));
  assert(
    relevant("International students can work", ["international student"]),
  );
  assert(!relevant("Literacy support in schools", ["immigration", "visa"]));
  const items = prepare(
    source("https://www.beehive.govt.nz/rss.xml", [
      "international student",
      "visa",
    ]),
    beehive,
  );
  assertEquals(items.map((i) => i.url), [
    "https://www.beehive.govt.nz/release/student-work-rights",
  ]);
  assert(items[0].categories.includes("work_rights"));
});

Deno.test("duplicates inside one feed are stored once", () => {
  const twice = govUk.replace(
    "</feed>",
    govUk.split("<entry>")[1].replace(/^/, "<entry>") + "</feed>",
  );
  const items = prepare(source("https://www.gov.uk/search.atom"), twice);
  assertEquals(items.length, 2);
});

Deno.test("a failing source doesn't stop the others", async () => {
  const stored: Record<string, StoredItem[]> = {};
  const failures: Record<string, string> = {};
  const feeds: Record<string, () => Response> = {
    "https://ok.example/a": () => new Response(govUk, { status: 200 }),
    "https://down.example/b": () => new Response("gone", { status: 503 }),
    "https://html.example/c": () =>
      new Response("<html></html>", { status: 200 }),
    "https://ok.example/d": () => new Response(uscis, { status: 200 }),
  };
  const fakeFetch =
    ((input: string | URL | Request) =>
      Promise.resolve(feeds[String(input)]())) as typeof fetch;
  const sources = Object.keys(feeds).map((url, i) => ({
    ...source(url),
    id: i + 1,
  }));
  const totals = await collect(sources, {
    items: (s, items) => {
      stored[s.url] = items;
      return Promise.resolve({ added: items.length, withoutImage: [] });
    },
    media: () => Promise.resolve(),
    failed: (s, error) => {
      failures[s.url] = error;
      return Promise.resolve();
    },
  }, fakeFetch);
  assertEquals(totals, { ok: 2, failed: 2, added: 4 });
  assertEquals(failures, {
    "https://down.example/b": "http_503",
    "https://html.example/c": "not_a_feed",
  });
});

Deno.test("an error while recording a failure is contained", async () => {
  const fakeFetch =
    (() => Promise.reject(new Error("network down"))) as typeof fetch;
  const totals = await collect([source("https://x.example/")], {
    items: () => Promise.resolve({ added: 0, withoutImage: [] }),
    media: () => Promise.resolve(),
    failed: () => Promise.reject(new Error("db down")),
  }, fakeFetch);
  assertEquals(totals, { ok: 0, failed: 1, added: 0 });
});

Deno.test("pictures from the feed: media tags, enclosures, <img>", () => {
  const feed = `<?xml version="1.0"?><rss version="2.0"
    xmlns:media="http://search.yahoo.com/mrss/"><channel>
  <image><url>https://www.example.gov/logo.png</url></image>
  <item><title>One</title><link>https://www.example.gov/1</link>
    <media:thumbnail url="https://www.example.gov/t1.jpg"/></item>
  <item><title>Two</title><link>https://www.example.gov/2</link>
    <enclosure url="https://www.example.gov/a.mp3" type="audio/mpeg"/>
    <enclosure url="/img/2.png" type="image/png"/></item>
  <item><title>Three</title><link>https://www.example.gov/3</link>
    <description><![CDATA[<p><img src="http://www.example.gov/3.jpg" alt=""> Text</p>]]></description></item>
  <item><title>Four</title><link>https://www.example.gov/4</link>
    <description>&lt;img src="https://www.example.gov/4.svg"&gt;</description></item>
  </channel></rss>`;
  const items = parseFeed(feed, "https://www.example.gov/feed");
  assertEquals(items.map((i) => i.image), [
    "https://www.example.gov/t1.jpg",
    "https://www.example.gov/img/2.png",
    "https://www.example.gov/3.jpg",
    null,
  ]);
  // The picture link is never part of the stored summary text.
  assertEquals(items[2].summary, "Text");
  assertEquals(
    feedLogo(feed, "https://www.example.gov/feed"),
    "https://www.example.gov/logo.png",
  );
  assertEquals(parseFeed(govUk, "https://www.gov.uk/x")[0].image, null);
});

Deno.test("only https, non-SVG picture links are kept", () => {
  assertEquals(imageUrl("javascript:alert(1)"), null);
  assertEquals(imageUrl("ftp://x.example/a.png"), null);
  assertEquals(imageUrl("https://x.example/logo.svg"), null);
  assertEquals(imageUrl("https://x.example/" + "a".repeat(700)), null);
  assertEquals(
    imageUrl("/a.png", "https://x.example/p/"),
    "https://x.example/a.png",
  );
  // IRCC's Atom logo is SVG, so a page icon is used instead.
  assertEquals(
    feedLogo(
      `<feed xmlns="http://www.w3.org/2005/Atom"><logo>https://www.canada.ca/wmms-blk.svg</logo><entry><logo>https://x.example/no.png</logo></entry></feed>`,
      "https://www.canada.ca/feed",
    ),
    null,
  );
});

Deno.test("page preview picture and the largest usable icon", () => {
  const html = `<html><head>
    <link rel="icon" sizes="48x48" href="/favicon.ico">
    <link rel="icon" sizes="any" href="/favicon.svg" type="image/svg+xml">
    <link rel="icon" sizes="32x32" href="/icon-32.png">
    <link rel="apple-touch-icon" href="/touch-180.png">
    <meta content="https://www.gov.uk/og.png" property="og:image">
    <meta name="twitter:image" content="https://www.gov.uk/tw.png">
  </head><body><meta property="og:image" content="/late.png"></body></html>`;
  assertEquals(pageMedia(html, "https://www.gov.uk/government/news/x"), {
    image: "https://www.gov.uk/og.png",
    icon: "https://www.gov.uk/touch-180.png",
  });
  assertEquals(
    pageMedia(
      `<head><meta name="twitter:image" content="/tw.png"></head>`,
      "https://x.example/a/b",
    ),
    { image: "https://x.example/tw.png", icon: null },
  );
  assertEquals(pageMedia("<p>nothing</p>", "https://x.example/"), {
    image: null,
    icon: null,
  });
});

Deno.test("pages are read only for new articles without a picture", async () => {
  const read: string[] = [];
  const reader = (url: string) => {
    read.push(url);
    if (url.endsWith("/broken")) return Promise.reject(new Error("timeout"));
    return Promise.resolve({
      image: `${url}.jpg`,
      icon: "https://www.gov.uk/touch.png",
    });
  };
  const src = source("https://www.gov.uk/search.atom");
  const items = prepare(src, govUk);
  const many = Array.from(
    { length: 20 },
    (_, i) => `https://www.gov.uk/n/${i}`,
  );
  const media = await findMedia(src, govUk, items, [
    "https://www.gov.uk/broken",
    ...many,
  ], reader);
  assertEquals(read.length, 6);
  assertEquals(media.images.length, 5);
  assertEquals(media.images[0], {
    url: "https://www.gov.uk/n/0",
    image: "https://www.gov.uk/n/0.jpg",
  });
  assertEquals(media.logo, "https://www.gov.uk/touch.png");

  // Nothing new: one page is read, only to find the missing logo.
  read.length = 0;
  const logoOnly = await findMedia(src, govUk, items, [], reader);
  assertEquals(read, [items[0].url]);
  assertEquals(logoOnly, { images: [], logo: "https://www.gov.uk/touch.png" });

  // A source with a logo and nothing new reads no pages at all.
  read.length = 0;
  const none = await findMedia(
    { ...src, logo_url: "https://www.gov.uk/l.png" },
    govUk,
    items,
    [],
    reader,
  );
  assertEquals(read, []);
  assertEquals(none, { images: [], logo: null });
});

Deno.test("collect stores pictures after the articles", async () => {
  const pages: Record<string, string> = {
    "https://www.gov.uk/government/news/student-visa-update":
      `<head><meta property="og:image" content="/p.png"><link rel="apple-touch-icon" href="/t.png"></head><body>`,
  };
  const fakeFetch = ((input: string | URL | Request) => {
    const url = String(input);
    if (url === "https://www.gov.uk/search.atom") {
      return Promise.resolve(new Response(govUk));
    }
    return Promise.resolve(
      new Response(pages[url] ?? "missing", {
        status: pages[url] ? 200 : 404,
        headers: { "content-type": "text/html; charset=utf-8" },
      }),
    );
  }) as typeof fetch;
  const calls: unknown[] = [];
  const totals = await collect([source("https://www.gov.uk/search.atom")], {
    items: (_s, items) =>
      Promise.resolve({
        added: items.length,
        withoutImage: items.map((i) => i.url),
      }),
    media: (_s, images, logo) => {
      calls.push({ images, logo });
      return Promise.resolve();
    },
    failed: () => Promise.resolve(),
  }, fakeFetch);
  assertEquals(totals, { ok: 1, failed: 0, added: 2 });
  assertEquals(calls, [{
    images: [{
      url: "https://www.gov.uk/government/news/student-visa-update",
      image: "https://www.gov.uk/p.png",
    }],
    logo: "https://www.gov.uk/t.png",
  }]);
});

Deno.test("a failure while storing pictures leaves the source counted", async () => {
  const fakeFetch = ((input: string | URL | Request) =>
    Promise.resolve(
      String(input).endsWith(".atom") ? new Response(govUk) : new Response(
        "<head><meta property='og:image' content='/x.png'></head>",
        { headers: { "content-type": "text/html" } },
      ),
    )) as typeof fetch;
  const totals = await collect([source("https://www.gov.uk/search.atom")], {
    items: (_s, items) =>
      Promise.resolve({ added: 2, withoutImage: items.map((i) => i.url) }),
    media: () => Promise.reject(new Error("db down")),
    failed: () => Promise.reject(new Error("must not be called")),
  }, fakeFetch);
  assertEquals(totals, { ok: 1, failed: 0, added: 2 });
});

Deno.test("the site's favicon is used only when it is an image", async () => {
  const served: Record<string, Response> = {
    "https://www.uscis.gov/favicon.ico": new Response("x", {
      headers: { "content-type": "image/x-icon" },
    }),
    "https://html.example/favicon.ico": new Response("<html>", {
      headers: { "content-type": "text/html" },
    }),
  };
  const fakeFetch = ((input: string | URL | Request) =>
    Promise.resolve(
      served[String(input)] ?? new Response("", { status: 404 }),
    )) as typeof fetch;
  assertEquals(
    await probeFavicon("https://www.uscis.gov/newsroom/a", fakeFetch),
    "https://www.uscis.gov/favicon.ico",
  );
  assertEquals(await probeFavicon("https://html.example/a", fakeFetch), null);
  assertEquals(await probeFavicon("https://none.example/a", fakeFetch), null);

  // Used for the logo only when no page names an icon.
  const src = source("https://www.uscis.gov/feed");
  const media = await findMedia(
    src,
    uscis,
    [],
    ["https://www.uscis.gov/n/1"],
    () => Promise.resolve({ image: null, icon: null }),
    (url) => probeFavicon(url, fakeFetch),
  );
  assertEquals(media, {
    images: [],
    logo: "https://www.uscis.gov/favicon.ico",
  });
});

Deno.test("news outlets: no status or date, the story's destination", () => {
  const press = `<?xml version="1.0"?><rss version="2.0"><channel>
  <item><title>UK to raise student visa fees from April, Home Office says</title>
    <link>https://thepienews.com/uk-fees</link>
    <description>The fee will increase from 1 April 2027.</description></item>
  <item><title>Kenyan students weigh Canada and Australia after caps</title>
    <link>https://thepienews.com/caps</link>
    <description>Agents in Nairobi report shifting demand.</description></item>
  <item><title>Chevening scholarships open for Kenyan graduates</title>
    <link>https://thepienews.com/chevening</link>
    <description>Fully funded master's study in the UK.</description></item>
  </channel></rss>`;
  const news = { ...source("https://thepienews.com/feed/"), kind: "news" };
  const [fees, caps, chevening] = prepare(news, press);
  assertEquals(fees.change_status, null);
  assertEquals(fees.effective_date, null);
  assertEquals(fees.important, false);
  assertEquals(fees.country, "uk");
  assert(fees.categories.includes("visa_fees"));
  assertEquals(caps.country, null, "two destinations: left to the source");
  assertEquals(chevening.country, "uk");
  assert(chevening.categories.includes("scholarships"));
  // The same wording from an official source does get a status.
  const official = prepare(source("https://www.gov.uk/x"), press)[0];
  assertEquals(official.change_status, "announced");
  assertEquals(official.effective_date, "2027-04-01");
  assertEquals(official.country, null);
});

Deno.test("news: a fee must be about visas or applications", () => {
  const feed = `<?xml version="1.0"?><rss version="2.0"><channel>
  <item><title>Mount Kenya University fee structure for 2026</title>
    <link>https://www.tuko.co.ke/1</link><description>Tuition fees per semester.</description></item>
  <item><title>Australia adds AUD 1,500 onshore charge for student visa applicants</title>
    <link>https://www.tuko.co.ke/2</link><description>A new charge.</description></item>
  </channel></rss>`;
  const news = { ...source("https://www.tuko.co.ke/rss"), kind: "news" };
  const [uni, visa] = prepare(news, feed);
  assert(!uni.categories.includes("visa_fees"));
  assert(visa.categories.includes("visa_fees"));
  // Official sources keep the broad rule ("certain fees" at USCIS).
  assert(
    classify("USCIS adjusts certain fees for inflation", "").categories
      .includes("visa_fees"),
  );
});

Deno.test("half an emoji is never kept (the database refuses it)", () => {
  const face = "\u{1F600}";
  const feed = `<rss version="2.0"><channel><item>
    <title>${"a".repeat(399)}${face}</title><link>https://x.test/1</link>
    <description>${"b".repeat(599)}${face} and &#55357; more ${face}</description>
  </item></channel></rss>`;
  const [item] = prepare(source("https://x.test/feed"), feed);
  const lone = /[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/;
  assert(!lone.test(item.title));
  assert(!lone.test(item.summary));
  assertEquals(item.title.length, 399);
});

Deno.test("news about the United States only is not kept", () => {
  const feed = `<?xml version="1.0"?><rss version="2.0"><channel>
  <item><title>US pauses F-1 student visa interviews</title>
    <link>https://thepienews.com/us</link><description>USCIS and the State Department.</description></item>
  <item><title>UK and US compete for Kenyan students</title>
    <link>https://thepienews.com/uk-us</link><description>Both countries.</description></item>
  <item><title>Canada caps study permits again</title>
    <link>https://thepienews.com/ca</link><description>IRCC.</description></item>
  </channel></rss>`;
  const news = { ...source("https://thepienews.com/feed/"), kind: "news" };
  const kept = prepare(news, feed);
  assertEquals(kept.map((i) => i.url), [
    "https://thepienews.com/uk-us",
    "https://thepienews.com/ca",
  ]);
  assertEquals(kept[0].country, null, "two destinations: left to the source");
});

Deno.test("a feed with no size stops downloading at the limit", async () => {
  let sent = 0;
  const endless = new ReadableStream<Uint8Array>({
    pull(controller) {
      sent += 1;
      controller.enqueue(new Uint8Array(500_000));
    },
  });
  const fetcher = (() => Promise.resolve(new Response(endless))) as typeof fetch;
  await assertRejects(() => download("https://x.test/feed", fetcher), Error, "too_large");
  assert(sent < 10, `read ${sent} pieces`);
  const small = (() => Promise.resolve(new Response("<rss/>"))) as typeof fetch;
  assertEquals(await download("https://x.test/feed", small), "<rss/>");
});

Deno.test("links are followed on the public web only", async () => {
  for (
    const bad of ["https://127.0.0.1/", "https://2130706433/", "http://169.254.169.254/x",
      "https://[::1]/", "https://localhost/", "https://db.internal/", "https://kong:8000/",
      "https://a.example:8443/", "https://u:p@a.example/", "file:///etc/hosts", "nonsense"]
  ) {
    assertEquals(publicSite(bad), false);
  }
  assertEquals(publicSite("https://www.gov.uk/x"), true);
  const asked: string[] = [];
  const fetcher = ((input: string | URL | Request) => {
    asked.push(String(input));
    const to = String(input).endsWith("/ok") ? "/there" : "http://169.254.169.254/x";
    return Promise.resolve(
      String(input).endsWith("/there")
        ? new Response("hi")
        : new Response(null, { status: 302, headers: { location: to } }),
    );
  }) as typeof fetch;
  assertEquals(await (await fetchPublic("https://a.example/ok", {}, fetcher)).text(), "hi");
  let refused = "";
  try {
    await fetchPublic("https://a.example/bad", {}, fetcher);
  } catch (e) {
    refused = (e as Error).message;
  }
  assertEquals(refused, "not_public");
  assertEquals(asked, ["https://a.example/ok", "https://a.example/there", "https://a.example/bad"]);
});
