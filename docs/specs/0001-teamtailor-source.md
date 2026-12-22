# 0001 Teamtailor source

- **Status:** Draft
- **Issue:** #66 (Recruitee, the first ATS in it, already shipped)
- **Owner:** @wellingtonfjr

## Problem

Many European and startup employers hire through Teamtailor. Today their
roles only reach job-radar through job boards, which means:
"Apply" leads to the board instead of the employer, closing depends on the
board's partial feed, and roles the boards don't carry are missing. A
Teamtailor link inside a description is already recognized as a direct
posting (`backend/src/resolve/postingUrls.ts`), but we never read
Teamtailor boards themselves.

## Goals

- Read each listed company's Teamtailor board in full, twice a day, like
  the other ATS sources: complete feed, direct apply, accurate closing.
- A seed list of companies in `companies.ts`, employer boards only.

## Non-goals

- **Discovery** of Teamtailor boards by company name
  (`backend/src/resolve/atsDiscovery.ts`). Follow-up spec, once the curated
  list shows the source is worth it.
- **Accuracy verifier** for Teamtailor postings
  (`backend/src/accuracy/verify.ts`). Follow-up; until then Teamtailor roles
  are drawn by the audit and count as `unknown`, never as open (as Workable
  and Recruitee today).
- **Fetching from custom career domains** (`careers.company.com` hosted by
  Teamtailor). Only boards at `{token}.teamtailor.com` are read. The
  posting links those boards publish are used as they are (see 0001-AC1),
  even when they point to the company's own domain.
- Personio, the third ATS in #66.

## Design

- `backend/src/sources/teamtailor.ts`: a `SourceAdapter` with
  `kind: "ats"`, built on `fetchBoards` and `withDiscovered` from
  `boards.ts`, like `workable.ts` and `recruitee.ts`. Fetch and map to
  `RawJob` only: no category filtering in the adapter (the pipeline drops
  non-tech roles), normalization stays in `normalize/`.
  - `feeds: TEAMTAILOR_BOARDS.map((b) => b.token)`. The pipeline uses it to
    close the roles of a board removed from the list and to look up
    discovered boards.
  - `withDiscovered` adds nothing today (no Teamtailor discovery
    provider). It's used so the discovery follow-up needs no adapter change.
  - `minIntervalMinutes: 60`, same as Workable and Recruitee.
