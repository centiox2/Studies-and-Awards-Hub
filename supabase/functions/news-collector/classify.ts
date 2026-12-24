// Sorting collected items into the News Centre's categories, and noting
// policy changes. Rules only (no AI): every label can be traced back to
// words in the official source, and admins can correct any of them.

export type Category =
  | "student_visas"
  | "immigration_policy"
  | "visa_fees"
  | "financial_requirements"
  | "work_rights"
  | "university_updates"
  | "scholarships";

export type ChangeStatus = "proposed" | "announced" | "in_effect";

export interface Classified {
  categories: Category[];
  studentVisa: boolean;
  changeStatus: ChangeStatus | null;
  effectiveDate: string | null;
  important: boolean;
}

const rules: Record<Category, RegExp> = {
  student_visas:
    /\b(student visas?|study permits?|student route|graduate route|international students?|students? (visa|permit)|f-1|j-1|m-1|subclass 500|subclass 485|confirmation of acceptance|\bCAS\b|stamp 2|studierende|studium|studienvisum|studenten)/i,
  immigration_policy:
    /\b(immigration (rules|policy|system|levels|plan)|statement of changes|migration (strategy|program|policy)|legislation|regulations?|white paper|new rules|policy|reform|residence permits?|irish residence permit|\bIRP\b|registration renewals?|visa (requirements?|processing|applications?|rules)|einwanderung|zuwanderung|gesetz|aufenthaltsgesetz|migrationspolitik)/i,
  visa_fees:
    /\b(fees?|charges?|health surcharge|ihs|application cost|price increase|gebühr(en)?|kosten)\b/i,
  financial_requirements:
    /\b(financial requirements?|proof of funds|maintenance (funds|requirement)|cost[- ]of[- ]living|funds requirement|bank statements?|blocked account|financial capacity|sperrkonto|finanzierungsnachweis|lebensunterhalt)/i,
  work_rights:
    /\b(work rights|work permits?|post-graduation work|pgwp|working hours|hours (a|per) week|right to work|optional practical training|\bopt\b|employment|skilled worker|work visa|arbeitserlaubnis|beschäftigung|fachkräfte|arbeitsmarkt)/i,
  university_updates:
    /\b(universit(y|ies)|colleges?|institutions?|education providers?|designated learning|\bdli\b|sponsor licen[cs]e|student sponsors?|hochschulen?|universität(en)?)/i,
  scholarships:
    /\b(scholarships?|bursar(y|ies)|fully[- ]funded|tuition waivers?|chevening|fulbright|commonwealth scholarships?|mastercard foundation|\bdaad\b|stipendi(um|en))/i,
};

// Where a news story is about, when it names one destination only.
const destinations: Record<string, RegExp> = {
  uk:
    /\b(UK|U\.K\.|United Kingdom|Britain|British|England|Scotland|Wales|Home Office|UKVI|Graduate Route)\b/,
  canada: /\b(Canada|Canadian|IRCC|study permits?|PGWP)\b/i,
  australia: /\b(Australia|Australian)\b/i,
  usa: /\b(US|U\.S\.|USA|United States|America|American|USCIS|F-1|OPT|H-1B)\b/,
  germany: /\b(Germany|German|Deutschland|DAAD|BAMF)\b/i,
  ireland: /\b(Ireland|Irish)\b/i,
  new_zealand: /\b(New Zealand|NZ|Kiwi)\b/,
};

/** The one destination country a story names, or null (none or several). */
export function destination(title: string, summary: string): string | null {
  const text = `${title}. ${summary}`;
  const found = Object.keys(destinations).filter((c) =>
    destinations[c].test(text)
  );
  return found.length === 1 ? found[0] : null;
}

const inEffect =
  /\b(now in (effect|force)|(has|have) come into (effect|force)|came into (effect|force)|took effect|takes effect (today|immediately|now)|effective immediately|in force from today|are now (open|live|required|in place)|is now (open|live|required|in place)|ist in kraft|sind in kraft|gilt ab sofort)\b/i;
const proposed =
  /\b(propos(ed|es|al|als)|consultation|plans? to|intends? to|draft|white paper|considering|could change|entwurf|geplant|plant|vorgeschlagen)\b/i;
