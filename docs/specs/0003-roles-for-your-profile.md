# 0003 Roles for your profile

- **Status:** Draft
- **Issue:** none yet (owner's request, Dec 29, 2026: job alerts by email)
- **Owner:** @wellingtonfjr

## Problem

The owner wants people to receive, by email, only the roles that really
make sense for them. Today the closest thing is the filters (and their RSS
feed), and they aren't precise enough to be sent to someone's inbox. The 10
newest results for "senior, React, remote, Brazil" on Dec 29, 2026 were 5
good, 2 borderline and 3 wrong. The causes are known:

- A remote role with no recognized country counts as open to everyone
  (`buildJobFilter` in `backend/src/api/jobs.ts`), but it usually means "we
  don't know".
- `skills` means "mentioned anywhere in the posting" (`extractSkills`), so
  a Go back-end role matches React because of an optional item.
- Seniority is read mostly from the title and is often missing.

This spec is the first of two steps: a matching engine and a page that shows
its results, with no email. It proves the matches are good before the product
stores anyone's address. The next step, in its own spec, is an account and
the email alert, reusing the same matcher and profile.

## Goals

- A person describes what they want once, in a short profile, and sees the
  roles from the last 30 days that fit it, each with the reasons it fits.
- Precision over volume: when we can't tell whether a role fits, it's left
  out. An empty list is a valid answer, and the page says so plainly.
- The profile stays in the browser. The server uses it to answer and keeps
  nothing.
- We can measure whether matches are good, without knowing who judged them.

## Non-goals

- **Accounts, email, or any personal data on the server.** That's the next
  spec: an account so people can keep and control their profile across
  devices, and the email alert. The profile saved here should be able to move
  into it. It needs a domain we control (sender DNS records can't be set on
  `fly.dev`), a privacy page, a backup policy, and a decision on the
  project's "no cookies" rule. That spec decides when to build it. The votes
  collected here (0003-AC14) inform that decision, but nothing waits for a
  number of votes.
- **Changing the listing's own filters,** including how its country filter
  treats roles with no known country.
- **Fixing the data the matcher reads** (for example, region names in
  Spanish such as "Sudamérica" aren't recognized). Those are bug fixes with
  their own PRs; they improve matches without changing this spec.
- **AI or embeddings, learning from saved or applied roles, CV upload.**
- **Reading eligibility from the description** ("must be based in…").
- Several profiles per person.

## Design

### Profile

Kept in `localStorage` under `job-radar:matchProfile`. If storage is
unavailable it lives in memory for the page load, as saved roles do.

| Field | Values |
| --- | --- |
| `families` | 1 to 3 role families from the table below |
| `mustHave` | 0 to 2 skills from our known skill names; a role needs at least one |
| `niceToHave` | 0 to 5 skills, none also in `mustHave` |
| `seniority` | 1 to 3 of the existing levels |
| `country` | one country code |
| `workplace` | 1 to 3 of remote, hybrid, onsite |
| `city` | text, 2 to 60 characters; required with hybrid or onsite |
| `minSalaryUsdYear` | optional whole number, 1 to 1,000,000 |
| `languages` | 1 or more of en, pt, es, de, fr, nl: posting languages the person reads |

With no saved profile, the form starts from the listing's filters: skills
(the first becomes `mustHave`, the next five `niceToHave`), seniority,
country, workplace and minimum salary, each cut to its limit, dropping
skills we don't know. They're handed over in memory, never in the URL, so
opening `/matches` directly or reloading before sending the form starts with
an empty one. Sending the form saves the profile. Languages start as English
plus the site's language. `families` and `city` are never prefilled, and
neither is anything from the search text `q`: the person picks at least one
family before the first search.

### API

`POST /api/matches` with the profile as JSON. A POST so the profile never
appears in a URL, and so never in access logs, analytics or the browser
history. It writes nothing and sends `Cache-Control: no-store`.

- Cross-site requests are refused, as on the report endpoint
  (`backend/src/api/reports.ts`).
- The app has no JSON body parser today. This route gets its own, with a
  10 KB limit, after the content type check. No other route changes.
- It has its own limit of 20 requests a minute per IP, on top of the API's.
  It's a setting like the other limits, since mobile users can share an IP.

The response is `{ matches: [{ job, score, reasons, cautions }], capped }`,
where `job` has the listing's shape. Reasons and cautions are
`{ code, value? }`, translated by the frontend:

| Reason | Value | When |
| --- | --- | --- |
| `family` | family ids | the profile families the title names, in table order |
| `level` | seniority | the role's level is known |
| `title_skills` | skill names | profile skills in the title |
| `posting_skills` | skill names | profile skills in the posting but not in the title |
| `country` | country code | the country is listed |
| `worldwide` | none | eligible through the worldwide rule |
| `city` | the first location that matched | hybrid and on-site roles |
| `salary` | none | the profile has a minimum and the role's converted salary meets it |

| Caution | Value | When |
| --- | --- | --- |
| `generic_title` | none | passed as a generic title |
| `level_unknown` | none | the role has no level |
| `salary_unknown` | none | no published salary we can convert |
| `other_skills` | skill names | skills in the title outside the profile, except neutral ones; never for a profile with no skills |
| `language_unknown` | none | the posting's language can't be determined |

### Matcher

A new `backend/src/matching/` module: pure functions over a job row and a
profile, so the email spec can reuse them. SQL first narrows by the cheap
hard rules (listed, recent, level, work mode, country) without reading
descriptions; the rest runs row by row.

**Reading a title.** Titles are lowercased, stripped of accents and of
`(a)`, `(o)`. The **role part** is what comes before the first comma,
spaced dash, spaced `|` or parenthesis, as in `classifyCategory`. If that
leaves nothing, it's the whole title.

1. A role whose category isn't software-development, ai-ml, data, devops,
   security, qa, product or design names no family and isn't generic.
2. The title's families are the ones the role part names. If it names none,
   they're the ones the whole title names. It can be more than one.
3. A title is **generic** when its category is software-development, the
   role part names no family but has a generic word, and the whole title
   doesn't name front end, back end, full stack or mobile. So "Software
   Engineer, Infrastructure" and "Senior React Engineer" are generic.

| Family | Pattern, on the cleaned title |
| --- | --- |
| `frontend` | `\bfront[\s-]?end\b`, `\bweb (developer\|engineer)\b`, `\bui (engineer\|developer)\b`, `\bdesenvolvedora? web\b` |
| `backend` | `\bback[\s-]?end\b` |
| `fullstack` | `\bfull[\s-]?stack\b` |
| `mobile` | `\b(mobile\|ios\|android\|flutter\|react native)\b` |
| `devops` | `\b(devops\|devsecops\|sre\|site reliability\|cloud engineer\|infrastructure engineer)\b`, `\bengenheir[oa] de (infraestrutura\|cloud\|nuvem)\b`, `(?<!\bdata )\bplatform (infrastructure )?engineer\b` |
| `data_engineer` | `\b(data (platform )?engineer\|analytics engineer\|engenheir[oa] de dados)\b` |
| `data_analyst` | `\b(data analyst\|bi analyst\|business intelligence analyst\|analista de (dados\|bi))\b` |
| `data_scientist` | `\b(data scientist\|cientista de dados)\b` |
| `ml` | `\b(machine learning engineer\|ml engineer\|mlops\|ai engineer\|engenheir[oa] de (ia\|machine learning))\b` |
| `qa` | `\b(qa\|quality assurance\|test(ing)? engineer\|test automation\|sdet\|tester\|analista de testes?)\b` |
| `security` | `\b((cyber)?security\|appsec) (engineer\|analyst\|architect\|specialist)\b`, `\bpentest(er)?\b`, `\banalista de (ciber)?seguranca\b` |
| `product_manager` | `\b(product (manager\|owner)\|gerente de produto)\b` |
| `product_designer` | `\b(product designer\|ux\|ui designer\|designer de produto)\b` |
| Generic words | `\b(engineer\|developer\|programmer\|swe\|dev\|desenvolvedora?\|programadora?\|engenheir[oa] de software)\b` |

(`\|` is only this table's escape for `|`.)

**Neutral skills** in a title say little about the stack: JavaScript, iOS,
Android, AWS, GCP, Azure and Linux. They count when they're in the profile,
and never count against a role when they aren't.

**Hard rules.** A role that fails one is left out:

| Rule | Passes when |
| --- | --- |
| Listed | open, `canonical = 1`, `remote_repeat < 2` (as the listing does with a country) |
| Recent | first seen in the last 30 days, and published in the last 30 days when it has a date |
| Eligible | the profile's country is in `allowed_countries`; or the role is remote, `allowed_countries` is null and a location says it's open worldwide. Null without such a location is unknown, so it fails |
| Work mode | the role's workplace is in the profile; hybrid and on-site also need the country listed and the city as whole words in a location's text, ignoring case and accents |
| Family | the title names a family in the profile; or the title is generic, the profile has front end, back end, full stack or mobile, and there's a `mustHave` skill in the title or at least two profile skills in the posting |
| Skills | the posting has at least one `mustHave` skill, when any is given; and if the profile has skills and the title has skills that aren't neutral, at least one title skill is in the profile |
| Level | the role's seniority is in the profile. An unknown level passes only when the title names a profile family and the profile has mid or senior, and neither intern nor junior |
| Salary | fails only when the published maximum, or the minimum when there's no maximum, converted to USD a year, is below the profile's minimum. A salary that is missing or in a currency we can't convert never fails. No currency means USD, as in `annualUsd` |
| Language | `detectLanguage` of the description is in the profile, or can't be determined |

"Worldwide" is read from the stored locations with `UNRESTRICTED_PATTERN`
and `normalizeText` in `backend/src/normalize/location.ts`. Both are private
today: export one helper that applies them together, because the pattern only
works on normalized text.

**Score.** It only orders the list; there's no cutoff, because in the
study a threshold hardly changed the result:

| Signal | Points |
| --- | --- |
| Family named in the title (generic title) | 30 (10) |
| Level known | 20 |
| At least one profile skill in the title | 20 |
| Each profile skill in the role's stored `skills` (title included) after the first | 5, up to 15 |
| Country listed (worldwide) | 10 (5) |
| Published salary we can convert to USD | 5 |
| Apply goes to the employer (`applyDirect`) | 5 |
| Each `other_skills` entry | -15, down to -30 |

Ties go to the most recently first seen, then to the smaller id.
Descriptions are read one at a time, in that order, only for the language
rule, until 50 roles have passed or 200 have been read. `capped` is true when
candidates were left unread.

### Page

A new route, `/matches`, titled "Roles for your profile" ("Vagas para o seu
perfil" in Portuguese), linked from the results header next to RSS and from
the listing's empty state. It has the profile form, then the list: each role
with its reasons ("Senior · React in the title · open to Brazil") and
cautions ("salary not stated", "also asks for Java"). When `capped` is true
it says there may be more. When the person has hidden every match, it says
so and offers to undo, instead of saying there are none. The city field says
to use the name in the posting, since "Lisboa" doesn't find "Lisbon".

The page is the first one loaded lazily, and its text in both languages
ships in its own chunk instead of the shared dictionary.

Each role has "Good match" and "Not for me". The second hides the role and
offers a reason: stack, level, location, company, already applied, other.
Both can be undone. Answers are kept in `localStorage` under
`job-radar:matchFeedback`, the newest 500.

### Analytics

Three new events, never with the profile or the role's id:

- `matches_viewed`, once per answer shown: `results` (what the server
  returned, hidden roles included), `capped`.
- `match_feedback`, once per role and browser, on the first "Good match" or
  "Not for me" click: `verdict`. Undoing or changing it sends nothing, and
  the browser remembers that it was sent. So a changed vote counts as the
  first one, which is accepted.
- `match_feedback_reason`, once per role, if a reason is picked: `reason`.

## Evidence

A prototype of these rules, without the language rule, ran on Dec 30, 2026
over the public API (roles posted in the last 30 days):

| Profile (must have) | Pool | Matches 7 d | 14 d | 30 d |
| --- | --- | --- | --- | --- |
| Senior front end or full stack, Brazil, remote (React) | 302 | 8 | 10 | 19 |
| Junior data analyst, São Paulo, any mode (SQL) | 118 | 0 | 0 | 0 |
| Mid or senior back end, Berlin, any mode (Java or Kotlin) | 384 | 1 | 2 | 8 |
| Mid or senior DevOps, Portugal, remote (Kubernetes or Terraform) | 208 | 1 | 3 | 7 |
| Mid or senior product designer, Brazil, remote (Figma) | 28 | 1 | 3 | 5 |

The pool is what category, country and work mode return today: data for the
analyst, design for the designer, devops plus software-development for DevOps,
and software-development for the other two. By title
only, the React list looks right except for a few borderline roles: three
pair React with Java or .NET, and two are "forward deployed" AI roles.
Limits: it was a holiday week, the rules were tuned on this same data, and
descriptions weren't read, so real precision will be lower. 0003-AC13 is
the real test.

## Acceptance criteria

- **0003-AC1.** Given a valid profile, when it's posted to `/api/matches`,
  then the answer is 200 with at most 50 matches, each with a job in the
  listing's shape, a score, at least one reason and a list of cautions, and
  `Cache-Control: no-store`.
- **0003-AC2.** Given a content type other than JSON or a cross-site request,
  then the answer is 415. Given malformed JSON, then 400. Given a body over
  10 KB, then 413. Given a profile that breaks a limit in the Profile table
  (no family, a skill we don't know, hybrid without a city…), then 400 naming
  the field, without echoing its value. Given a 21st request within a minute
  from one visitor, then 429.
- **0003-AC3.** Given a closed role, a non-canonical copy, a role first seen
  31 days ago, and a role first seen today but published 31 days ago, then
  none is returned. Given an undated role first seen today, then it can be.
- **0003-AC4.** Given a profile for BR and remote, then remote roles located
  in "Brazil", "LATAM" and "Remote, Global" can match, and remote roles
  located in "Palo Alto", in "Remote" alone, or with no location can't.
- **0003-AC5.** Given a profile for BR, hybrid and "sao paulo", then a
  hybrid role in "São Paulo, Brazil" can match, and one in "Curitiba,
  Brazil" can't. Given one for US, hybrid and "la", then a hybrid role in
  "Dallas, TX" can't match, and one in "LA, California" can.
- **0003-AC6.** Given these titles, then they're read as:

  | Title | Families | Generic |
  | --- | --- | --- |
  | Senior Front-End Engineer | `frontend` | no |
  | Senior Backend Engineer (Go) | `backend` | no |
  | Full Stack & Mobile Developer | `fullstack`, `mobile` | no |
  | Desenvolvedor(a) Fullstack Java/React Sênior | `fullstack` | no |
  | Engenheiro(a) de Software Front-End Sênior | `frontend` | no |
  | Site Reliability Engineer | `devops` | no |
  | Sr Data Platform Engineer | `data_engineer` | no |
  | Senior Software Engineer | none | yes |
  | Senior React Engineer | none | yes |
  | Software Engineer, Infrastructure | none | yes |
  | (Senior) Software Engineer | none | yes |
  | Engineering Manager | none | no |
  | Product Marketing Manager, Infrastructure | none | no |
  | Account Executive, Security | none | no |

  A role passes the family rule when any of its families is in the profile. A
  generic title passes only for a front end, back end, full stack or mobile
  profile, with a must-have skill in the title or two profile skills in the
  posting.
- **0003-AC7.** Given must-have React and nice-to-have TypeScript, then a
  full-stack role listing TypeScript but not React isn't returned, nor is
  one titled "Senior Full Stack (.NET, Angular)" whose posting mentions
  React. "Senior Frontend Engineer (JavaScript)" whose posting mentions React
  can be. Given a `mobile` profile with must-have Swift, then "Senior iOS
  Engineer" whose posting mentions Swift can be, with no `other_skills`.
  Given a `backend` profile with no skills, then "Senior Backend Engineer
  (Java)" can be, with no `other_skills`, and a generic title can't.
- **0003-AC8.** Given a senior profile, then a "Front End Engineer" with
  unknown level can match, with the caution `level_unknown`, and a junior
  one can't. Given a profile with junior, or with only lead or executive,
  then an unknown level never matches.
- **0003-AC9.** Given a minimum of 100,000 USD a year, then a role whose
  maximum is 90,000 isn't returned, one paying 80,000 to 120,000 can be, and
  one without a salary, or in a currency we can't convert, can be, with the
  caution `salary_unknown`. One with only a minimum, of 90,000, isn't.
- **0003-AC10.** Given a profile that reads only English, then a role with a
  German description isn't returned, and one whose language can't be
  determined can be, with the caution `language_unknown`.
- **0003-AC11.** Given matching roles, then their scores and order follow the
  Score table and its tie-breaks, and each one has exactly the reasons and
  cautions whose "When" it meets.
- **0003-AC12.** Given any request to `/api/matches`, including one that
  fails with a 500, then no table row changes, and no profile value appears
  in logs or error reports. No event sent from `/matches` carries a profile
  value or a role id.
- **0003-AC13.** Given the labelled set described under Verification, when
  the matcher runs on it, then at least 40 pairs are returned, at least 90%
  of those are labelled good, and at most 25% of the pairs it rejects are
  labelled good. The test prints all three numbers.
- **0003-AC14.** Given a match, when the person picks "Not for me", then it
  leaves the list, stays hidden after a reload, and can be undone. "Good
  match" marks the role, survives a reload and can be undone. Each sends the
  events exactly as described under Analytics.
- **0003-AC15.** Given filters on the listing and no saved profile, when the
  person follows the link to `/matches`, then the form is prefilled as
  described under Profile, the URL has no query string, and nothing is
  requested until a family is chosen and the form is sent. Given a direct
  visit without a saved profile, then the form is empty. Given a saved
  profile, then that one is used and the matches load.
- **0003-AC16.** Given no matches, then the page says there are none in the
  last 30 days and suggests what to widen, without showing roles that failed
  a rule. Given matches that are all hidden, then it says they're hidden and
  offers to undo. Given `capped`, then it says there may be more. Each
  answer shown sends one `matches_viewed`.
- **0003-AC17.** Given English or Portuguese, or blocked storage, then the
  page works, and every control can be reached and named by keyboard and
  screen reader. At 375 px wide, nothing overflows (checked by hand).
- **0003-AC18.** Given more than 200 candidates whose language isn't in the
  profile, then exactly 200 descriptions are read, one at a time, and
  `capped` is true. Given 10,000 open roles of which 5,000 are recent, then
  that worst case takes under 300 ms on a development machine, measured with
  a script and not in CI.
  **[post-deploy]** `/api/matches` answers in under 1 second on production
  for the 5 profiles, and memory stays within its usual range.
- **0003-AC19.** The README covers the page, the endpoint, the rules and the
  three events. `frontend/CLAUDE.md` lists the new route and says this page's
  text lives in its own dictionary.

## Constraints

- **Memory and CPU:** better-sqlite3 blocks the only process while it
  works, so the cost per request must stay small. The description cap and
  the route's own limit bound it (0003-AC2, 0003-AC18).
- **Privacy:** no cookies, nothing about the person stored on the server.
  The site's "no cookies, no accounts" line stays true.
- **Bundle:** the main bundle grows by at most 1 kB gzip; the page is its own
  chunk, with its own text. No new runtime dependency.
- **Sources:** no extra requests, and links keep going where the listing's
  go.

## Risks and rollback

- *Too few matches.* Some profiles get none in 30 days, as the junior data
  analyst did. The page must say it clearly (0003-AC16) rather than loosen
  the rules.
- *Good roles left out,* mostly remote ones that don't name a country.
  That's the price of precision, and the "missed" count in 0003-AC13 shows
  how high it is.
- *Rules tuned to a few profiles.* The labelled set must include roles not
  seen while writing them.
- *Wrongly closed roles don't appear.* Himalayas roles are stored as already
  expired and close within hours (`toIsoDate` in
  `backend/src/normalize/index.ts`). That bug gets its own fix. This feature
  works without it, but shows fewer roles.
- *Some worldwide roles stay hidden.* `remote_repeat` doesn't tell worldwide
  from unknown, so a worldwide copy can sit behind an unknown one that this
  matcher then leaves out. Accepted for now.
- *Skills the title reader misses.* `extractSkills` doesn't see "Go" in
  "Senior Go Engineer", so that title passes only on the posting's skills.
- *Short city names can match a state code:* "LA" also finds "New Orleans,
  LA". Accepted; writing the full name avoids it.
- *Rollback:* remove the route and the endpoint. There's no migration;
  what's left is two unused `localStorage` keys.

## Open questions

- [x] **1. Leave out roles whose eligibility we can't confirm?** Yes (owner,
      Dec 30, 2026). For the React profile 75 of the 302 roles in the pool
      fail this rule on its own, 53 of them senior or with no level. It was
      the clearest source of wrong matches in the study, but some of the 75
      are probably open to Brazil and just don't say so.
- [x] **2. Who labels the set for 0003-AC13, and when?** The owner (Dec 30,
      2026), about 120 pairs, once the matcher is written and before the page
      is published or linked. The endpoint may be live before that, with
      nothing linking to it. The steps are under Verification. It's
      done once before launch, unless it fails and the rules change; afterwards
      people rate their own matches.
- [x] **3. The name.** "Roles for your profile" and "Vagas para o seu perfil"
      (owner, Dec 30, 2026).
- [x] **4. Accounts first, or this first?** This first, with the profile in
      the browser; then accounts and the email alert together, in their own
      spec (owner, Dec 30, 2026).
- [x] **5. Points the implementation plan raised** (owner, Dec 30, 2026): a
      profile with no skills isn't filtered by the title's skills; the city
      matches whole words; hidden matches get their own message; the three
      extra test profiles; and a third of everything returned is held back.

## Verification

**The labelled set (0003-AC13).** It has to be fair, so:

1. Eight profiles: the 5 under Evidence and 3 broader ones:
   - mid or senior back end or full stack, US, remote (TypeScript or
     Python);
   - mid, senior or lead data engineer or data scientist, US, remote (Python
     or SQL);
   - senior or lead product manager, UK, remote or hybrid in London, no
     skills.
2. Once the matcher is finished, a script takes about 120 pairs from the last
   30 days, spread over the profiles:
   - about 60 it returns. A third of everything each profile returns is held
     back for step 5, then at most 15 of the rest are used per profile. If
     fewer than 40 are left in all, more profiles are added; the minimum
     doesn't drop.
   - about 60 it rejects, only from roles in the categories of the profile's
     families, starting with those that fail a single rule. `frontend`,
     `backend`, `fullstack` and `mobile` are software-development, `data_*`
     is data, `ml` is ai-ml, `product_manager` is product,
     `product_designer` is design, and the rest share their category's
     name. A few titles cross over ("Data Platform Engineer" is stored as
     devops), which is accepted here.
3. The owner labels the pairs on a local page that the same script writes. It
   isn't part of the site and is never deployed or committed. It shows one
   pair at a time, in mixed order: the profile, the role's title, company,
   location, level, skills and salary, a link to the posting, and "Yes" and
   "No". It doesn't show the matcher's answer, the score or the reasons.
   The owner opens each posting and judges from it, not only from the summary.
   Answers are kept in the browser, so the owner can stop and come back, and
   are exported as a file at the end.
4. The exported answers are stored in
   `backend/test/fixtures/match-labels.json`: the capture time, the profile,
   the label, and the role fields the matcher reads, with the detected
   language in place of the description. The test runs the matcher with the
   capture time as "now".
5. If it fails and the rules change, a second set is labelled from the pairs
   held back, new postings and, if needed, new profiles. The first one stays
   as a regression test.

| AC | Proved by |
| --- | --- |
| 0003-AC1 | |
| 0003-AC2 | |
| 0003-AC3 | |
| 0003-AC4 | |
| 0003-AC5 | |
| 0003-AC6 | |
| 0003-AC7 | |
| 0003-AC8 | |
| 0003-AC9 | |
| 0003-AC10 | |
| 0003-AC11 | |
| 0003-AC12 | |
| 0003-AC13 | |
| 0003-AC14 | |
| 0003-AC15 | |
| 0003-AC16 | |
| 0003-AC17 | |
| 0003-AC18 | |
| 0003-AC18 [post-deploy] | |
| 0003-AC19 | |
