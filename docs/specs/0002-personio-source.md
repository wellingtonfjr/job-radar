# 0002 Personio source

- **Status:** Draft
- **Issue:** #66 (Recruitee shipped; Teamtailor is [0001](0001-teamtailor-source.md))
- **Owner:** @wellingtonfjr

## Problem

Personio is the HR suite of many small and mid-sized German and European
employers, and its recruiting module publishes each company's career page
at `{company}.jobs.personio.de`. Their roles reach job-radar today only
through job boards (mostly Arbeitnow), so "Apply" leads to the board,
closing depends on the board's feed, and roles the boards skip are missing.
A Personio posting link inside a description is already recognized as a
direct posting (`backend/src/resolve/postingUrls.ts`,
`[\w-]+\.jobs\.personio\.(de|com)/job/\d+`), but we never read Personio
boards themselves.

The evidence below (Dec 17, 2026) says the source works technically and is
allowed, but its yield for this product is small: across 8 tech employers,
94 open roles are in Personio's `it_software` category, and only 10 of
them were created in the last 60 days, so only those would survive the
listing age cap (`MAX_LISTING_AGE_DAYS` in `ingestion/pipeline.ts`).
Almost all are German-language roles located in Germany. See "Is it worth
it" at the end.

## Evidence

Gathered with `curl` (User-Agent `job-radar-research`, about one request
a second, 58 requests in total) on Dec 17, 2026.

**Terms.**

