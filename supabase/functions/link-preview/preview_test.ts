import { clean, pictureType, preview, readHead } from "./preview.ts";

function equal(actual: unknown, expected: unknown) {
  const a = JSON.stringify(actual), b = JSON.stringify(expected);
  if (a !== b) throw new Error(`${a} is not ${b}`);
}

const page = (head: string, type = "text/html; charset=utf-8") =>
  new Response(`<html><head>${head}</head><body><title>no</title></body></html>`, {
    headers: { "content-type": type },
  });
const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 1, 2]);

/** Answers by address, and notes what was asked for. */
function site(answers: Record<string, () => Response>) {
  const asked: string[] = [];
  const fetcher = ((url: string) => {
    asked.push(url);
    const make = answers[url];
    return make ? Promise.resolve(make()) : Promise.reject(new Error("gone"));
  }) as unknown as typeof fetch;
  return { asked, fetcher };
}

Deno.test("reads a page's title, line and picture", async () => {
  const { fetcher } = site({
    "https://a.example/x": () =>
      page(
        `<title>Plain</title><meta property="og:title" content="Dates &amp; fees > all">
         <meta content='What&#39;s due' name=description><meta property="og:image" content="/p.jpg">`,
      ),
    "https://a.example/p.jpg": () => new Response(jpeg),
  });
  equal(await preview("https://a.example/x", fetcher), {
    title: "Dates & fees > all",
    about: "What's due",
    image: "/9j/AQI=",
    mime: "image/jpeg",
  });
});

Deno.test("only the head's words, on one line and cut", () => {
  equal(readHead("<title>\n A\u0000 <b>B</b> </title><body>", "https://a.example").title, "A B");
  equal(readHead("<body><title>no</title>", "https://a.example").title, "");
  equal(clean("abcdef", 4), "abc…");
  equal(clean("👍👍👍", 3), "👍👍👍");
  equal(clean("\ud83d!", 9), "!");
});

Deno.test("never goes inside a network, itself or sent on", async () => {
  const { asked, fetcher } = site({
    "https://a.example/": () =>
      new Response(null, { status: 302, headers: { location: "http://169.254.169.254/" } }),
    "https://b.example/": () =>
      page(`<title>B</title><meta property="og:image" content="http://10.0.0.1/p.png">`),
  });
  const none = { title: "", about: "", image: null, mime: null };
  equal(await preview("http://localhost/", fetcher), none);
  equal(await preview("https://a.example/", fetcher), none);
  equal(await preview("https://b.example/", fetcher), { ...none, title: "B" });
  equal(asked, ["https://a.example/", "https://b.example/"]);
});

Deno.test("not a page, not a picture, or too big", async () => {
  const { fetcher } = site({
    "https://a.example/f.pdf": () => page("<title>x</title>", "application/pdf"),
    "https://a.example/svg": () =>
      page(`<title>S</title><meta property="og:image" content="/s.svg">`),
    "https://a.example/s.svg": () => new Response("<svg/>"),
    "https://a.example/big": () =>
      page(`<title>B</title><meta property="og:image" content="/big.jpg">`),
    "https://a.example/big.jpg": () => {
      const b = new Uint8Array(300_000);
      b.set(jpeg);
      return new Response(b);
    },
  });
  equal((await preview("https://a.example/f.pdf", fetcher)).title, "");
  equal((await preview("https://a.example/svg", fetcher)).image, null);
  equal((await preview("https://a.example/big", fetcher)).image, null);
  equal((await preview("https://a.example/gone", fetcher)).title, "");
  equal(pictureType(new Uint8Array([0x47, 0x49, 0x46])), null);
});

Deno.test("reads older pages in their own letters", async () => {
  const { fetcher } = site({
    "https://a.example/": () =>
      new Response(new Uint8Array([...new TextEncoder().encode("<title>Caf"), 0xe9,
        ...new TextEncoder().encode("</title>")]), {
        headers: { "content-type": "text/html; charset=iso-8859-1" },
      }),
  });
  equal((await preview("https://a.example/", fetcher)).title, "Café");
});
