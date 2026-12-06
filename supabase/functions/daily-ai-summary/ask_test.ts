import { answerQuestion, askFigures, validateAnswer } from "./ask.ts";
import { ReportGenerationError } from "./generate.ts";

function assert(value: boolean, message = "assertion failed") {
  if (!value) throw new Error(message);
}

const figures = {
  date: "2026-12-06",
  revenue: { today_cents: 1500000, month_net_cents: 39780000, currency: "KSh" },
  applications: {
    total: 37,
    with_offer: 20,
    by_status: { "On hold": 3, "Visa Granted": 2 },
    updates_today: { statuses_changed: 4, secret_note: "Private Client" },
  },
  staff: { active: 6, total: 8, activity: [{ name: "Private Person" }] },
  daily_reports: { open: 12, overdue: 2, by_status: { blocked: 1 } },
  team_todo: { open: 5, done: 9 },
  students: {
    total: 40,
    quiet: 12,
    quiet_days: 30,
    by_stage: { active: 20, hold: 10, granted: 6, closed: 4 },
    by_contact: [{ contact: "Private Contact", total: 9 }],
  },
  daily_reports_people: [{ name: "Private Reporter", open: 6 }],
  template_facts: { assignees: ["Private Assignee"] },
};

const job = {
  model: "gemini-test",
  key: "unit-test-key-never-log",
  question: "How many students are on hold?",
  figures,
};

const reply = (body: unknown, finishReason = "STOP") =>
  Response.json({
    candidates: [{
      finishReason,
      content: { parts: [{ text: JSON.stringify(body) }] },
    }],
  });

Deno.test("only known counts reach Gemini: no names, notes or lists of people", () => {
  const input = JSON.stringify(askFigures(figures));
  assert(!input.includes("Private"), input);
  assert(!input.includes("by_contact") && !input.includes("activity"));
  const clean = askFigures(figures) as Record<string, Record<string, unknown>>;
  assert(clean.student_tracker.quiet === 12);
  assert((clean.student_tracker.by_stage as Record<string, number>).hold === 10);
  assert(clean.revenue.today_amount === 15000);
  assert(
    (clean.applications.by_status as Record<string, number>)["On hold"] === 3,
  );
});

Deno.test("no revenue is sent when the database left it out", () => {
  const { revenue: _revenue, ...rest } = figures;
  assert(!("revenue" in askFigures(rest)));
});

Deno.test("answers from the figures and keeps the key out of the request body", async () => {
  let body = "";
  let key = "";
  const answer = await answerQuestion(job, (_url, init) => {
    body = String(init?.body);
    key = new Headers(init?.headers).get("x-goog-api-key") ?? "";
    return Promise.resolve(
      reply({ answer: "10 students are on hold.", basis: ["by_stage.hold"] }),
    );
  });
  assert(answer.answer === "10 students are on hold.");
  assert(answer.basis.length === 1);
  assert(key === job.key);
  assert(!body.includes(job.key) && !body.includes("Private"));
  assert(body.includes("How many students are on hold?"));
});

Deno.test("retries one temporary overload, then gives a safe error", async () => {
  let calls = 0;
  try {
    await answerQuestion(job, () => {
      calls++;
      return Promise.resolve(new Response("busy", { status: 503 }));
    }, () => Promise.resolve());
    throw new Error("expected failure");
  } catch (error) {
    assert(error instanceof ReportGenerationError);
    assert(
      (error as ReportGenerationError).code ===
        "gemini_temporarily_unavailable",
    );
  }
  assert(calls === 2);
});

Deno.test("quota and rejected keys are not retried", async () => {
  for (const [status, code] of [[429, "gemini_quota_exceeded"], [403, "gemini_key_rejected"]] as const) {
    let calls = 0;
    try {
      await answerQuestion(job, () => {
        calls++;
        return Promise.resolve(new Response("no", { status }));
      }, () => Promise.resolve());
      throw new Error("expected failure");
    } catch (error) {
      assert((error as ReportGenerationError).code === code);
    }
    assert(calls === 1);
  }
});

Deno.test("malformed, empty or cut-off answers are never stored", async () => {
  for (
    const response of [
      () => reply({ basis: [] }),
      () => reply({ answer: "  ", basis: [] }),
      () => reply({ answer: "x".repeat(1501), basis: [] }),
      () => reply({ answer: "Fine", basis: [] }, "MAX_TOKENS"),
    ]
  ) {
    try {
      await answerQuestion(job, () => Promise.resolve(response()));
      throw new Error("expected failure");
    } catch (error) {
      assert(error instanceof ReportGenerationError);
    }
  }
});

Deno.test("bad model names and questions are refused before any request", async () => {
  for (
    const bad of [
      { ...job, model: "other-model" },
      { ...job, question: "hi" },
      { ...job, question: "x".repeat(301) },
    ]
  ) {
    let called = false;
    try {
      await answerQuestion(bad, () => {
        called = true;
        return Promise.resolve(reply({ answer: "x", basis: [] }));
      });
      throw new Error("expected failure");
    } catch (error) {
      assert(error instanceof ReportGenerationError);
    }
    assert(!called);
  }
});

Deno.test("validateAnswer trims and drops unusable basis items", () => {
  const clean = validateAnswer({
    answer: " Two. ",
    basis: ["a", 3, "", "b".repeat(201), " c "],
    extra: "dropped",
  });
  assert(clean.answer === "Two.");
  assert(JSON.stringify(clean.basis) === '["a","c"]');
  assert(!("extra" in clean));
});