- Personio documents the feed publicly as part of its Recruiting API:
  "Current open job postings can be retrieved in XML format under
  myaccount.jobs.personio.de/xml"
  (https://developer.personio.de/docs/retrieving-open-job-positions). It
  needs no key and no developer account.
- `robots.txt` on the career hosts is `User-agent: *` / `Allow: /`
  (https://personio.jobs.personio.de/robots.txt, same on `.com`).
- The Marketplace Terms and API Use Policy
  (https://developer.personio.de/docs/tos-api-security-1,
  https://developer.personio.de/page/api-security-policy-and-api-use-policy)
  govern the authenticated API and Marketplace partners. The only usage
  rule found is "reasonable request volume" (no exceeding rate limits). No
  clause forbids aggregating the public career feed. The `personio.com`
  website itself sits behind a Vercel bot check (429 to curl), so its
  general website terms couldn't be read by script: open question 1.
- Conclusion: nothing found forbids it; the feed is documented for exactly
  this kind of integration. Not a blocker, but a person should read the
  website terms once (open question 1) before approval.

**Endpoint behavior.**

| Case | Response |
| --- | --- |
| Board with roles | `200`, `text/xml`, root `<workzag-jobs>` with `<position>` children, closed by `</workzag-jobs>` |
| Board with no roles (tado, tng, celus) | `200`, `<workzag-jobs>` with nothing inside, closed |
| Unknown board (17 probes, e.g. `deepl`, `helsing`) | `404`, `text/html` "Page Not Found" |
| `.jobs.personio.com/xml` (zollsoft) | Same 66 positions; only `applyUrl` changes host to `.com` |
| `?language=en` (codecentric) | Same 15 positions, but **every description dropped** (no translation): don't send it |
| Headers | CloudFront, `cache-control: public, s-maxage=3600`; no rate-limit headers, no bot wall, no redirects seen |

**Feed contents** (386 positions across 11 boards):

- `id`: numeric, looks like one global sequence (`2919702`, `2844733`…).
  **No id repeats across boards** (386 ids, 0 collisions).
- `name` (title), `office`, `additionalOffices/office`, `department`,
  `subcompany`, `recruitingCategory`, `employmentType` (`permanent`,
  `temporary`, `fixed_term`, `intern`, `trainee`, `working_student`,
  `freelance`), `schedule` (`full-time`, `part-time`, `full-or-part-time`),
  `seniority`, `yearsOfExperience`, `keywords` (comma-separated), `occupation`,
  `occupationCategory` (e.g. `it_software`, `engineering`),
  `createdAt` (ISO 8601 with offset), `applyUrl`
  (`https://{token}.jobs.personio.de/job/{id}`, present on all 386).
- Descriptions: `jobDescriptions/jobDescription` blocks (`name` +
  CDATA HTML `value`), plus `jobDescriptionCombined` (the same blocks
  joined in one CDATA). Bodies are large because of inline styles: zollsoft
  is 1.17 MB for 66 positions.
- `salaryInformation` (11 of 386): `min`, `max`, `currencyCode`, `type`
  (`yearly`, `hourly`).
- No remote flag. Remote and hybrid show up only as pseudo-office names:
  `office` = `Remote` (clark) or `Hybrid` (codecentric, liquam).
- **Personio's own board has no descriptions** (`<jobDescriptions></jobDescriptions>`
  on all 70 positions, no `jobDescriptionCombined`): open question 2.
- `createdAt` is the creation date, not the last republish: evergreen roles
  still open carry dates from 2018 to 2021. With the 60-day listing cap,
  most of a board's roles are never stored (see the seed table).

**Completeness.** The career page lists the same postings as the feed:
codecentric 15 job links in the HTML and 15 positions in the XML; zollsoft
66 and 66. The feed has no paging parameter and returned up to 132
positions (pmX) in one response.

**Seed list** (employer boards only; checked by hand on Dec 17, 2026).
"IT" is positions with `occupationCategory` `it_software`; "IT < 60 d" is
those created after Oct 18, 2026, i.e. what would be stored today.

| Token | Company | What it does | Positions | IT | IT < 60 d |
| --- | --- | --- | --- | --- | --- |
| `zollsoft` | zollsoft | Medical practice software (tomedo) | 66 | 30 | 2 |
| `its-gruppe` | ITS Gruppe | IT and GIS software for utilities | 40 | 21 | 4 |
| `codecentric` | codecentric | Software development and IT consulting (own staff) | 15 | 14 | 1 |
| `synaforce-gmbh` | synaforce | IT services and software | 22 | 11 | 0 |
| `consense-gmbh` | consense | Management-system software | 12 | 7 | 1 |
| `de-group` | de-group | Custom software for manufacturing | 10 | 9 | 0 |
| `ottonova` | ottonova | Digital health insurer | 10 | 1 | 1 |
| `clark` | CLARK | Insurtech | 7 | 1 | 1 |

Left out: `personio` (70 positions, 15 engineering titles, all fresh, but
no descriptions; open question 2), `pmx` (65 of 132 positions are
`temporary` and subcompanies include staffing entities: likely labor
leasing, so treated as an agency), `bright-consulting` (staff on client
projects, treated as an agency), `liquam` (2 positions), and the empty
boards `tado`, `tng`, `celus`.

## Goals

- Read each listed company's Personio board in full, twice a day, like the
  other ATS sources: complete feed, direct apply, accurate closing.
- A seed list of companies in `companies.ts`, employer boards only.

## Non-goals

- **Discovery** of Personio boards by company name
  (`backend/src/resolve/atsDiscovery.ts`). Follow-up spec, if the curated
  list shows the source is worth it. Unknown boards answer 404, so it would
  be feasible.
- **Accuracy verifier** for Personio postings
  (`backend/src/accuracy/verify.ts`). Follow-up; until then Personio roles
  are drawn by the audit and count as `unknown`, never as open (as Workable
  and Recruitee today).
- **Custom career domains** and the `.jobs.personio.com` host. Only
  `https://{token}.jobs.personio.de/xml` is read; it serves the same
  positions. Posting links published on `.com` are still recognized by
  `postingUrls.ts` (unchanged).
- **Translations.** No `language` parameter (it drops untranslated
  descriptions); each role is read in the language it's published in.
- **Changing the listing age cap** for evergreen roles. `postedAt` is the
  feed's `createdAt`, as published; open question 3 asks whether a person
  wants otherwise.
- Teamtailor (0001).

## Design

- `backend/src/sources/personio.ts`: a `SourceAdapter` with `kind: "ats"`,
  built on `fetchBoards` and `withDiscovered` from `boards.ts`, like
  `recruitee.ts`. Fetch and map to `RawJob` only: no category filtering in
  the adapter (the pipeline drops non-tech roles), normalization stays in
  `normalize/`.
  - `id: "personio"`, `name: "Personio"`, `homepage: "https://www.personio.com"`.
  - `feeds: PERSONIO_BOARDS.map((b) => b.token)`.
  - `withDiscovered` adds nothing today (no Personio discovery provider);
    used so a discovery follow-up needs no adapter change.
  - `minIntervalMinutes: 60`, same as Workable and Recruitee.
- Endpoint per company: `https://{token}.jobs.personio.de/xml`, no query
  string. Fetched with `getText`, asking for `application/xml, text/xml`
  with one retry on network errors, 5xx and 429. If 0001 hasn't shipped
  yet, this spec adds the same `accept` and `retries` options to `getText`
  that 0001 describes (defaults unchanged for existing callers); if it has,
  it reuses them.
- A small, dependency-free parser (no DOM of the whole feed):
  - It first checks the response is a whole feed: a `<workzag-jobs>` root
    that is closed (`</workzag-jobs>`), so a truncated or HTML body isn't
    read as a complete board. Anything else throws, so `fetchBoards`
    reports a feed error and nothing is closed. A closed root with no
    `<position>` is a complete, empty board.
  - It walks `<position>…</position>` blocks one at a time. CDATA is
    taken verbatim; text outside CDATA has XML entities decoded exactly
    once (`decodeEntities` in `normalize/html.ts`), e.g.
    `Personio SE &amp; Co. KG`.
  - If 0001's RSS parser has shipped, shared helpers (CDATA/entity text
    extraction) go in one module both adapters use, rather than two copies.
- Mapping (`RawJob`):
  - `externalId`: `String(id)` (ids don't repeat across boards).
  - `title`: `name`. `company`: the name in `companies.ts`.
  - `url`: `applyUrl` when it is `https://{token}.jobs.personio.(de|com)/job/{id}`
    for this board's token and this id; otherwise
    `https://{token}.jobs.personio.de/job/{id}`.
  - `locations`: `office` then each `additionalOffices/office`, without
    duplicates and without the pseudo-offices `Remote` and `Hybrid`.
  - `workplace`: `remote` when an office is `Remote` (case-insensitive),
    else `hybrid` when one is `Hybrid`, else `null` (`inferWorkplace` then
    decides from the locations and title, and defaults to on-site).
  - `tags`: `department` and each `keywords` entry (trimmed, non-empty).
    `categoryHints`: `department` and `occupationCategory`.
  - `employmentTypeHints`: `employmentType` and `schedule`, with `_` and
    `-` turned into spaces (`full-time` → `full time`).
  - `descriptionHtml`: each `jobDescription` as `<h3>{name}</h3>{value}`,
    in order. If there are none, `jobDescriptionCombined`; if neither,
    an empty string.
  - `salary`: from `salaryInformation` when `min` or `max` parses as a
    number: `currency` = `currencyCode`, `period` = `normalizePeriod(type)`
    (`yearly` → `year`, `hourly` → `hour`). `salary` is `null` when neither
    amount parses or the period isn't recognized: a guessed period would
    store a wrong amount.
  - `postedAt`: `createdAt` as ISO 8601 UTC, or `null` if missing or
    invalid.
- `PERSONIO_BOARDS: CompanyBoard[]` in `companies.ts` with the seed table
  above, and the `{token}.jobs.personio.de` form in the header comment.
- Registered in `sources/index.ts` with the other ATS sources, so its copy
  wins de-duplication over job boards (`SOURCE_RANK`).

## Acceptance criteria

Ids are prefixed with the spec number; tests are named after them
(`it("0002-AC3: …")`). All run against fixture XML, without network.

- **0002-AC1.** Given a board's XML with N valid positions, when the
  source runs, then it yields one `complete: true` feed for that board
  with N jobs (through `context.emit` when given, otherwise in `results`),
  each with `externalId` = the position's `id`, `title`, `company` = the
  name in `companies.ts`, `url` as in Design, and `postedAt` = `createdAt`
  in UTC (`2026-12-03T10:48:46+00:00` → `2026-12-03T10:48:46.000Z`;
  `2016-05-31T12:14:07+0200` → `2016-05-31T10:14:07.000Z`).
- **0002-AC2.** Given a position whose `applyUrl` is missing, not https,
  on another token's host, or for another id, when it's mapped, then `url`
  is `https://{token}.jobs.personio.de/job/{id}`. Given a matching
  `applyUrl` on `.de` or `.com`, then `url` is that `applyUrl`.
- **0002-AC3.** Given a position with `office` `Hybrid` and additional
  offices `München` and `Berlin`, when it's mapped, then `locations` is
  `["München", "Berlin"]` and `workplace` is `hybrid`. Given `office`
  `Remote`, then `workplace` is `remote` and `Remote` isn't a location.
  Given only city offices, then `workplace` is `null`.
- **0002-AC4.** Given a position, when it's mapped, then its `department`
  and `keywords` go to `tags`, its `department` and `occupationCategory`
  to `categoryHints`, and its `employmentType` and `schedule` to
  `employmentTypeHints` with `_`/`-` as spaces.
- **0002-AC5.** Given a position with two `jobDescription` blocks and a
  `jobDescriptionCombined`, when it's mapped, then `descriptionHtml` is
  the two blocks as `<h3>name</h3>value`, in order, and doesn't repeat
  the combined text. Given only `jobDescriptionCombined`, then that is the
  description. Given neither (Personio's own board), then it's empty and
  the job is still emitted.
- **0002-AC6.** Given a `salaryInformation` with `min` 70000.00, `max`
  80000.00, `currencyCode` EUR and `type` yearly, when it's mapped, then
  `salary` is `{ min: 70000, max: 80000, currency: "EUR", period: "year" }`.
  Without `salaryInformation`, or with a `type` that `normalizePeriod`
  doesn't recognize, `salary` is `null`.
- **0002-AC7.** Given text outside CDATA with entities (`R&amp;D`), when
  it's mapped, then it's `R&D`, decoded once. Given CDATA content, it's kept
  verbatim (a literal `&lt;div&gt;` in a CDATA description stays
  `&lt;div&gt;`).
- **0002-AC8.** Given a stored role missing from the next complete read of
  its board, and the board still lists at least half of its open roles,
  when that run finishes, then the role is closed.
- **0002-AC9.** Given a board with 10 or more open roles that suddenly
  lists fewer than half of them, when the source runs, then nothing is
  closed for that board (drop guard in `ingestion/pipeline.ts`).
- **0002-AC10.** Given a stored role whose board token was removed from
  `PERSONIO_BOARDS`, when the source runs and at least one of its boards
  is read successfully (even an empty one), then that role is closed.
- **0002-AC11.** Given a board that answers 404 or 410, when the source
  runs, then that feed is reported as `gone`, nothing is closed because of
  the failure, and the other boards are processed normally.
- **0002-AC12.** Given a board that answers 503 and then 200, when the
  source runs, then the board is read normally. Given a board that keeps
  failing (timeouts or 5xx), then its stored roles stay open and the error
  is reported for that feed only.
- **0002-AC13.** Given a 200 response that isn't a whole feed (an HTML
  page, an empty body, an XML document with another root, a feed cut off
  before `</workzag-jobs>`), when the source runs, then that board is
  reported as a feed error, none of its stored roles is closed, and the
  other boards are processed normally, for boards of any size.
- **0002-AC14.** Given a closed `<workzag-jobs>` root with no positions,
  when the source runs, then that board is a complete, empty feed. Given a
  valid feed where one position has no `id`, a non-numeric `id`, no `name`
  or is malformed, then that position is skipped, the rest are kept, and no
  exception escapes the adapter.
- **0002-AC15.** Given a non-tech position ("Account Executive"), when it's
  ingested, then it isn't stored and it doesn't make the board look shrunk
  to the drop guard. The adapter sets no `skipped`.
- **0002-AC16.** Given a role on Personio published in the last 60
  days that also appears on a job board, when both are ingested, then the listing shows the Personio copy
  and "Apply" goes to its `url`.
- **0002-AC17.** The adapter requests exactly
  `https://{token}.jobs.personio.de/xml` per board (no query string), at
  most once plus one retry per run.
- **0002-AC18.** Given the seed list, when
  `npm run ingest -- --force personio` runs locally, then every board is
  read without errors, and `/api/stats` lists `personio` with
  `lastRun.status` `ok`, `lastRun.errorCount` 0 and `openJobs` of at
  least 1.
  **[post-deploy]** the same holds on production after the first
  scheduled run, read at least 10 minutes after it finishes.
- **0002-AC19.** The README sources table has a Personio row (kind, scope,
  minimum interval), and "Adding a company" names the
  `{token}.jobs.personio.de` form.

## Constraints

- **Memory:** boards stream through `context.emit`; never hold every board
  at once. The largest feed seen is 1.17 MB (zollsoft), so at most
  `BOARD_CONCURRENCY` (4) bodies of that size are in memory at a time,
  well under the 512 MB machine's headroom. Positions are parsed one by
  one; no XML library that builds a DOM of the feed, and `jobDescriptionCombined`
  isn't kept when blocks exist.
- **Requests:** one request per board per run plus at most one retry, at
  most 4 at a time, through `sources/http.ts` (timeout and User-Agent).
  With 8 boards that's 16 requests a day. Responses are cached by
  CloudFront for an hour, so this is negligible load.
- **CPU:** stripping inline styles from ~1 MB of HTML per board goes
  through the existing normalizer; same order as a large Greenhouse board.
- **Terms:** only boards published by the employer itself; no recruiting
  agencies or labor-leasing firms in the seed list.
- **Privacy:** no new data about visitors is sent anywhere.
- **No new runtime dependency** unless the PR justifies it.

## Risks and rollback

- *Low yield.* The 60-day cap stores about 10 of the 94 IT roles in the
  seed boards today; the rest are older evergreen postings. Mostly German,
  on-site in Germany. Measured, not a bug; see "Is it worth it".
- *Older roles hide job-board copies.* A tech role over 60 days old isn't
  stored, but its fingerprint is remembered (`aged_fingerprints`) and
  job-board copies of it are hidden. That's intended, but with about 84
  such roles in the seed boards, matching Arbeitnow listings shown today
  would disappear, so the net gain could be under 10 or even negative. How
  many match wasn't measured.
- *A response that looks fine but holds no feed* (maintenance page,
  truncated body) would close every role of a small board if parsed as
  empty. 0002-AC13 makes it a feed error instead.
- *Personio changes the feed* (the root is still the legacy `workzag-jobs`
  name). A renamed root makes every board a feed error (0002-AC13), so
  nothing closes and the error count shows it in `/api/stats`.
- *Empty descriptions* (Personio's own board pattern) would leave salary and
  skill extraction with only the title; that board stays out of the seed
  list until open question 2 is answered.
- *Rollback:* remove the source from `sources/index.ts`; its open roles
  close at the next cycle (`retireRemovedSources`).

## Open questions

- [ ] **1. Website terms.** Read Personio's general website / career-page
      terms in a browser (the site blocks scripts) and confirm nothing
      forbids reading public career feeds for aggregation. Found so far:
      the feed is publicly documented, robots allow `/`, and the API Use
      Policy only asks for reasonable request volume.
- [ ] **2. Personio's own board.** Its 70 positions have no descriptions in
      the feed. Is that a setting (descriptions only on its custom career
      site) or a language default? Should the board be added anyway, with
      title-only roles, or left out? Proposed: left out.
- [ ] **3. Evergreen roles and the age cap.** `createdAt` is the creation
      date; open roles from 2018 are still listed and would never be
      stored. Keep `postedAt` = `createdAt` (honest, low yield, and old roles hide
      their job-board copies, see Risks), or set
      `postedAt` to `null` so first-seen time is used instead? The second
      contradicts the product's "no old listings" promise, so the proposed
      answer is the first; a person decides.
- [ ] **4. Deactivated boards.** Only unknown tokens were probed (404 HTML,
      no redirect). What a board returns after a customer leaves Personio
      wasn't observed; 0002-AC11 and 0002-AC13 cover both a 404 and a 200
      with a non-feed body.
- [x] **Is the feed complete?** Yes: same count as the career page for
      codecentric (15) and zollsoft (66); no paging; 132 positions in one
      response.
- [x] **Are ids unique across companies?** Yes: 386 ids over 11 boards, no
      repeats; plain `id` is the `externalId`.
- [x] **`.de` vs `.com`, language:** same positions on both hosts; read
      `.de`. `?language=en` drops untranslated descriptions; send no
      language.
- [x] **Rate limits or bot protection:** none seen on `*.jobs.personio.de`
      (CloudFront, `s-maxage=3600`).

## Is it worth it

The source is allowed (pending open question 1), simple and cheap: one
small XML request per board, 16 a day. But today it would add about 10
tech roles, nearly all German-language and on-site in Germany, and it
could hide more job-board listings than that (see Risks). Recommended: keep
this spec as a Draft and implement it only if a curated list with a better
yield turns up (for example via Personio links found in Arbeitnow
descriptions), or after Teamtailor (0001) ships and its parser can be
shared.

## Verification

This table is where proof lives. The implementing PR fills it in; a
follow-up docs PR fills the post-deploy rows.

| AC | Proved by |
| --- | --- |
| 0002-AC1 | |
| 0002-AC2 | |
| 0002-AC3 | |
| 0002-AC4 | |
| 0002-AC5 | |
| 0002-AC6 | |
| 0002-AC7 | |
| 0002-AC8 | |
| 0002-AC9 | |
| 0002-AC10 | |
| 0002-AC11 | |
| 0002-AC12 | |
| 0002-AC13 | |
| 0002-AC14 | |
| 0002-AC15 | |
| 0002-AC16 | |
| 0002-AC17 | |
| 0002-AC18 | |
| 0002-AC18 [post-deploy] | |
| 0002-AC19 | |
