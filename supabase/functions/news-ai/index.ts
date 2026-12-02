// The News AI. Called by the database (twice a day, or an admin's
// "Research now") with the job token; never by the app. The token is
// checked against Vault by news_ai_claim.
import { checkLink } from "./check.ts";
import { research } from "./generate.ts";
import { type Job, ResearchError } from "./research.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const hexToken = /^[0-9a-f]{64}$/;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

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
    const status = result.status;
    await result.body?.cancel();
    throw new Error(status === 403 ? "invalid_job_token" : "database_failed");
  }
  const text = await result.text();
  return text ? JSON.parse(text) : null;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }
  const token = req.headers.get("x-news-ai-token");
  if (!token || !hexToken.test(token)) {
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

  let job: Job | null;
  try {
    job = await rpc("news_ai_claim", { p_job_token: token, p_run: run });
  } catch (error) {
    const denied = error instanceof Error &&
      error.message === "invalid_job_token";
    return new Response(denied ? "Unauthorized" : "Unavailable", {
      status: denied ? 401 : 503,
    });
  }
  if (!job) return Response.json({ status: "skipped" });
  try {
    const content = await research(job, (link) => checkLink(link));
    await rpc("news_ai_finish", {
      p_job_token: token,
      p_run: run,
      p_content: content,
    });
    return Response.json({ status: "ready", items: content.items.length });
  } catch (error) {
    // No keys, prompts or provider replies in errors or logs.
    const code = error instanceof ResearchError
      ? error.code
      : "research_failed";
    await rpc("news_ai_finish", {
      p_job_token: token,
      p_run: run,
      p_error: code,
      p_detail: error instanceof ResearchError ? error.detail : null,
    }).catch(() => {});
    return Response.json({ status: "failed", code }, { status: 502 });
  }
});