- Endpoint per company: `https://{token}.teamtailor.com/jobs.rss`
  (checked Oct 28, 2026 on a sample site: 16 items). **Without parameters
  it returns at most 100 items** (open question 1), so the adapter pages
  it: `jobs.rss?per_page=100&offset={n}`, one page after the other with a
  1 second pause between them (injectable, so tests don't wait):
  - `offset` starts at 0 and advances by the number of raw `<item>`
    elements received, counted before any item is skipped or
    de-duplicated.
  - The board is complete only when a page comes back as a valid, empty
    channel. A short page doesn't end the loop: if Teamtailor starts
    capping pages below 100, the rest is still read.
  - Items are de-duplicated by id across pages (a role published between
    two requests shifts the offsets).
  - A page that has items but adds no new id is a feed error: it's what an
    ignored `offset` looks like.
  - At most 10 pages per board. If the 10th still has items, the board is a
    feed error rather than read as complete (so about 900 roles at most).

  This is an exception to the invariant in `backend/CLAUDE.md` that paged
  feeds return `complete: false`: here the empty page is the proof that the
  whole board was read. The implementing PR adds the exception there.
- The feed is XML, so the
  adapter needs a small, dependency-free RSS item parser:
  - It first checks that the response is a whole RSS document: an `<rss>`
    root with a `<channel>`, both closed (`</channel>`, `</rss>`), so a
    truncated body isn't read as a complete board. Anything else (an HTML page, a bot wall, a
    maintenance page, an empty body) throws, so `fetchBoards` reports the
    board as a feed error and nothing is closed. Only a valid channel with
    zero items is an empty, complete board.
  - CDATA content is taken verbatim. Text outside CDATA has XML entities
    decoded exactly once (`decodeEntities` in `normalize/html.ts`). The
    description is then handled like every other source's
    `descriptionHtml`, so it's never decoded twice by the adapter.
  - Item fields used (open question 2): `<title>`, `<link>`, `<pubDate>`
    (RFC 822), `<description>` (the full posting as entity-encoded HTML),
    `<remoteStatus>`, `<tt:department>`, and `<tt:locations>` with one
    `<tt:location>` per place (`<tt:name>`, `<tt:city>`, `<tt:country>`,
    plus address and zip, which aren't used). `<guid>` (a UUID),
    `<tt:role>`, `<tt:division>`, `<company_name>` and `<company_uuid>`
    exist but aren't needed. There's no employment type.
- HTTP: `getText` in `sources/http.ts` gains `accept` and `retries`
  options with the same retry rule as `getJson` (one retry on network
  errors, 5xx and 429). The adapter asks for
  `application/rss+xml, application/xml` with one retry. Existing
  `getText` callers keep today's behavior (defaults unchanged).
- `TEAMTAILOR_BOARDS: CompanyBoard[]` in `companies.ts`.
- Registered in `sources/index.ts` with the other ATS sources.
  `kind: "ats"` is what makes its copy win de-duplication over job boards
  (`SOURCE_RANK` in `ingestion/pipeline.ts`). Between two ATS copies, the
  source id decides, alphabetically.

## Acceptance criteria

Ids are prefixed with the spec number; tests are named after them
(`it("0001-AC3: …")`).

- **0001-AC1.** Given a board's RSS with N valid items, when the source
  runs, then it yields one `complete: true` feed for that board with N
  jobs (through `context.emit` when given, otherwise in `results`), each
  with:
  - `externalId`: `{token}:{id}`, where `{id}` is the numeric id in the
    posting link's path (`/jobs/{id}-…`). Ids never collided across
    companies, but one role can be listed by two boards (a parent account
    lists its subsidiaries' roles, open question 2); rows are keyed by
    `(source, external_id)`, so a bare id would make those two boards
    overwrite and close each other's role. With the prefix, listing both
    boards would show the role twice instead, hence the seed list rule
    under Constraints;
  - `title`;
  - `company`: the name in `companies.ts`;
  - `url`: the item's link, as published;
  - `postedAt`: the item's date, when it has one.
- **0001-AC2.** Given an item, when it's mapped, then:
  - `locations` holds one entry per `<tt:location>`: its city and country
    (`"Stockholm, Sweden"`), or its `<tt:name>` when both are missing; an
    item with no `<tt:locations>` children has `[]`;
  - `workplace` follows `<remoteStatus>`: `fully` → `remote`, `hybrid` →
    `hybrid`, `onsite` → `onsite`; `none`, a missing tag or any other value
    → `null`. `inferWorkplace` then decides from the locations and title,
    and defaults to on-site;
  - its `<tt:department>`, when not empty, goes to `tags` and
    `categoryHints`;
  - `employmentTypeHints` is `[]` (the feed has no employment type);
  - its description goes to `descriptionHtml`.
- **0001-AC3.** Given an item whose title and description are
  entity-encoded outside CDATA (`R&amp;D`, `&lt;p&gt;`), when it's mapped,
  then `title` is `R&D` and `descriptionHtml` is `<p>…`, decoded once.
  Given the same fields inside CDATA, then their content is kept verbatim
  (a literal `&lt;div&gt;` in a CDATA description stays `&lt;div&gt;`).
- **0001-AC4.** Given a stored role missing from the next complete read of
  its board, and the board still lists at least half of its open roles,
  when that run finishes, then the role is closed.
- **0001-AC5.** Given a board with 10 or more open roles that suddenly
  lists fewer than half of them, when the source runs, then nothing is
  closed for that board (drop guard in `ingestion/pipeline.ts`).
- **0001-AC6.** Given a stored role whose board token was removed from
  `TEAMTAILOR_BOARDS`, when the source runs and at least one of its boards
  is read successfully (even an empty one), then that role is closed. The
  pipeline skips this when no board was read, so an outage can't close
  everything.
- **0001-AC7.** Given a board that answers 404 or 410, when the source
  runs, then that feed is reported as `gone`, nothing is closed because of
  the failure, and the other boards are processed normally.
- **0001-AC8.** Given a board that answers 503 and then 200, when the
  source runs, then the board is read normally. Given a board that keeps
  failing (timeouts or 5xx), then its stored roles stay open and the error
  is reported for that feed only.
- **0001-AC9.** Given a 200 response that isn't a whole RSS document (an
  HTML career page, a bot wall, an empty body, a redirect to another page,
  a feed cut off before `</channel>` or `</rss>`),
  when the source runs, then that board is reported as a feed error, none
  of its stored roles is closed, and the other boards are processed
  normally. This holds for boards of any size, including those under the
  drop guard's 10-role minimum.
- **0001-AC9b.** Given a valid RSS channel where one item has no link, no
  title or no numeric id in its link, or is malformed, when it's parsed,
  then that item is skipped, the rest of the board is kept, and no
  exception escapes the adapter. Given a board where every item is
  skipped, then it's a feed error, not an empty board. A valid channel
  with zero items at `offset=0` is a complete, empty board.
- **0001-AC10.** Given a non-tech item (for example "Account Executive"),
  when it's ingested, then it isn't stored and it doesn't make the board
  look shrunk to the drop guard. The adapter sets no `skipped`, since it
  filters nothing itself.
- **0001-AC11.** Given a role on Teamtailor published in the last 60
  days that also appears on a job board, when both are ingested, then the
  listing shows the Teamtailor copy and "Apply" goes to that item's link (`url` in 0001-AC1).
- **0001-AC12.** Given the seed list, when
  `npm run ingest -- --force teamtailor` runs locally, then every board is
  read without errors, and `/api/stats` lists `teamtailor` with
  `lastRun.status` equal to `ok`, `lastRun.errorCount` equal to 0 and
  `openJobs` of at least 1.
  **[post-deploy]** the same holds on production after the first
  scheduled run, read at least 10 minutes after it finishes (`/api/stats`
  is cached for 10 minutes).
- **0001-AC13.** The README sources table has a Teamtailor row (kind,
  scope, minimum interval), and "Adding a company" names the Teamtailor
  URL form.
- **0001-AC14.** Given a board with 230 roles, served 100 per page, when
  the source runs, then it requests `jobs.rss?per_page=100` with
  `offset=0`, `100`, `200` and `230`, stops at the empty fourth page, and
  yields one `complete: true` feed with 230 jobs. Also:
  - given one malformed item on that board's first page, then the next
    request is still `offset=100` and the feed is complete with 229 jobs;
  - given a role that shows up on two pages next to new ones (a shift
    between requests), then it's yielded once;
  - given a board with 60 roles and a server that returns only 20 items per
    page, then it requests `offset=0`, `20`, `40` and `60` and the feed is
    complete with 60 jobs.
- **0001-AC15.** Given a board whose 10th page still has items, or that
  returns a page with items but no new id (for example `offset` ignored),
  or any page of which fails or isn't a whole RSS document, when the
  source runs, then that board is reported as a feed error and none of its stored roles is closed (the pages already read are
  discarded, never yielded as a complete board).

## Constraints

- **Memory:** boards stream through `context.emit` like the other ATS
  sources; never hold every board at once. Parse items one by one; no XML
  library that builds a full DOM of every feed in memory.
- **Requests:** per board and run, one request per page plus one for the
  empty page that ends it (each with at most one retry), pages of a board
  one after the other with a 1 second pause, at most
  `BOARD_CONCURRENCY` (4) boards at a time, through the shared helpers in
  `sources/http.ts` (timeout and User-Agent). The seed list below is 18
  requests a run, 36 a day.
- **Terms:** only boards published by the employer itself; no recruiting
  agencies in the seed list (Teamtailor hosts agency boards too, for
  example `jomigo.teamtailor.com`). Teamtailor's published terms
  (<https://www.teamtailor.com/en/terms-and-conditions/>, last update
  May 2, 2026) bind its customers, not visitors of their career sites, and
  say nothing about reading public feeds; robots.txt on career sites
  (`career.teamtailor.com/robots.txt`, checked Dec 17, 2026) disallows
  only `/app/`, `/messages/`, `/messenger/`, `/facebook/tab/` and
  `/jobs/internal/`, not `/jobs.rss`. Every listing links to the
  employer's own posting.
- **Seed list** (open question 3), `TEAMTAILOR_BOARDS`, each checked by
  hand on Dec 17, 2026 (feed items in brackets): `career` Teamtailor (12),
  `lunar` Lunar (23), `anyfin` Anyfin (14), `qliro` Qliro (11), `tibber`
  Tibber (9), `storytel` Storytel (5), `mynewsdesk` Mynewsdesk (4),
  `hemnet` Hemnet (2), `epimindsab` Epiminds (2). Never list both a parent
  account and one of its subsidiaries' boards (they share roles, see
  0001-AC1).
