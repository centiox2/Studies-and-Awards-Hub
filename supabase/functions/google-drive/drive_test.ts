import {
  authUrl,
  cleanName,
  decodeUpload,
  donePage,
  driveIdFrom,
  exportAs,
  fileIdFrom,
  folderMime,
  fromAirtable,
  guessDestination,
  isDriveId,
  item,
  linkable,
  maxUpload,
  nameMatches,
  namesUnder,
  quoted,
  words,
  riskyFileName,
  visibleInClients,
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

Deno.test("a pasted Drive link or id gives the folder id", () => {
  const id = "1AbCdEfGhIjKlMnOpQ";
  assertEquals(driveIdFrom(id), id);
  assertEquals(driveIdFrom(` https://drive.google.com/drive/folders/${id}?usp=sharing `), id);
  assertEquals(driveIdFrom(`https://drive.google.com/drive/u/1/folders/${id}`), id);
  assertEquals(driveIdFrom(`https://drive.google.com/open?id=${id}`), id);
  assertEquals(driveIdFrom(`https://evil.example.com/folders/${id}`), null);
  assertEquals(driveIdFrom(`http://drive.google.com/drive/folders/${id}`), null);
  assertEquals(driveIdFrom("Clients/UK"), null);
  assertEquals(driveIdFrom(42), null);
});

Deno.test("the visa check reads names a few folders down, with their folders", async () => {
  const tree: Record<string, { id: string; name: string; folder: boolean }[]> = {
    root: [
      { id: "a", name: "Passport.pdf", folder: false },
      { id: "f1", name: "Bank", folder: true },
    ],
    f1: [
      { id: "b", name: "March.pdf", folder: false },
      { id: "f2", name: "Old", folder: true },
    ],
    f2: [{ id: "f3", name: "Older", folder: true }],
    f3: [{ id: "f4", name: "Oldest", folder: true }],
    f4: [{ id: "c", name: "too-deep.pdf", folder: false }],
  };
  const list = (id: string) =>
    Promise.resolve((tree[id] ?? []).map((i) => ({ ...i, mime: "", size: 0, modified: null })));
  assertEquals(await namesUnder("root", list), ["Passport.pdf", "Bank/March.pdf"]);
  assertEquals(await namesUnder("root", list, 3, 1), ["Passport.pdf"]);
});

Deno.test("program and script files are refused, documents are not", () => {
  for (const bad of ["setup.exe", "Offer letter.pdf.exe", "x.EXE", "run.bat",
    "a.lnk", "page.hta", "evil.exe.", "evil.exe . ", "s.ps1", "m.msi", "k.js", "a.docm", "B.XLSM", "p.html", "l.svg",
    "evil.exe\u00a0", "evil.exe\u200b", "evil.exe\u3000.", "run.py", "app.jnlp", "data.accdb",
    "office.rdp", "prices.iqy", "Budget.SLK", "x.searchconnector-ms"]) {
    assertEquals([bad, riskyFileName(bad)], [bad, true]);
  }
  for (const ok of ["Passport.pdf", "photo.JPG", "budget.xlsx", "letter.docx",
    "notes.txt", "noext", "", "archive.zip", "exe"]) {
    assertEquals([ok, riskyFileName(ok)], [ok, false]);
  }
});

Deno.test("a pasted Drive or Docs link gives the file's id", () => {
  const id = "1AbCdEfGhIjKlMnOpQrStUv";
  assertEquals(fileIdFrom(id), id);
  assertEquals(fileIdFrom(`https://drive.google.com/file/d/${id}/view?usp=sharing`), id);
  assertEquals(fileIdFrom(`https://docs.google.com/document/d/${id}/edit`), id);
  assertEquals(fileIdFrom(`https://docs.google.com/spreadsheets/d/${id}`), id);
  assertEquals(fileIdFrom(`https://drive.google.com/open?id=${id}`), id);
  assertEquals(fileIdFrom(`http://drive.google.com/file/d/${id}/view`), null);
  assertEquals(fileIdFrom(`https://drive.google.com.evil.io/file/d/${id}/view`), null);
  assertEquals(fileIdFrom(`https://evil.io/file/d/${id}/view`), null);
  assertEquals(fileIdFrom("not a link"), null);
  assertEquals(fileIdFrom(42), null);
});

Deno.test("inside the clients folder only the way to your own clients shows", () => {
  const items = [{ id: "dest-a" }, { id: "dest-b" }, { id: "client-1" }];
  const way = new Set(["dest-a", "client-1"]);
  assertEquals(visibleInClients(items, false, way).map((i) => i.id), ["dest-a", "client-1"]);
  assertEquals(visibleInClients(items, true, new Set()).length, 3);
  assertEquals(visibleInClients(items, false, new Set()), []);
});

Deno.test("only files that open here can be linked", () => {
  assert(linkable("application/pdf"));
  assert(linkable("image/jpeg"));
  assert(linkable("application/vnd.google-apps.document"));
  assert(linkable("application/vnd.google-apps.spreadsheet"));
  assertFalse(linkable("application/vnd.google-apps.form"));
  assertFalse(linkable("application/vnd.google-apps.folder"));
  assertFalse(linkable("application/vnd.google-apps.shortcut"));
});

Deno.test("only Airtable's own addresses are fetched for its files", () => {
  assert(fromAirtable("https://v5.airtableusercontent.com/v3/u/1/a.pdf"));
  assert(fromAirtable("https://dl.airtable.com/.attachments/x/y.pdf"));
  for (
    const other of [
      "http://v5.airtableusercontent.com/a.pdf",
      "https://airtableusercontent.com.example.com/a.pdf",
      "https://notairtable.com/a.pdf",
      "https://127.0.0.1/a.pdf",
      "file:///etc/passwd",
      "",
      null,
    ]
  ) assertFalse(fromAirtable(other));
});
