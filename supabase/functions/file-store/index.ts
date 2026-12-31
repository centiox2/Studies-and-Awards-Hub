// file-store: woken by the database (private.file_store_wake) when files
// wait to be taken out of it. Copies them to the office's private bucket
// (any S3 storage), already locked, with links the database signs. It has no key to
// the bucket itself.
import { run } from "./run.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const hexToken = /^[0-9a-f]{64}$/;

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response(null, { status: 405 });
  const job = req.headers.get("x-file-job-token") ?? "";
  if (!hexToken.test(job)) return new Response(null, { status: 401 });

  const rpc = async (name: string, params: Record<string, unknown> = {}) => {
    const reply = await fetch(`${url}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: {
        apikey: serviceKey,
        Authorization: `Bearer ${serviceKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ p_job_token: job, ...params }),
    });
    const text = await reply.text();
    if (!reply.ok) {
      const why = /"message":"([a-z_]+)"/.exec(text)?.[1] ?? reply.status;
      throw new Error(`${name}: ${why}`);
    }
    return text ? JSON.parse(text) : null;
  };

  try {
    return Response.json(await run(rpc, fetch));
  } catch (e) {
    // The report didn't go either: most likely a wrong job token.
    console.error("file-store", e instanceof Error ? e.message : "failed");
    return new Response(null, { status: 401 });
  }
});