- **No new runtime dependency** unless the PR justifies it.

## Risks and rollback

- *The RSS feed may not list every open role.* It does cap at 100 items
  without parameters (open question 1), so a board read in one request
  would close every role past the 100th. 0001-AC14 pages it, and
  0001-AC15 refuses to call a board complete when paging fails or hits
  its limit. `per_page` and `offset` aren't documented by Teamtailor. If
  `offset` stops working, the second page repeats the first and every
  board becomes a feed error (0001-AC15): nothing closes, and the errors
  show in `/api/stats`. If `per_page` is ignored or capped lower, the loop
  still reads until the empty page (0001-AC14).
- *A role published between two page requests* can make the last page
  repeat one known role and nothing else, which reads as a feed error. It
  closes nothing and the next run recovers.
- *A role removed between two page requests* of a board over 100 roles
  shifts later items back by one, so one role can be missed in that run and closed; it reopens at
  the next run. No board in the seed list is that large.
- *Older roles hide job-board copies.* A tech role over 60 days old isn't
  stored, but its fingerprint is remembered (`aged_fingerprints`) and
  job-board copies of it are hidden. That's intended, and it means the
  source can also remove listings shown today: 15 of the 37 tech roles
  below are that old. How many have a job-board copy wasn't measured.
- *A response that looks fine but holds no feed* (bot wall, maintenance
  page, redirect) would close every role of a small board if parsed as an
  empty feed. 0001-AC9 makes it a feed error instead.