const announced =
  /\b(will (come into|take effect|apply|be (introduced|increased|raised|reduced|required)|increase|change|rise|introduce|open|close|end|start)|from \d{1,2} [a-z]+ \d{4}|coming into (force|effect)|to take effect|announc(ed|es|ement)|new rules|tritt .{0,40}in kraft|ab dem)\b/i;

const monthNames: Record<string, number> = {
  january: 1,
  february: 2,
  march: 3,
  april: 4,
  may: 5,
  june: 6,
  july: 7,
  august: 8,
  september: 9,
  october: 10,
  november: 11,
  december: 12,
  januar: 1,
  februar: 2,
  märz: 3,
  mai: 5,
  juni: 6,
  juli: 7,
  oktober: 10,
  dezember: 12,
};

function isoDate(day: number, month: number, year: number): string | null {
  const date = new Date(Date.UTC(year, month - 1, day));
  if (
    date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 ||
    date.getUTCDate() !== day || year < 2020 || year > 2040
  ) return null;
  return date.toISOString().slice(0, 10);
}

/**
 * A date the source gives for when a change applies ("from 1 July 2026",
 * "effective March 3, 2027", "ab dem 1. März 2027"). Null unless one is
 * stated next to such words; dates are never guessed.
 */
export function effectiveDate(text: string): string | null {
  const lead =
    "(?:from|on|effective|starting|start(?:s|ing)? on|comes? into (?:force|effect) on|takes? effect on|ab dem|ab|zum|am)";
  const dayFirst = new RegExp(
    `\\b${lead}\\s+(\\d{1,2})\\.?\\s+([a-zä]+)\\s+(\\d{4})`,
    "i",
  );
  const monthFirst = new RegExp(
    `\\b${lead}\\s+([a-z]+)\\s+(\\d{1,2}),?\\s+(\\d{4})`,
    "i",
  );
  const a = text.match(dayFirst);
  if (a) {
    const month = monthNames[a[2].toLowerCase()];
    if (month) return isoDate(Number(a[1]), month, Number(a[3]));
  }
  const b = text.match(monthFirst);
  if (b) {
    const month = monthNames[b[1].toLowerCase()];
    if (month) return isoDate(Number(b[2]), month, Number(b[3]));
  }
  return null;
}

/** True when the item mentions one of the source's keywords (or it has none). */
export function relevant(text: string, keywords: string[] | null): boolean {
  if (!keywords || keywords.length === 0) return true;
  const lower = text.toLowerCase();
  return keywords.some((k) => lower.includes(k.toLowerCase()));
}

/**
 * News reports mention "fees" for all sorts of things (a university's fee
 * structure); for them a fee must be about visas or applications.
 */
const newsVisaFees =
  /\b(health surcharge|ihs|(visa|application|permit|immigration|citizenship|passport|biometrics?|processing|filing)[- ](fees?|charges?|costs?)|(fees?|charges?) (for|on) (student )?(visas?|applications?|permits?)|onshore charge|visa applicants?)\b/i;

export function classify(
  title: string,
  summary: string,
  news = false,
): Classified {
  const text = `${title}. ${summary}`;
  const categories = (Object.keys(rules) as Category[]).filter((c) =>
    c === "visa_fees" && news ? newsVisaFees.test(text) : rules[c].test(text)
  );
  const studentVisa = categories.includes("student_visas");
  // A status only for items about rules, fees, money or work, so a press
  // release that merely "announces" an event isn't labelled a change.
  const policyLike = categories.some((c) => c !== "university_updates");
  let changeStatus: ChangeStatus | null = null;
  if (policyLike) {
    if (inEffect.test(text)) changeStatus = "in_effect";
    else if (proposed.test(text)) changeStatus = "proposed";
    else if (announced.test(text)) changeStatus = "announced";
  }
  const date = changeStatus ? effectiveDate(text) : null;
  const important = changeStatus !== null &&
    (studentVisa ||
      categories.some((c) =>
        c === "visa_fees" || c === "financial_requirements" ||
        c === "work_rights"
      ));
  return {
    categories,
    studentVisa,
    changeStatus,
    effectiveDate: date,
    important,
  };
}
