import { research } from "./generate.ts";
import { citedLinks, errorCode, researchOpenRouter } from "./openrouter.ts";
import { type Checked, type Job, ResearchError } from "./research.ts";

function equal<T>(actual: T, expected: T) {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e) throw new Error(`expected ${e}, got ${a}`);
}

const job: Job = {
  date: "2026-12-02",
  provider: "openrouter",
  model: "perplexity/sonar",
  key: "test-key-not-real-000000",
  articles: [{
    id: 7,
    title: "Student visa fee rises",
    summary: "The fee rises from April.",
    url: "https://www.gov.uk/government/news/fee",
    source: "UK Visas and Immigration (GOV.UK)",
    country: "uk",
    published_at: "2026-12-01T09:00:00Z",
  }],
};

const reply = {
  overview: "Fees rise in the UK; Canada opens a new stream.",
  items: [
    {
      title: "Fee rise",
      summary: "s",
      why: "Costs more.",
      impact: "bad",
      country: "uk",
      topic: "costs",
      article_id: 7,
    },
    {
      title: "Canada stream",
      summary: "s",
      why: "More places.",
      impact: "good",
      country: "canada",
      topic: "visas",
      url: "https://www.canada.ca/en/news/2026/12/stream.html",
      source: "IRCC",
      published: "2026-12-01",
      article_id: null,
    },
  ],
  watch: ["Australia caps"],
};

function openRouter(body: unknown, status = 200) {
  const calls: { url: string; init: RequestInit }[] = [];
  const request = ((url: string, init: RequestInit) => {
    calls.push({ url, init });
    return Promise.resolve(
      new Response(JSON.stringify(body), { status }),
    );
  }) as unknown as typeof fetch;
  return { calls, request };
}

const ok = (citations?: string[]) => ({
  choices: [{
    finish_reason: "stop",
    message: { content: "```json\n" + JSON.stringify(reply) + "\n```" },
  }],
  ...(citations ? { citations } : {}),
});

const unreachable = () => Promise.resolve<Checked>({ url: null, date: null });
const noSleep = () => Promise.resolve();

Deno.test("an OpenRouter run keeps stories from the sites it cited", async () => {
  const { calls, request } = openRouter(
    ok(["https://www.canada.ca/en/news/2026/12/stream.html"]),
  );
  const result = await research(job, unreachable, request, noSleep);
  equal(calls.length, 1);
  equal(calls[0].url, "https://openrouter.ai/api/v1/chat/completions");
  const headers = calls[0].init.headers as Record<string, string>;
  equal(headers.Authorization, "Bearer test-key-not-real-000000");
  const sent = JSON.parse(String(calls[0].init.body));
  equal(sent.model, "perplexity/sonar");
  equal(sent.messages[0].role, "system");
  equal(result.search, true);
  equal(result.items.map((i) => i.title), [
    "Student visa fee rises",
    "Canada stream",
  ]);
  equal(result.checked, { suggested: 2, kept: 2 });
});

Deno.test("no citations: only collected articles are kept", async () => {
  const { request } = openRouter(ok());
  const result = await research(job, unreachable, request, noSleep);
  equal(result.search, false);
  equal(result.items.map((i) => i.article_id), [7]);
});

Deno.test("citations may come as annotations", () => {
  equal(
    citedLinks({
      choices: [{
        message: {
          annotations: [{
            type: "url_citation",
            url_citation: { url: "https://example.org/a" },
          }, { type: "url_citation", url_citation: { url: "javascript:x" } }],
        },
      }],
    }),
    ["https://example.org/a"],
  );
});

Deno.test("OpenRouter errors become plain codes with its message", async () => {
  for (
    const [status, code] of [
      [401, "openrouter_key_rejected"],
      [402, "openrouter_no_credits"],
      [404, "openrouter_model_unavailable"],
      [400, "openrouter_request_invalid"],
    ] as const
  ) {
    const { request } = openRouter(
      { error: { code: status, message: "Nope <b>here</b>" } },
      status,
    );
    try {
      await researchOpenRouter(job, unreachable, request, noSleep);
      throw new Error("expected a failure");
    } catch (error) {
      if (!(error instanceof ResearchError)) throw error;
      equal(error.code, code);
      equal(error.detail, "Nope bhere/b");
    }
  }
  equal(
    errorCode(400, "perplexity/nope is not a valid model ID"),
    "openrouter_model_unavailable",
  );
  equal(
    errorCode(
      400,
      "perplexity/pplx-decider-flash-v1.3:free is a decisions model and cannot be used with the chat/completions endpoint.",
    ),
    "openrouter_model_not_chat",
  );
});

Deno.test("the brief says which provider and model wrote it", async () => {
  const { request } = openRouter(ok(["https://www.canada.ca/x"]));
  const result = await research(job, unreachable, request, noSleep);
  equal(result.provider, "openrouter");
  equal(result.model, "perplexity/sonar");
});

Deno.test("a rate limit is waited out once, then reported", async () => {
  let n = 0;
  const waits: number[] = [];
  const request = (() => {
    n++;
    return Promise.resolve(
      new Response(
        JSON.stringify({
          error: { code: 429, message: "Rate limit exceeded" },
        }),
        { status: 429 },
      ),
    );
  }) as unknown as typeof fetch;
  try {
    await researchOpenRouter(job, unreachable, request, (ms) => {
      waits.push(ms);
      return Promise.resolve();
    });
    throw new Error("expected a failure");
  } catch (error) {
    if (!(error instanceof ResearchError)) throw error;
    equal(error.code, "openrouter_rate_limited");
  }
  equal(n, 2);
  equal(waits, [10_000]);
});

Deno.test("an error inside a 200 reply is reported", async () => {
  const { request } = openRouter({
    error: { code: 402, message: "Insufficient credits" },
  });
  try {
    await researchOpenRouter(job, unreachable, request, noSleep);
    throw new Error("expected a failure");
  } catch (error) {
    if (!(error instanceof ResearchError)) throw error;
    equal(error.code, "openrouter_no_credits");
  }
});

Deno.test("a malformed model id is refused before any request", async () => {
  const { calls, request } = openRouter(ok());
  try {
    await researchOpenRouter(
      { ...job, model: "sonar; drop" },
      unreachable,
      request,
      noSleep,
    );
    throw new Error("expected a failure");
  } catch (error) {
    if (!(error instanceof ResearchError)) throw error;
    equal(error.code, "openrouter_model_unavailable");
  }
  equal(calls.length, 0);
});