- *Rollback:* remove the source from `sources/index.ts`; its open roles
  close at the next cycle (`retireRemovedSources`).

## Expected yield

Measured on Dec 22, 2026 by running the live seed feeds through the
repo's own `normalizeJob`. The last column is what would be stored.

| Board | Items | Tech | Tech, last 60 days |
| --- | --- | --- | --- |
| `lunar` | 26 | 13 | 8 |
| `anyfin` | 13 | 8 | 5 |
| `storytel` | 6 | 3 | 3 |
| `career` | 13 | 3 | 2 |
| `qliro` | 11 | 5 | 2 |
| `tibber` | 6 | 3 | 2 |
| `mynewsdesk` | 4 | 0 | 0 |
| `hemnet` | 2 | 0 | 0 |
| `epimindsab` | 2 | 2 | 0 |
| **Total** | **83** | **37** | **22** |

Of the 22, 10 are hybrid, 12 on-site (some only by default, see 0001-AC2)
and **none is remote**. The site had about 9,000 open roles that day, so
this seed list adds about 0.2%. The case for the source rests on a larger
list, or on wanting Nordic employers.

## Open questions

All four were checked on Dec 17, 2026 with `curl` (User-Agent
`job-radar-research`, about one request a second, about 60 requests in all) on
12 boards with open roles (281 items) and 17 tokens that weren't boards.

- [x] **1. Is `jobs.rss` complete?** Compare the item count with the roles
      on the career page for 3 boards of different sizes, including one with
      more than 50 roles. If it's capped, find the paging parameter or stop:
      a partial feed can't be `complete: true`.
      **Answer: no, it's capped at 100 items, but it pages.** Small and
      medium boards match their career page exactly: `tibber` 9 items vs
      "9 jobs" on `jobs.tibber.com/jobs`, `anyfin` 14 vs 14, `career`
      (Teamtailor) 12 vs 12, `lunar` 23 vs "23 jobs" on
      `jobs.lunar.app/jobs`. The large board `flatpay` shows "179 jobs" on
      `jobs.flatpay.com/jobs`, but `flatpay.teamtailor.com/jobs.rss`
      returned exactly 100 items. `?page=2`, `?page=3` and `?limit=200`
      are ignored (the same 100 items); `?offset=100` returned the other 79
      (no overlap, union = 179 ids); `?per_page=200` and `?per_page=1000`
      returned all 179; `?per_page=50&offset=150` returned 29;
      `?offset=200` returned a valid empty channel. Whether `per_page` has
      its own ceiling above 179 couldn't be tested (no larger board was
      found), so the design pages with
      `per_page=100` and `offset` until an empty page instead of trusting
      one big page (0001-AC14, 0001-AC15).
