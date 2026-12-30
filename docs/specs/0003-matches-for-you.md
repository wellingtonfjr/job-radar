# 0003 Matches for you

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
stores anyone's address. Email is a later spec that reuses the same matcher.

## Goals

- A person describes what they want once, in a short profile, and sees the
  roles from the last 30 days that fit it, each with the reasons it fits.
- Precision over volume: when we can't tell whether a role fits, it's left
  out. An empty list is a valid answer, and the page says so plainly.
- The profile stays in the browser. The server uses it to answer and keeps
  nothing.
- We can measure whether matches are good, without knowing who judged them.

## Non-goals

- **Email, sign-up, or any personal data on the server.** Separate spec. It
  also needs a domain we control (sender DNS records can't be set on
  `fly.dev`), a privacy page and a backup policy. Proposed gate to start it:
  at least 80% "good match" over at least 30 votes (see 0003-AC14).
- **Changing the listing's own filters,** including how its country filter
  treats roles with no known country.
- **Fixing the data the matcher reads** (for example, region names in
  Spanish such as "Sudamérica" aren't recognized). Those are bug fixes with
  their own PRs; they improve matches without changing this spec.
- **AI or embeddings, learning from saved or applied roles, CV upload.**
- **Reading eligibility from the description** ("must be based in…").
- Several profiles per person, or syncing one across devices.

## Design

### Profile

Kept in `localStorage` under `job-radar:matchProfile`. If storage is
unavailable it lives in memory for the page load, as saved roles do.

| Field | Values |
| --- | --- |
| `families` | 1 to 3 role families from the table below |
| `mustHave` | 0 to 2 skills from our known skill names; a role needs at least one |
| `niceToHave` | 0 to 5 skills |
| `seniority` | 1 to 3 of the existing levels |
| `country` | one country code |
| `workplace` | 1 to 3 of remote, hybrid, onsite |
| `city` | text, 2 to 60 characters; required with hybrid or onsite |
| `minSalaryUsdYear` | optional |
| `languages` | 1 or more of en, pt, es, de, fr, nl: posting languages the person reads |

The form starts from the current filters: skills (the first becomes
`mustHave`, the next five `niceToHave`), seniority, country, workplace and
minimum salary, each cut to its limit. Languages start as English plus the
site's language. The search text `q` is never copied.

### API

`POST /api/matches` with the profile as JSON. A POST so the profile never
appears in a URL, and so never in access logs, analytics or the browser
history. It follows the report endpoint (`backend/src/api/reports.ts`):
JSON only, cross-site requests refused, under the existing per-minute limit.
It writes nothing and sends `Cache-Control: no-store`.

The response is `{ matches: [{ job, score, reasons, cautions }], capped }`,
where `job` has the listing's shape. Reasons and cautions are codes with
values, translated by the frontend.

### Matcher

A new `backend/src/matching/` module: pure functions over a job row and a
profile, so the email spec can reuse them. SQL first narrows by the cheap
hard rules without reading descriptions; the rest runs row by row.

**Hard rules.** A role that fails one is left out:

| Rule | Passes when |
| --- | --- |
| Listed | open, `canonical = 1`, `remote_repeat < 2` (as the listing does with a country) |
| Recent | first seen in the last 30 days, and published in the last 30 days when it has a date |
| Eligible | the profile's country is in `allowed_countries`; or the role is remote, `allowed_countries` is null and a location matches `UNRESTRICTED_PATTERN` (worldwide, anywhere, global…). Null without such a location is unknown, so it fails |
| Work mode | the role's workplace is in the profile; hybrid and on-site also need the country listed and the city in a location's text, ignoring case and accents |
| Family | the title names one of the profile's families. A title that names only other families fails. A **generic** title (names no family but says software engineer, developer or the Portuguese equivalents) passes only for front end, back end, full stack or mobile, and only with a `mustHave` skill in the title or at least two profile skills in the posting |
| Skills | the posting has at least one `mustHave` skill, when any is given; and if the title names known skills, at least one is in the profile |
| Level | the role's seniority is in the profile. An unknown level passes only when the title names the family and the profile has neither intern nor junior |
| Salary | fails only when the published maximum, in USD a year, is below the minimum. A missing salary never fails |
| Language | `detectLanguage` of the description is in the profile, or can't be determined |

Families, matched on the title without accents, in English and Portuguese:

| Id | Titles such as |
| --- | --- |
| `frontend` | front end, web developer, UI engineer |
| `backend` | back end |
| `fullstack` | full stack |
| `mobile` | mobile, iOS, Android, Flutter, React Native |
| `devops` | DevOps, SRE, platform engineer, infrastructure, cloud engineer |
| `data_engineer` | data engineer, analytics engineer, engenheiro de dados |
| `data_analyst` | data analyst, BI analyst, analista de dados |
| `data_scientist` | data scientist, cientista de dados |
| `ml` | machine learning, AI engineer |
| `qa` | QA, test engineer, SDET |
| `security` | security, segurança |
| `product_manager` | product manager, product owner, gerente de produto |
| `product_designer` | product designer, UX, UI designer |

**Score.** It only orders the list; there's no cutoff, because in the
study a threshold hardly changed the result:

| Signal | Points |
| --- | --- |
| Family named in the title (generic title) | 30 (10) |
| Level known | 20 |
| A profile skill in the title | 20 |
| Each profile skill in the posting after the first | 5, up to 15 |
| Country listed (worldwide) | 10 (5) |
| Salary published | 5 |
| Apply goes to the employer | 5 |
| Each skill in the title that isn't in the profile | -15, down to -30 |

Ties go to the most recently first seen, then by id. Descriptions are read
one at a time, in score order, only for the language rule, until 50 roles
have passed. `capped` is true when more candidates were left unread.

### Page

A new route, `/matches`, linked from the results header next to RSS and from
the listing's empty state. It has the profile form, then the list: each role
with its reasons ("Senior · React in the title · open to Brazil") and
cautions ("salary not stated", "also asks for Java"). It loads lazily.

Each role has "Good match" and "Not for me". The second hides the role, can
be undone, and offers a reason: stack, level, location, company, already
applied, other. Answers are kept in `localStorage` under
`job-radar:matchFeedback`, the newest 500.

### Analytics

Two new events, never with the profile or the role's id: `matches_viewed`
(`results`, `capped`) and `match_feedback` (`verdict`, `reason`).

## Evidence

A prototype of these rules, without the language rule, ran on Dec 29, 2026
over the public API (roles posted in the last 30 days):

| Profile (must have) | Pool | Matches 7 d | 14 d | 30 d |
| --- | --- | --- | --- | --- |
| Senior front end or full stack, Brazil, remote (React) | 291 | 6 | 8 | 17 |
| Junior data analyst, São Paulo, any mode (SQL) | 113 | 0 | 0 | 0 |
| Mid or senior back end, Berlin, any mode (Java or Kotlin) | 372 | 1 | 2 | 8 |
| Mid or senior DevOps, Portugal, remote (Kubernetes or Terraform) | 37 | 2 | 2 | 6 |
| Mid or senior product designer, Brazil, remote (Figma) | 27 | 1 | 3 | 5 |

The pool is what category, country and work mode return today. Read by title
only, all 17 React matches look plausible; two pair React with Java, and two
are "forward deployed" roles that may not suit everyone. Limits: it was a
holiday week, the rules were tuned on this same data, and descriptions
weren't read, so real precision will be lower. 0003-AC13 is the real test.

## Acceptance criteria

- **0003-AC1.** Given a valid profile, when it's posted to `/api/matches`,
  then the answer is 200 with at most 50 matches, each with a job in the
  listing's shape, a score, at least one reason and a list of cautions, and
  `Cache-Control: no-store`.
- **0003-AC2.** Given a body that isn't JSON or a cross-site request, then
  the answer is 415. Given a profile that breaks a limit in the Profile table
  (no family, a skill we don't know, hybrid without a city…), then it's 400
  naming the field, without echoing its value.
- **0003-AC3.** Given a closed role, a non-canonical copy, a role first seen
  31 days ago, and a role first seen today but published 31 days ago, then
  none is returned. Given an undated role first seen today, then it can be.
- **0003-AC4.** Given a profile for BR and remote, then remote roles located
  in "Brazil", "LATAM" and "Remote, Global" can match, and remote roles
  located in "Palo Alto", in "Remote" alone, or with no location can't.
- **0003-AC5.** Given a profile for BR, hybrid and "sao paulo", then a hybrid
  role in "São Paulo, Brazil" can match, and one in "Curitiba, Brazil"
  can't.
- **0003-AC6.** Given a `frontend` profile, then "Senior Front-End Engineer"
  matches the family and "Senior Backend Engineer (Go)" doesn't, even when
  its description mentions React. Given "Senior Software Engineer", then it
  passes only with a must-have skill in the title or two profile skills in
  the posting. Given a `product_designer` profile, then a generic title
  never passes.
- **0003-AC7.** Given must-have React and nice-to-have TypeScript, then a
  full-stack role listing TypeScript but not React isn't returned, nor is
  one titled "Senior Full Stack (.NET, Angular)" whose posting mentions
  React.
- **0003-AC8.** Given a senior profile, then a "Front End Engineer" with
  unknown level can match, with the caution "level not stated", and a junior
  one can't. Given a junior profile, then an unknown level never matches.
- **0003-AC9.** Given a minimum of 100,000 USD a year, then a role whose
  maximum is 90,000 isn't returned, one paying 80,000 to 120,000 can be, and
  one without a salary can be, with the caution "salary not stated".
- **0003-AC10.** Given a profile that reads only English, then a role with a
  German description isn't returned, and one whose language can't be
  determined can be.
- **0003-AC11.** Given two matching roles, then the order follows the Score
  table, with ties broken by first seen (newest first) and then id, and each
  reason corresponds to a rule or signal the role really met.
- **0003-AC12.** Given any request to `/api/matches`, then no table row
  changes, and neither the profile nor any part of it appears in logs, error
  reports or analytics events.
- **0003-AC13.** Given a labelled set of at least 100 role and profile pairs
  over the 5 profiles above, judged by the owner and not used to write the
  rules, when the matcher runs on it, then at least 90% of the pairs it
  returns are labelled good. The test prints precision and how many good
  pairs it missed.
- **0003-AC14.** Given a match, when the person picks "Not for me", then it
  leaves the list, can be undone, and stays hidden after a reload; and one
  `match_feedback` event is sent with only the verdict and reason.
- **0003-AC15.** Given filters on the listing, when the person opens the
  page for the first time, then the form is prefilled as described under
  Profile, without `q`. Given a saved profile, then that one is used and the
  matches load.
- **0003-AC16.** Given no matches, then the page says there are none in the
  last 30 days and suggests what to widen, without showing roles that failed
  a rule.
- **0003-AC17.** The page works in English and Portuguese, from phone width,
  by keyboard, and with storage blocked.
- **0003-AC18.** Given 10,000 open roles, of which 5,000 are recent, then a
  request finishes in under 300 ms on a development machine, and descriptions
  are read one at a time, never more than one in memory.
  **[post-deploy]** `/api/matches` answers in under 1 second on production
  for the 5 profiles, and memory stays within its usual range.
- **0003-AC19.** The README covers the page, the endpoint, the rules and the
  two events, and `frontend/CLAUDE.md` lists the new route.

## Constraints

- **Memory and CPU:** better-sqlite3 blocks the only process while it
  works, so the cost per request must stay small (0003-AC18).
- **Privacy:** no cookies, nothing about the person stored on the server.
  The site's "no cookies, no accounts" line stays true.
- **Bundle:** the main bundle grows by at most 1 kB gzip; the page is its own
  chunk. No new runtime dependency.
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
- *Wrongly closed roles don't appear.* On Dec 29, 2026 the public stats
  showed no open Himalayas role, and the last audit found most sampled
  closures there and on SmartRecruiters were wrong. It's being investigated
  separately. This feature works without the fix, but shows fewer roles.
- *Rollback:* remove the route and the endpoint. There's no migration;
  what's left is two unused `localStorage` keys.

## Open questions

- [ ] **1. Leave out roles whose eligibility we can't confirm?** Proposed:
      yes. For the React profile this rule removed 53 of the 291 roles in
      the pool, the clearest source of wrong matches in the study.
- [ ] **2. Who labels the set for 0003-AC13, and when?** Proposed: the
      owner, about 100 pairs, before the matcher is tuned further. The
      implementation prepares the list; only the judgement is manual.
- [ ] **3. The name.** Proposed: "Matches for you" and "Vagas para você".

## Verification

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
