// Run from the repository root: npx deno run --node-modules-dir=none --no-lock -A tool/news_sql_test.mjs
// The News Centre migration in an isolated PGlite database, with Vault,
// pg_net and pg_cron stubbed. Nothing here contacts a live service.
import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema vault; create schema extensions; create schema cron; create schema net;
create table vault.decrypted_secrets(id uuid primary key default gen_random_uuid(), decrypted_secret text, name text);
insert into vault.decrypted_secrets(decrypted_secret, name) values
  ('${"a".repeat(64)}', 'news_collect_job_token'),
  ('https://worker.example.invalid/functions/v1/news-collector', 'news_collect_dispatch_url');
create table net.calls(url text, headers jsonb, body jsonb);
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds integer)
  returns bigint language sql as $$ insert into net.calls values (url, headers, body); select 1::bigint $$;
create table cron.jobs(name text, schedule text, command text);
create function cron.schedule(text, text, text) returns bigint language sql as
  $$ insert into cron.jobs values ($1, $2, $3); select 1::bigint $$;
create table private.app_users(id bigint primary key, username text, role text, active boolean, pages text[]);
alter table private.app_users add column updated_at timestamptz;
create function private.check_token(p text) returns void language plpgsql as $$
begin if p <> 'admin' then raise exception 'admin_required' using errcode = '42501'; end if; end $$;
create function private.user_json(p bigint) returns jsonb language sql as
  $$ select jsonb_build_object('id', id, 'pages', pages) from private.app_users where id = p $$;
insert into private.app_users values
  (1, 'owner', 'admin', true, null),
  (2, 'team', 'team', true, null),
  (3, 'limited', 'team', true, array['home','week']);
create function private.token_user(p text) returns bigint language plpgsql as $$
begin
  if p = 'admin' then return 1; elsif p = 'team' then return 2; elsif p = 'limited' then return 3; end if;
  raise exception 'not_signed_in' using errcode = '28000';
end $$;
create function private.token_role(p text) returns text language sql as
  $$ select case p when 'admin' then 'admin' when 'team' then 'team' when 'limited' then 'team' end $$;