- [x] **2. What does an item carry?** Full description or summary;
      location, remote/hybrid, department, employment type; the link's
      form (always `/jobs/{id}-…`?) and domain; **whether ids are unique
      across companies** (compare ids from several boards). This confirms
      0001-AC1 and 0001-AC2 or changes them before approval.
      **Answer:**
      - *Description:* the full posting, entity-encoded HTML (`&lt;p&gt;`),
        no CDATA in any of the 281 items; median about 4,500 characters
        after decoding (2,100 to 11,100 on employer boards). Titles are
        entity-encoded too (`Hardware &amp; Software`). 0001-AC3 stands.
      - *Workplace:* `<remoteStatus>` on every item, one of `none` (137),
        `hybrid` (90), `onsite` (50) and `fully` (4). It's explicit, so
        0001-AC2 now maps all three values instead of `remote` only.
      - *Location:* `<tt:locations>` with `<tt:location>` children
        (`<tt:name>`, `<tt:address>`, `<tt:zip>`, `<tt:city>`,
        `<tt:country>`); 10 of 281 items had none.
      - *Department:* `<tt:department>` on every item, empty on 9.
        `<tt:role>` and `<tt:division>` also exist.
      - *Employment type:* none in the feed; 0001-AC2 now says `[]`.
      - *Date:* `<pubDate>` on every item (`Fri, 04 Dec 2026 22:43:09
        +0100`).
      - *Link:* always `https://{host}/jobs/{id}-{slug}` (281 of 281), but
        the host is usually the employer's own career domain, not
        `{token}.teamtailor.com`: 8 of the 12 boards with items link to
        domains like `jobs.tibber.com`, `career.anyfin.com` or
        `jobs.lunar.app`; `flatpay` links to six country domains
        (`jobs.flatpay.de`, `.fr`, …) and to another Teamtailor board,
        `flatpayus-demo.teamtailor.com`. Links are used as published (as
        the non-goals already say).
      - *Ids:* 281 numeric ids from 12 boards, no collision; they look like
        one global sequence (2,059,180 to 8,906,660). **But the same role
        can be in two boards' feeds:** `flatpay` is a parent account whose
        feed carries `<company_name>`/`<company_uuid>` per item and
        includes the 6 roles of `flatpayus-demo.teamtailor.com`, whose own
        feed lists those same 6 ids. A bare id would make the two boards
        fight over one row, so 0001-AC1 now uses `{token}:{id}`. Each item
        also has a `<guid>` UUID (281 unique), not needed.
- [x] **3. Seed list:** 5 to 10 tech employers whose own board is
      `{company}.teamtailor.com`, each checked by hand.
      **Answer:** 9 boards, listed under Constraints, all returning items
      on Dec 17, 2026: Teamtailor, Lunar, Anyfin, Qliro, Tibber, Storytel,
      Mynewsdesk, Hemnet, Epiminds (82 items in all, tech and
      non-tech; the pipeline drops the non-tech ones). Left out:
      `jomigo` (a recruiting agency: "Candidates for new job
      opportunities", roles "for leading energy solutions company"),
      `flatpay` (mostly sales roles, and its US roles link to a board
      named `flatpayus-demo`), `kambi` (betting software), `na-kd` (a
      fashion retailer, and an empty feed today). Other guesses
      (`mentimeter`, `kry`, `voi`, `epidemicsound`, `tink`, `pleo`,
      `trustly`, `sana`, `einride`, `legora`, …) answered 404: they
      aren't on Teamtailor or use another token.
- [x] **4. Rate limits or bot protection** on the feed at one request per
      board twice a day, and **what a deactivated or unknown board
      returns** (404, or a redirect to another page). This decides whether
      it reaches 0001-AC7 or 0001-AC9. Also: can a board redirect to
      another company's feed (a rename or merger)? If so, the adapter must
      check that the final URL's host is still `{token}.teamtailor.com`.
      **Answer:** no rate limiting or bot wall seen in about 60 requests at
      about one a second: plain `nginx`, no CDN challenge, no
      `RateLimit`/`Retry-After` headers, `cache-control: max-age=5`, and
      an empty User-Agent got the feed too. An unknown token (`kry`,
      `voi`, …) answers **404** with a small HTML page ("Oops! 404.
      There's nothing here."), so it reaches 0001-AC7 as `gone`. A board
      with no open roles (`na-kd`) answers 200 with a valid, empty channel
      (a complete, empty board, as 0001-AC9b says). `jobs.rss` on
      `{token}.teamtailor.com` never redirected, even for boards whose
      `/jobs` page redirects to a custom domain (`lunar` →
      `jobs.lunar.app`); `http://` redirects to `https://` on the same
      host, and the token is case-insensitive (`LUNAR` → 200). A rename
      or merger couldn't be observed. So no host check is added; any
      redirect to another page that doesn't serve a whole RSS document is
      already a feed error (0001-AC9).

## Verification

This table is where proof lives. The implementing PR fills it in; a
follow-up docs PR fills the post-deploy rows.

| AC | Proved by |
| --- | --- |
| 0001-AC1 | |
| 0001-AC2 | |
| 0001-AC3 | |
| 0001-AC4 | |
| 0001-AC5 | |
| 0001-AC6 | |
| 0001-AC7 | |
| 0001-AC8 | |
| 0001-AC9 | |
| 0001-AC9b | |
| 0001-AC10 | |
| 0001-AC11 | |
| 0001-AC12 | |
| 0001-AC12 [post-deploy] | |
| 0001-AC13 | |
| 0001-AC14 | |
| 0001-AC15 | |
