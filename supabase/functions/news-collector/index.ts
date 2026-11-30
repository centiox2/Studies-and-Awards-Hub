// The News Centre collector. Called by the database (pg_cron hourly, or
// an admin's "Collect now") with the job secret; never by the app.
import { collect, type Source } from "./collect.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
// Trimmed: a value pasted into the dashboard often carries a stray space
// or line break.
const dispatchSecret = Deno.env.get("NEWS_COLLECT_SECRET")?.trim();
const hexToken = /^[0-9a-f]{64}$/;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

function matchesSecret(token: string): boolean {
  if (!dispatchSecret || !hexToken.test(dispatchSecret)) return false;
  let difference = 0;
  for (let i = 0; i < 64; i++) {
    difference |= token.charCodeAt(i) ^ dispatchSecret.charCodeAt(i);
  }
  return difference === 0;
}

async function rpc(name: string, body: unknown) {
  const result = await fetch(`${url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(20000),
  });
  if (!result.ok) {
    await result.body?.cancel();
    throw new Error("database_request_failed");
  }
  const text = await result.text();
  return text ? JSON.parse(text) : null;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }
  // Says which setup step is missing, never anything about the value.
  if (!dispatchSecret) {
    return new Response("Worker unavailable: NEWS_COLLECT_SECRET is not set", {
      status: 503,
    });
  }
  if (!hexToken.test(dispatchSecret)) {
    return new Response(
      "Worker unavailable: NEWS_COLLECT_SECRET must be 64 lower-case hex characters",
      { status: 503 },
    );
  }
  const token = req.headers.get("x-news-job-token");
  if (!token || !hexToken.test(token) || !matchesSecret(token)) {
    return new Response("Unauthorized", { status: 401 });
  }
  let run: string;
  try {
    const body = await req.json();
    run = String(body?.run ?? "");
  } catch {
    return new Response("Bad request", { status: 400 });
  }
  if (!uuid.test(run)) return new Response("Bad request", { status: 400 });

  const sources = await rpc("news_claim", { p_job_token: token, p_run: run })
    .catch(() => null) as Source[] | null;
  if (sources === null) return new Response("Nothing to do", { status: 200 });
  try {
    const totals = await collect(sources, {
      items: async (source, items) => {
        const stored = await rpc("news_store", {
          p_job_token: token,
          p_run: run,
          p_source: source.id,
          p_items: items,
        });
        return {
          added: Number(stored?.added ?? 0),
          withoutImage: Array.isArray(stored?.without_image)
            ? stored.without_image.map(String)
            : [],
        };
      },
      media: async (source, images, logo) => {
        await rpc("news_media", {
          p_job_token: token,
          p_run: run,
          p_source: source.id,
          p_images: images,
          p_logo: logo,
        });
      },
      failed: async (source, error) => {
        await rpc("news_store", {
          p_job_token: token,
          p_run: run,
          p_source: source.id,
          p_items: [],
          p_error: error,
        });
      },
    });
    return Response.json(totals);
  } finally {
    await rpc("news_finish", { p_job_token: token, p_run: run }).catch(
      () => {},
    );
  }
});