`);
await db.exec(
  readFileSync("supabase/migrations/20261130090000_news_centre.sql", "utf8"),
);

const job = "a".repeat(64);
const one = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
async function fails(sql, args, code) {
  await assert.rejects(db.query(sql, args), (e) => {
    assert.match(String(e.message), new RegExp(code));
    return true;
  });
}

// Seeded official sources are on; the schedule is hourly.
assert.equal(await one("select count(*)::int from private.news_sources where enabled"), 32);
assert.equal(await one("select schedule from cron.jobs where name = 'news-collector'"), "17 * * * *");

// --- Permissions -------------------------------------------------------
await fails("select public.news_list('nobody')", [], "not_signed_in");
await fails("select public.news_list('limited')", [], "not_allowed");
await fails("select public.news_sources('team')", [], "admin_required");
await fails("select public.news_collect_now('team')", [], "admin_required");
await fails(
  "select public.news_article_update('team', 1, true, null, null, null, null, null)",
  [],
  "admin_required",
);
await fails("select public.news_claim($1, gen_random_uuid())", ["b".repeat(64)], "invalid_job_token");
// The app's roles can't touch the tables directly.
await db.exec("set role anon");
await fails("select * from private.news_articles", [], "permission denied");
await db.exec("reset role");
await db.exec("set role authenticated");
await fails("select * from private.news_bookmarks", [], "permission denied");
await db.exec("reset role");

// --- Collection --------------------------------------------------------
const run = await one("select public.news_collect_now('admin')");
assert.equal(await one("select count(*)::int from net.calls"), 1);
assert.equal(await one("select headers->>'x-news-job-token' from net.calls"), job);
assert.equal(await one("select body->>'run' from net.calls"), run);
// A second request while one is running is refused.
await fails("select public.news_collect_now('admin')", [], "collection_running");

const claimed = await one("select public.news_claim($1, $2)", [job, run]);
assert.equal(claimed.length, 32);
const uk = claimed.find((s) => s.url.includes("uk-visas-and-immigration") && s.url.includes("news-and"));
const usa = claimed.find((s) => s.country === "usa" && s.kind === "official");

const items = [
  {
    url: "https://www.gov.uk/government/news/student-funds",
    guid: "uk-1",
    title: "Student visa financial requirement to rise",
    summary: "The maintenance funds requirement for the Student route will increase from 1 July 2027.",
    published_at: "2026-11-20T10:00:00Z",
    categories: ["student_visas", "financial_requirements", "not_a_category"],
    change_status: "announced",
    effective_date: "2027-07-01",
    student_visa: true,
    important: true,
    image_url: "https://www.gov.uk/media/student.jpg",
  },
  {
    url: "https://www.gov.uk/government/news/care-workers",
    guid: "uk-2",
    title: "New rules for care workers",
    summary: "Skilled worker changes.",
    published_at: "2026-11-21T10:00:00Z",
    categories: ["work_rights"],
    change_status: null,
    effective_date: null,
    student_visa: false,
    important: false,
    image_url: "javascript:alert(1)",
  },
  { url: "javascript:alert(1)", guid: "bad", title: "Bad link" },
  { url: "https://www.gov.uk/government/news/x", guid: "no-title", title: "" },
];
// New articles without a usable picture are listed for the collector.
assert.deepEqual(
  await one("select public.news_store($1, $2, $3, $4::jsonb)", [job, run, uk.id, JSON.stringify(items)]),
  { added: 2, without_image: ["https://www.gov.uk/government/news/care-workers"] },
);
// The same items again (same links, same ids): nothing new.
assert.deepEqual(
  await one("select public.news_store($1, $2, $3, $4::jsonb)", [job, run, uk.id, JSON.stringify(items)]),
  { added: 0, without_image: [] },
);
// The same link through another source is still one article.
assert.deepEqual(
  await one("select public.news_store($1, $2, $3, $4::jsonb)", [
    job,
    run,
    usa.id,
    JSON.stringify([{ ...items[0], guid: "other-id" }, {
      url: "https://www.uscis.gov/newsroom/f1-fees",
      guid: "us-1",
      title: "USCIS updates fees for F-1 students",
      summary: "New fees are now in effect.",
      published_at: "2026-11-22T10:00:00Z",
      categories: ["visa_fees", "student_visas"],
      change_status: "in_effect",
      student_visa: true,
      important: true,
    }]),
  ]),
  { added: 1, without_image: ["https://www.uscis.gov/newsroom/f1-fees"] },
);

// Pictures found on the pages: only filled where there is none, only
// https, only for that source's articles; the logo is kept too.
assert.equal(
  await one("select public.news_media($1, $2, $3, $4::jsonb, $5)", [job, run, uk.id, JSON.stringify([
    { url: "https://www.gov.uk/government/news/care-workers", image: "https://www.gov.uk/og.png" },
    { url: items[0].url, image: "https://www.gov.uk/replaced.png" },
    { url: "https://www.uscis.gov/newsroom/f1-fees", image: "https://www.gov.uk/wrong-source.png" },
  ]), "https://www.gov.uk/touch.png"]),
  1,
);
assert.equal(
  await one("select public.news_media($1, $2, $3, $4::jsonb, $5)", [job, run, usa.id, JSON.stringify([
    { url: "https://www.uscis.gov/newsroom/f1-fees", image: "data:image/png;base64,AAAA" },
  ]), "http://www.uscis.gov/icon.png"]),
  0,
);
assert.deepEqual(
  (await db.query("select url, image_url from private.news_articles order by url")).rows,
  [
    { url: "https://www.gov.uk/government/news/care-workers", image_url: "https://www.gov.uk/og.png" },
    { url: items[0].url, image_url: "https://www.gov.uk/media/student.jpg" },
    { url: "https://www.uscis.gov/newsroom/f1-fees", image_url: null },
  ],
);
assert.equal(await one("select logo_url from private.news_sources where id = $1", [uk.id]), "https://www.gov.uk/touch.png");
assert.equal(await one("select logo_url from private.news_sources where id = $1", [usa.id]), null);
await fails("select public.news_media($1, $2, $3, '[]'::jsonb)", ["b".repeat(64), run, uk.id], "invalid_job_token");
await fails("select public.news_media($1, $2, $3, '{}'::jsonb)", [job, run, uk.id], "invalid_items");
await db.exec("set role authenticated");
await fails("select public.news_media($1, $2, $3, '[]'::jsonb)", [job, run, uk.id], "permission denied");
await db.exec("reset role");
assert.equal(await one("select count(*)::int from private.news_articles"), 3);
assert.deepEqual(
  (await db.query("select categories from private.news_articles where guid = 'uk-1'")).rows[0].categories,
  ["student_visas", "financial_requirements"],
);

// A failing source is recorded on its own.
const ireland = claimed.find((s) => s.country === "ireland" && s.kind === "official");
await db.query("select public.news_store($1, $2, $3, '[]'::jsonb, 'http_503')", [job, run, ireland.id]);
const health = (await db.query("select last_error, failures, last_success_at from private.news_sources where id = $1", [ireland.id])).rows[0];
assert.equal(health.last_error, "http_503");
assert.equal(health.failures, 1);
assert.equal(health.last_success_at, null);
assert.equal(await one("select last_error from private.news_sources where id = $1", [uk.id]), null);

await db.query("select public.news_finish($1, $2)", [job, run]);
const done = (await db.query("select * from private.news_runs where id = $1", [run])).rows[0];
assert.ok(done.finished_at);
assert.equal(done.sources_ok, 3);
assert.equal(done.sources_failed, 1);
assert.equal(done.added, 3);
await fails("select public.news_store($1, $2, $3, '[]'::jsonb)", [job, run, uk.id], "run_finished");
assert.equal(await one("select public.news_claim($1, $2)", [job, run]), null);

// --- Reading -----------------------------------------------------------
const list = async (token, args = {}) =>
  await one(
    `select public.news_list($1, p_query => $2, p_country => $3, p_category => $4,
       p_saved => $5, p_important => $6, p_before_at => $7, p_before_id => $8, p_limit => $9)`,
    [token, args.q ?? null, args.country ?? null, args.category ?? null, args.saved ?? false,
      args.important ?? false, args.beforeAt ?? null, args.beforeId ?? null, args.limit ?? 30],
  );
let page = await list("team");
assert.deepEqual(page.items.map((a) => a.title), [
  "USCIS updates fees for F-1 students",
  "New rules for care workers",
  "Student visa financial requirement to rise",
]);
const first = page.items[2];
assert.equal(first.source, "UK Visas and Immigration (GOV.UK)");
assert.equal(first.country, "uk");
assert.equal(first.change_status, "announced");
assert.equal(first.effective_date, "2027-07-01");
assert.equal(first.saved, false);
assert.equal(first.image_url, "https://www.gov.uk/media/student.jpg");
assert.equal(first.source_logo, "https://www.gov.uk/touch.png");
assert.equal(page.items[0].image_url, null);
assert.equal(page.items[0].source_logo, null);
assert.equal(first.hidden, undefined, "admin fields are not sent to the team");

assert.deepEqual((await list("team", { q: "financial" })).items.map((a) => a.id), [first.id]);
assert.deepEqual((await list("team", { q: "care" })).items.length, 1);
assert.deepEqual((await list("team", { q: "100% _" })).items.length, 0);
assert.deepEqual((await list("team", { country: "usa" })).items.length, 1);
assert.deepEqual((await list("team", { category: "student_visas" })).items.length, 2);
assert.deepEqual((await list("team", { important: true })).items.length, 2);

// Pages: two at a time, continuing after the last one.
page = await list("team", { limit: 2 });
assert.equal(page.items.length, 2);
assert.equal(page.more, true);
const last = page.items[1];
page = await list("team", { limit: 2, beforeAt: last.published_at, beforeId: last.id });
assert.deepEqual(page.items.map((a) => a.id), [first.id]);
assert.equal(page.more, false);

// Bookmarks are per person.
assert.equal(await one("select public.news_bookmark('team', $1, true)", [first.id]), true);
await one("select public.news_bookmark('team', $1, true)", [first.id]);
assert.deepEqual((await list("team", { saved: true })).items.map((a) => a.id), [first.id]);
assert.equal((await list("admin", { saved: true })).items.length, 0);
await one("select public.news_bookmark('team', $1, false)", [first.id]);
assert.equal((await list("team", { saved: true })).items.length, 0);
await fails("select public.news_bookmark('team', 999999, true)", [], "not_found");

// --- Administration ----------------------------------------------------
const care = (await list("admin", { q: "care" })).items[0];
await one(
  "select public.news_article_update('admin', $1, true, false, 'canada', array['work_rights','immigration_policy'], 'in_effect', '2027-01-01')",
  [care.id],
);
let fixed = (await list("team", { q: "care" })).items[0];
assert.equal(fixed.country, "canada");
assert.deepEqual(fixed.categories, ["work_rights", "immigration_policy"]);
assert.equal(fixed.change_status, "in_effect");
assert.equal(fixed.effective_date, "2027-01-01");
assert.equal(fixed.featured, true);
assert.equal((await list("team", { country: "uk" })).items.length, 1);
let highlights = await one("select public.news_highlights('team')");
assert.equal(highlights[0].id, care.id, "featured first");
// A re-collection of the same item keeps the correction.
const run2 = await one("select public.news_collect_now('admin')");
await db.query("select public.news_store($1, $2, $3, $4::jsonb)", [job, run2, uk.id, JSON.stringify(items)]);
assert.equal((await list("team", { q: "care" })).items[0].country, "canada");
// Hidden: gone for the team, still listed for the admin.
await one("select public.news_article_update('admin', $1, false, true, null, null, null, null)", [care.id]);
assert.equal((await list("team", { q: "care" })).items.length, 0);
assert.equal((await list("admin", { q: "care" })).items[0].hidden, true);
await fails("select public.news_bookmark('team', $1, true)", [care.id], "not_found");
await fails("select public.news_article_update('admin', $1, null, null, 'mars', null, null, null)", [care.id], "invalid_country");
await fails("select public.news_article_update('admin', $1, null, null, null, array['gossip'], null, null)", [care.id], "invalid_category");
// "none" clears a status the collector found.
await one("select public.news_article_update('admin', $1, null, null, null, null, 'none', null)", [first.id]);
assert.equal((await list("team", { q: "financial" })).items[0].change_status, null);

// Sources: a new one starts off and unverified, and can't be turned on
// until a check succeeds; a changed URL needs checking again.
const id = await one(
  "select public.news_source_save('admin', null, 'Study in Australia', 'australia', 'https://example.gov.au/feed.xml', 'en', array[' Student ', 'x', 'visa'], true)",
);
let src = (await db.query("select * from private.news_sources where id = $1", [id])).rows[0];
assert.equal(src.enabled, false);
assert.equal(src.verified_at, null);
assert.deepEqual(src.keywords.sort(), ["student", "visa"]);
await fails(
  "select public.news_source_save('admin', $1, 'Study in Australia', 'australia', 'https://example.gov.au/feed.xml', 'en', null, true)",
  [id],
  "source_not_verified",
);
await fails(
  "select public.news_source_save('admin', null, 'Bad', 'australia', 'http://example.com/feed', 'en', null, false)",
  [],
  "invalid_url",
);
// A picture found on a second story is the site's banner: it is removed
// from both and ignored from then on (the logo is shown instead).
assert.equal(
  await one("select public.news_media($1, $2, $3, $4::jsonb)", [job, run2, uk.id, JSON.stringify([
    { url: "https://www.gov.uk/government/news/care-workers", image: "https://www.gov.uk/media/student.jpg" },
  ])]),
  -1,
);
assert.equal(await one("select count(*)::int from private.news_articles where image_url = 'https://www.gov.uk/media/student.jpg'"), 0);
assert.equal(
  await one("select image_url from private.news_articles where url = 'https://www.gov.uk/government/news/care-workers'"),
  "https://www.gov.uk/og.png",
);
assert.deepEqual(
  await one("select public.news_store($1, $2, $3, $4::jsonb)", [job, run2, uk.id, JSON.stringify([{
    url: "https://www.gov.uk/government/news/banner",
    guid: "uk-3",
    title: "Another story",
    image_url: "https://www.gov.uk/media/student.jpg",
  }])]),
  { added: 1, without_image: ["https://www.gov.uk/government/news/banner"] },
);
assert.equal(
  await one("select public.news_media($1, $2, $3, $4::jsonb)", [job, run2, uk.id, JSON.stringify([
    { url: "https://www.gov.uk/government/news/banner", image: "https://www.gov.uk/media/student.jpg" },
  ])]),
  0,
);
assert.equal(await one("select logo_url from private.news_sources where id = $1", [uk.id]), "https://www.gov.uk/touch.png");
await db.query("select public.news_finish($1, $2)", [job, run2]);
const check = await one("select public.news_collect_now('admin', $1)", [id]);
assert.deepEqual((await one("select public.news_claim($1, $2)", [job, check])).map((s) => s.id), [id]);
await db.query("select public.news_store($1, $2, $3, '[]'::jsonb)", [job, check, id]);
await one(
  "select public.news_source_save('admin', $1, 'Study in Australia', 'australia', 'https://example.gov.au/feed.xml', 'en', null, true)",
  [id],
);
assert.equal(await one("select enabled from private.news_sources where id = $1", [id]), true);
await one(
  "select public.news_source_save('admin', $1, 'Study in Australia', 'australia', 'https://example.gov.au/other.xml', 'en', null, true)",
  [id],
).catch(() => null);
src = (await db.query("select * from private.news_sources where id = $1", [id])).rows[0];
assert.equal(src.url, "https://example.gov.au/feed.xml", "a refused save changes nothing");
assert.equal(src.enabled, true);
await one(
  "select public.news_source_save('admin', $1, 'Study in Australia', 'australia', 'https://example.gov.au/other.xml', 'en', null, false)",
  [id],
);
src = (await db.query("select * from private.news_sources where id = $1", [id])).rows[0];
assert.equal(src.verified_at, null);
assert.equal(src.enabled, false);

const admin = await one("select public.news_sources('admin')");
assert.equal(admin.sources.length, 33);
assert.ok(admin.runs.length >= 2);
assert.equal(admin.sources.find((s) => s.id === ireland.id).last_error, "http_503");
assert.equal(admin.sources.filter((s) => s.kind === "news").length, 20);

// News outlets: shown as news, never with a status, a date or the
// "important" flag (whatever is sent); filed under the destination the
// story is about when the collector found one.
const pie = claimed.find((s) => s.url === "https://thepienews.com/feed/");
assert.equal(pie.kind, "news");
assert.equal(pie.country, "international");
const newsRun = await one("insert into private.news_runs(trigger) values ('manual') returning id");
assert.deepEqual(
  await one("select public.news_store($1, $2, $3, $4::jsonb)", [job, newsRun, pie.id, JSON.stringify([
    {
      url: "https://thepienews.com/uk-fees",
      guid: "pie-1",
      title: "UK student visa fee to rise; Chevening scholarships open",
      summary: "From April.",
      categories: ["visa_fees", "scholarships"],
      change_status: "announced",
      effective_date: "2027-04-01",
      important: true,
      country: "uk",
    },
    { url: "https://thepienews.com/caps", guid: "pie-2", title: "Agents in Nairobi on caps", country: "mars" },
  ])]),
  { added: 2, without_image: ["https://thepienews.com/uk-fees", "https://thepienews.com/caps"] },
);
assert.deepEqual(
  (await db.query(
    "select url, country, change_status, effective_date, important, categories from private.news_articles where source_id = $1 order by url",
    [pie.id],
  )).rows,
  [
    { url: "https://thepienews.com/caps", country: "international", change_status: null, effective_date: null, important: false, categories: [] },
    { url: "https://thepienews.com/uk-fees", country: "uk", change_status: null, effective_date: null, important: false, categories: ["visa_fees", "scholarships"] },
  ],
);
const byKind = async (kind, country = null) =>
  (await one("select public.news_list('team', p_kind => $1, p_country => $2)", [kind, country])).items;
assert.deepEqual((await byKind("news")).map((a) => `${a.source_kind}: ${a.title}`).sort(), [
  "news: Agents in Nairobi on caps",
  "news: UK student visa fee to rise; Chevening scholarships open",
]);
assert.ok((await byKind("official")).every((a) => a.source_kind === "official"));
assert.ok((await byKind("official")).length > 0);
assert.deepEqual((await byKind(null, "international")).map((a) => a.title), ["Agents in Nairobi on caps"]);
assert.equal(
  (await one("select public.news_highlights('team')")).filter((a) => a.source_kind === "news").length,
  0,
  "news reports are never highlighted as important changes",
);
// Admins can file a story under Kenya, and mark a source as news.
const capsId = await one("select id from private.news_articles where url = 'https://thepienews.com/caps'");
await one("select public.news_article_update('admin', $1, null, null, 'kenya', array['scholarships'], null, null)", [capsId]);
assert.equal((await byKind(null, "kenya")).map((a) => a.id).includes(capsId), true);
const outlet = await one(
  "select public.news_source_save('admin', null, 'Example News', 'kenya', 'https://news.example.co.ke/feed', 'en', array['visa'], false, 'news')",
);
assert.equal(await one("select kind from private.news_sources where id = $1", [outlet]), "news");
await fails(
  "select public.news_source_save('admin', null, 'Bad kind', 'kenya', 'https://bad.example/feed', 'en', null, false, 'blog')",
  [],
  "invalid_kind",
);

// An admin can give a limited account the News page.
const pages = await one("select public.admin_set_user_pages('admin', 3, array['home','news','made_up'])");
assert.deepEqual(pages.pages, ["home", "news"]);
assert.ok((await list("limited")).items.length > 0);

// --- Breaking stories; the United States dropped ------------------------
await db.exec(
  readFileSync("supabase/migrations/20261130190000_news_breaking_no_usa.sql", "utf8"),
);
assert.equal(await one("select count(*)::int from private.news_sources where country = 'usa'"), 0);
assert.equal(
  await one("select count(*)::int from private.news_articles where coalesce(country_override, country) = 'usa'"),
  0,
);
assert.equal((await list("team", { country: "usa" })).items.length, 0);
await fails(
  "select public.news_source_save('admin', null, 'US feed', 'usa', 'https://us.example/feed', 'en', null, false, 'news')",
  [],
  "check",
);
await fails(
  "select public.news_article_update('admin', $1, null, null, 'usa', null, null, null)",
  [capsId],
  "invalid_country",
);
const run3 = await one("insert into private.news_runs(trigger) values ('manual') returning id");
const recent = new Date(Date.now() - 3600_000).toISOString();
const old = new Date(Date.now() - 10 * 86400_000).toISOString();
assert.deepEqual(
  await one("select public.news_store($1, $2, $3, $4::jsonb)", [job, run3, pie.id, JSON.stringify([
    // About the US only: skipped.
    { url: "https://thepienews.com/us-f1", guid: "pie-us", title: "US pauses F-1 visa interviews",
      categories: ["student_visas", "immigration_policy"], student_visa: true, country: "usa", published_at: recent },
    // Breaking: recent, student visas and money.
    { url: "https://thepienews.com/uk-threshold", guid: "pie-3", title: "UK financial threshold rises for students",
      categories: ["student_visas", "financial_requirements"], student_visa: true, country: "uk", published_at: recent },
    // Recent, but only about universities: not breaking.
    { url: "https://thepienews.com/rankings", guid: "pie-4", title: "University rankings out",
      categories: ["university_updates"], country: "uk", published_at: recent },
    // About fees, but too old to be breaking.
    { url: "https://thepienews.com/old-fee", guid: "pie-5", title: "Old visa fee story",
      categories: ["visa_fees"], country: "canada", published_at: old },
  ])]),
  { added: 3, without_image: [
    "https://thepienews.com/uk-threshold", "https://thepienews.com/rankings", "https://thepienews.com/old-fee",
  ] },
);
highlights = await one("select public.news_highlights('team')");
const why = Object.fromEntries(highlights.map((a) => [a.title, a.highlight]));
assert.equal(why["UK financial threshold rises for students"], "breaking");
assert.equal(why["University rankings out"], undefined);
assert.equal(why["Old visa fee story"], undefined);
assert.equal(why["US pauses F-1 visa interviews"], undefined);
const ranks = { featured: 1, important: 2, breaking: 3 };
assert.deepEqual(
  highlights.map((a) => ranks[a.highlight]),
  highlights.map((a) => ranks[a.highlight]).slice().sort(),
  "featured, then important, then breaking",
);
assert.ok(highlights.length <= 8);

// An effective date can be set, left alone and taken off again.
await db.exec(
  readFileSync("supabase/migrations/20270210090000_news_date_leave_told.sql", "utf8").split("create or replace function public.leave_cancel")[0],
);
const dated = async (d) => {
  await one("select public.news_article_update('admin', $1, null, null, null, null, null, $2::date)", [capsId, d]);
  return one("select effective_date::text from private.news_articles where id = $1", [capsId]);
};
assert.equal(await dated("2027-03-01"), "2027-03-01");
assert.equal(await dated(null), "2027-03-01");
assert.equal(await dated("-infinity"), null);
await fails("select public.news_article_update('team', $1, null, null, null, null, null, '-infinity')", [capsId], "admin_required");

console.log("news_sql_test: all checks passed");
