import {
  authUrl,
  cleanName,
  decodeUpload,
  donePage,
  exportAs,
  folderMime,
  guessDestination,
  isDriveId,
  item,
  maxUpload,
  nameMatches,
  quoted,
  words,
} from "./drive.ts";

function assert(ok: boolean) {
  if (!ok) throw new Error("Assertion failed");
}
function assertFalse(ok: boolean) {
  assert(!ok);
}
function assertEquals(actual: unknown, expected: unknown) {
  const a = JSON.stringify(actual);
  const b = JSON.stringify(expected);
  if (a !== b) throw new Error(`Expected ${b}, got ${a}`);
}

Deno.test("the sign-in link asks for Drive, a lasting key, and carries the code", () => {
  const u = new URL(authUrl("cid", "https://x.supabase.co/functions/v1/google-drive/callback", "abc"));
  assertEquals(u.host, "accounts.google.com");
  assertEquals(u.searchParams.get("scope"), "https://www.googleapis.com/auth/drive");
  assertEquals(u.searchParams.get("access_type"), "offline");
  assertEquals(u.searchParams.get("prompt"), "consent");
  assertEquals(u.searchParams.get("state"), "abc");
  assertEquals(
    u.searchParams.get("redirect_uri"),
    "https://x.supabase.co/functions/v1/google-drive/callback",
  );
});

Deno.test("search values are escaped", () => {
  assertEquals(quoted("O'Brien"), "'O\\'Brien'");
  assertEquals(quoted("a\\b"), "'a\\\\b'");
});

Deno.test("Drive ids", () => {
  assert(isDriveId("1AbC-d_EfGhIjK"));
  assertFalse(isDriveId("short"));
  assertFalse(isDriveId("abc' or 'x'='x"));
  assertFalse(isDriveId(42));
});

Deno.test("folder names match a client by every word of the name", () => {
  assertEquals(words("José  O'Brien-Smith"), ["jose", "o", "brien", "smith"]);
  assert(nameMatches("BRIAN SAMPLE - Canada 2026", "Brian Sample"));
  assert(nameMatches("Sample, Brian", "Brian Sample"));
  assertFalse(nameMatches("Brian Otieno", "Brian Sample"));
  assertFalse(nameMatches("Anything", ""));
});

Deno.test("a destination is guessed from the department only when one fits", () => {
  const d = [{ name: "Australia" }, { name: "Canada" }, { name: "UK" }];
  assertEquals(guessDestination("Application- Australia", d)?.name, "Australia");
  assertEquals(guessDestination("Application-UK", d)?.name, "UK");
  assertEquals(guessDestination("Visa", d), null);
  assertEquals(guessDestination("", d), null);
});

Deno.test("names are cleaned for Drive", () => {
  assertEquals(cleanName("  a/b\\c\n d  "), "a b c d");
  assertEquals(cleanName(null), "");
  assertEquals(cleanName("x".repeat(300)).length, 200);
});

Deno.test("Google Docs are sent as PDF, files as they are", () => {
  assertEquals(exportAs("application/vnd.google-apps.document"), "application/pdf");
  assertEquals(exportAs("application/pdf"), null);
  assertEquals(exportAs(folderMime), null);
});

Deno.test("uploads: base64, not empty, not too big", () => {
  assertEquals(decodeUpload(btoa("hello")), new TextEncoder().encode("hello"));
  assertEquals(decodeUpload(""), null);
  assertEquals(decodeUpload("***"), null);
  assertEquals(decodeUpload("A".repeat(Math.ceil(maxUpload / 3) * 4 + 8)), null);
});

Deno.test("items", () => {
  const f = item({ id: "abcdefghijk", name: "a", mimeType: folderMime, size: "12" });
  assert(f.folder);
  assertEquals(f.size, 12);
  assertEquals(f.modified, null);
});

Deno.test("the browser page escapes what it shows", () => {
  const page = donePage(true, "<b>x</b>");
  assert(page.includes("&#60;b&#62;x"));
  assertFalse(page.includes("<b>x"));
});
