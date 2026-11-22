# Data features: volume, weekly sets, records, bodyweight trend, monthly report, measurements, strength score, load

The owner chose on 2026-11-22 to build all eight data features from the owner's private design canvas ("GymRollins data
features": 8 feature screens plus the screens they plug into), body measurements last. Builds on native design stage 1
(`docs/specs/2026-11-16-native-design-stage-1-design.md`) and its look (`docs/design/STYLE.md` is the older look; stage 1
replaced it). Branch `feat-data-features`, from `feat-native-design` ae4bf62.

The canvas uses made-up sample numbers. So does everything this spec leads to: seeds, fixtures, tests and screenshots use
the sample lifter (`SampleSeed`, `-seedSample`), never real training or Health data.

## 1. Why

The app records a lot but shows little of it back: one e1RM chart per exercise, this week's sets per muscle, a raw
bodyweight line and a streak. The owner trains for steady strength and a lean bodyweight gain, and wants to see, without
asking an agent, whether volume is going up, which muscles are under-trained, where the records stand, whether the
weight trend is on pace, how a month went, how strong each lift is, and whether training load is spiking.

## 2. Decisions

| # | Decision | Why |
|---|---|---|
| 1 | **All eight features, in four stages** (§9), body measurements last. | Owner's choice ("All 8"). Measurements is the only one that needs a server change. |
| 2 | **Every number follows the profile's unit** (kg or lb, cm or in), including the screens that print kg today: the exercise history chart, the summary's record lines, Body › Weight and Body › Strength. | The canvas is in the owner's unit; a screen in the other unit reads as a bug. Agreed with the owner. |
| 3 | **Weigh-ins stay stored in kg, unrounded.** A weight typed in lb is converted once and never rounded, so it shows back as typed. No `w_lb` column. | `bodyweight.w_kg` is a REAL; a full-precision kg round-trips to the typed lb at one decimal. Avoids a migration. Builder's call, told to the owner. Verified end to end in stage 1 (entry → store → sync → pull). |
| 4 | **Records come from the whole history, by one rule (§3.3)**, every time they are shown: summary, Records, Log badges, monthly report. | Today they are found only when a live workout finishes, so imported, agent-logged and edited workouts have none, and each workout keeps its records as they stood then. Agreed with the owner. |
| 5 | **The stored `records` JSON keeps its current format and kinds** (`e1RM`, `repsAtWeight`, `volume`); the app keeps writing it at finish. Screens never read it. | `RecordKind` is a closed `Codable` enum: a new kind would fail to decode on builds 1–12, which still sync. Builder's call. |
| 6 | **Strength score uses squat, bench and deadlift only**, the lifts the OpenPowerlifting standards cover. Overhead press, rows and pull-ups are not scored, and the screen says so. Balance is upper body against lower body; the canvas' push-against-pull is dropped. | No public-domain standard exists for the other lifts, and the project uses only OpenPowerlifting data (never strength-website tables). Builder's call, told to the owner. |
| 7 | **Training load is minutes × effort per GymRollins workout.** A workout with no effort counts at the average effort of the rated ones in the 28 days, or 5 when none is rated, and the screen says how many were filled in. Outside workouts are not counted. | Only workouts with stage 1 measurements have an effort. Builder's call, told to the owner. |
| 8 | **Agents read body measurements behind the existing "Read bodyweight" switch**, inside `get_bodyweight`. No new agent tools for the derived numbers (records, trend, score, load). | Measurements are new raw data; agents can derive the rest from data they already read. Agreed with the owner. |
| 9 | **The canvas' target ranges for weekly sets are samples**; the app keeps the owner's targets from Settings › Weekly targets. | They already exist and are editable. |
| 10 | **Today changes nothing.** | The canvas: "Nothing new on Today." |

## 3. Shared rules (GymCore, pure, tested)

### 3.1 Sets that count

- A **working set** is done and not a warm-up (`WorkoutMetrics` today). Volume, records and rest use working sets.
- A **hard set** is `HardSets` today (done, not a warm-up, with reps or time); weekly sets keep its fractional muscle
  counting (`MuscleLoads`, secondary muscles half).
- **Set volume** = weight × reps × multiplier. A set with no weight (bodyweight moves) adds no volume. Timed and cardio
  exercises add no volume and have no records.

### 3.2 Weeks, months and units

- Weeks are ISO Monday–Sunday in the device's time zone, as `WeeklySets` does; months and years are calendar months and
  years in the device's time zone. A workout belongs to the period of its `startedAt`. One helper serves every feature.
- One formatting helper turns kg and cm into the profile's unit with a fixed number of decimals per quantity (bodyweight
  one, set weights as entered via `weightLb`, volume none with grouping, lengths one).

### 3.3 Records (one rule)

Per exercise, replaying its finished working sets in time order:

| Record | Value | Kept |
|---|---|---|
| Estimated 1RM | best e1RM of a set (`OneRepMax`, Epley, 1–12 reps) | value, set, workout, date |
| Heaviest | heaviest weight of a set | same |
| Best weight for N reps, N ∈ {1, 3, 5, 8, 10, 12} | heaviest weight done for **at least** N reps | same, per N |
| Best set | highest single-set volume | same |
| Best session | highest session volume for the exercise | value, set count, workout, date |

- A record is **new in a workout** when that workout beats the best before it. An exercise's first session sets bests
  silently, as today.
- Comparisons are in kg with a 0.01 kg tolerance, so a pound weight re-entered exactly never counts as a record.
- The replay runs once per screen load over the workouts it needs, not once per row.
- The e1RM record history (for the Records chart) is the running maximum, one step per session that raised it.

### 3.4 Session series (exercise history and Volume)

One value per session for an exercise, by metric: **1RM** best e1RM; **Weight** heaviest working-set weight; **Volume**
session volume; **Reps** total working reps.

## 4. Exercises: exercise history, Records, Library, summary (stage 1)

- **Exercise history** (`ExerciseHistoryView`) gets a three-way switch: **History | Trends | Records**.
  - Trends: a metric switch **1RM | Weight | Volume | Reps** (the selection is kept with `@AppStorage`), three stats —
    Last session, Best, Since ⟨first month shown⟩ as a % change — and a line chart of the last 10 sessions with the best
    point in record amber. The chart's axis and stats use the profile unit.
  - Records: the Records content below, in place.
- **Records** (the canvas board "3 Records per exercise"):
  - Top row: Estimated 1RM (amber), Heaviest, Best session.
  - "Best weight by reps": a row per N in §3.3 that has a value, with its date and a **New** badge when it was set in the
    exercise's latest session; a row opens that workout's detail.
  - Best set ("w × r on date") and Best session ("n sets on date"); each opens its workout.
  - "Estimated 1RM record over time": a step chart of §3.3's running maximum.
  - With no working sets yet: "No records yet. Finish a set of this exercise to start."
- **Library's exercise detail** gets a row **History and records** ("⟨n⟩ sessions. Best estimated 1RM ⟨value⟩") above the
  Instructions | Muscles | Equipment switch; it opens exercise history. Hidden for an exercise never done.
- **Workout summary**: the NEW RECORDS card lists §3.3's new records for this workout (most important first: e1RM,
  heaviest, best for N reps, best set, best session), each line in the profile unit, e.g. "Estimated 1RM, up from ⟨old⟩";
  each row opens Records for that exercise. Log's record badges count the same records.

## 5. Trends (stage 2)

### 5.1 Log › Trends card and Volume

- Log gets a **Trends** card under the streak with three rows: **Volume** ("⟨this week⟩ this week") → Volume;
  **⟨Month⟩ report** ("⟨n⟩ workouts, ⟨n⟩ new records", the last full month) → Monthly report (stage 3);
  **Load and rest** ("⟨Easing | Steady | Spiking⟩. Average rest ⟨m:ss⟩") → Load and rest (stage 3). Rows appear as their
  stage lands.
- **Volume** screen ("All training, last 12 weeks"):
  - Weekly volume: This week (data colour), Last week, 4-week average (the four full weeks before this one); bars for the
    last 12 weeks, the current week bright, earlier weeks dim; a footnote "Weight × reps over finished working sets.
    Warm-ups are left out."
  - An exercise card for the exercise with the most sessions in the 12 weeks, with §4's metric switch, stats and chart;
    its title opens exercise history.
  - Empty state when no working sets in 12 weeks.

### 5.2 Weekly sets over 8 weeks

- Body › Muscles' Weekly sets card gets a row **Last 8 weeks** → **Weekly sets** screen ("Hard sets per muscle, last 8
  weeks"):
  - This week: how many muscle groups are In range, Above, Under their targets.
  - A legend (Under grey, In range data colour, Above amber, Target band).
  - A row per muscle group that has a target: this week's sets and the target ("14 sets, target 10–20" / "above" /
    "under"), and 8 small bars, one per week, coloured by where that week landed, over the target band.
  - The current week is partial; its bar is drawn the same but the row's text says "so far" until Sunday.
- Needs the weekly-sets rule looped over 8 weeks from a 56-day fetch (only the current week is computed today).

### 5.3 Bodyweight trend

- **Trend weight**: an exponentially weighted average of weigh-ins with a 10-day time constant that respects gaps
  (α = 1 − e^(−Δdays/10)); one value per day with a weigh-in, several weigh-ins on one day averaged first.
- **Per week**: trend today minus trend 7 days earlier. This replaces the 56-day least-squares slope (`BodyTrend`) in
  the app, so the Body tab and the screen agree. The server's `get_bodyweight` slope is unchanged (§10).
- **Target pace**: the weekly rate needed to reach the profile's goal weight by its goal date from today's trend (as
  `BodyTrend` computes now); the on-pace band is ±20% of it.
- Body › Weight: the chart gets the trend line through the weigh-in dots; the goal card's rate text uses the trend; a
  row **Trend and pace** ("⟨x⟩ a week under | over | on target") → **Bodyweight** screen.
- **Bodyweight** screen ("Trend, last ⟨range⟩", + adds a weigh-in): Trend weight, Per week, Target pace; range chips
  1M | 3M | 6M | 1Y; the chart (dots, trend line, dashed target-pace line); a pace scale from 0 to twice the target
  pace with the band and the current pace; a sentence "At this pace you reach ⟨goal⟩ around ⟨date⟩. Target pace gets
  there around ⟨goal date⟩." (or "…not at this pace" when moving away); Weekly averages for the last 4 weeks with the
  change from the week before.
- With no goal set, the pace parts are hidden; with fewer than 2 weigh-ins, the trend parts say "Add weigh-ins to see
  your trend."

## 6. Reports (stage 3)

### 6.1 Monthly report

- Period switch **Week | Month | Year**; the screen opens on the last full period of that kind, with chevrons to step to
  earlier ones; the header shows the period ("October 2026").
- Tiles, each against the period before: Workouts (count), Volume (% change), Hard sets (difference), Time (total, and
  minutes per workout).
- Records: "⟨n⟩ new" with the two most important (§4's order) and "See all ⟨n⟩ records" listing them; a row opens
  Records for that exercise.
- Active days: "⟨n⟩ of ⟨days⟩, longest run ⟨n⟩ weeks" and a calendar of the period (month: day grid; week: 7 days; year:
  12 month rows with active-day counts). Active days count GymRollins workouts and outside workouts of 10 minutes or more
  (the streak's "any activity counts" rule); the longest run is the streak rule's weeks.
- Share: renders the report card as an image and opens the share sheet. No numbers leave the phone otherwise.

### 6.2 Training load and rest

- **Load** per workout = active minutes × effort (§2 decision 7), effort from the workout's measurements (rated, else
  Health's estimate, else filled in).
- Last 7 days (sum), 28-day weekly (28-day sum ÷ 4), Ratio (7-day ÷ 28-day weekly, two decimals); a bar chart of daily
  load for 28 days with the last 7 days highlighted; a ratio scale 0.5–1.7 with **Easing** below 0.8, **Steady**
  0.8–1.3, **Spiking** above 1.3; one sentence ("This week is ⟨x⟩% above your 28-day average, near the top of the steady
  range."); the footnote "Load is minutes × effort for each workout." plus how many efforts were filled in.
- Fewer than 14 days of history: the ratio and band are hidden ("Needs 2 weeks of training").
- **Rest between sets**: the gap between consecutive finished sets (`completedAt`) of the same exercise in a workout,
  gaps over 15 minutes left out. Last 7 days average, and split into **Big lifts** and **Accessories** by the existing
  rest-suggestion keyword rule; then the last workouts with their average rest.

### 6.3 Strength score

- Per lift (squat, bench, deadlift), from `StrengthStandards` and the best e1RM in 365 days, as Body › Strength does now:
  a **score 0–100**, 20 points per level band (Beginner 0–20, Novice 20–40, Intermediate 40–60, Advanced 60–80, Elite
  80–100), linear between the band's thresholds, capped at 100.
- **Strength score** = the mean of the scored lifts, "from ⟨n⟩ lifts"; its level is its band; "Up ⟨n⟩ since ⟨month⟩"
  against the score 12 weeks ago (computed with the e1RMs and bodyweight as they were then).
- Screen: the score with a five-level scale; Lifts (e1RM, × bodyweight, score), strongest first; Balance: Upper body
  (bench) against Lower body (mean of squat and deadlift) with a short bar each; one sentence naming the lowest lift and,
  when the gap is 5 points or more, which side is behind; the note "Overhead press, rows and pull-ups have no public
  standard, so they aren't scored."
- Body › Strength gets a **Strength score** card on top ("⟨score⟩ Strength score. ⟨Level⟩, from ⟨n⟩ lifts") → the
  screen. Missing sex, birth year or weigh-in shows the same prompt as the strength-level card.

## 7. Body measurements (stage 4)

- **Sites**: shoulders, chest, arms, waist, thighs, calves; one value each, measured on one side. Stored in cm,
  unrounded; shown in in for a lb profile and cm for a kg profile, one decimal.
- **An entry** is one measuring session: a date and any of the six values (at least one). Add with a sheet (six optional
  fields and a date); delete by swipe in the screen's list. No editing; delete and re-add.
- **Measurements** screen ("Last measured ⟨date⟩", + adds): site chips (all six); for the chosen site: now, change since
  the first entry in 12 weeks, entry count, and a line chart; then Latest and change for every site; an Add button; the
  tip "Measure on the same morning each week, before training."; the entry list.
- Body › Weight gets a **Measurements** card ("Waist ⟨x⟩, chest ⟨y⟩. Last measured ⟨date⟩") → the screen; with no
  entries it reads "Add your first measurements".

## 8. Data and server (stage 4 only)

- Migration `0015_body_measurements.sql`: table `body_measurements` (`id`, `user_id` cascade, `measured_at`, one nullable
  REAL column per site with a CHECK of 10–250 cm, a CHECK that at least one is set, `client_updated_at`, `updated_at`,
  `deleted_at` tombstone), a pull index, and a storage cap counted in its own table with triggers, following
  `0013_health_activities.sql` (the `account_rows` CHECK can't take a new table without a rebuild).
- Sync: a new `/v1/sync` entity in `entities.ts`, modelled on `bodyweight` (own id, tombstone, cap); GymData record and
  repository, GymSync DTO and transport, pushed and pulled in the round after bodyweight. Limits in `DomainLimits` and
  `domain-limits.ts`, covered by the drift test.
- MCP: `get_bodyweight` adds the entries in its window, behind the `body` switch; the tool description says so.
- Account deletion removes them (cascade), and the wipe-cost note grows by the cap.
- **Rollout:** with the owner's approval, each step on its own: a D1 bookmark, migration 0015, the Worker deploy. Only then
  a build that syncs measurements, asked before upload. Builds 1–12 never call the new route.

## 9. Stages

Each stage is its own plan (kept outside the public repo), built test-first, with the whole app suite green, simulator
screenshots on sample data next to the canvas boards for the owner, and local commits; pushing waits for the owner.

1. **Exercises:** §3 shared rules, units (decision 2) and weigh-in precision (decision 3), §4.
2. **Trends:** §5.1 (Volume row only), §5.2, §5.3.
3. **Reports:** §6.1, §6.2, §6.3 and their Log and Body entry points.
4. **Measurements:** §7, §8.

## 10. Not in this work

- New agent tools or agent text for records, trend, score or load; porting §3.3 or the trend to the server
  (`get_training_summary` keeps e1RM-only records, `get_bodyweight` its 4-week slope, server weeks stay UTC).
- Outside workouts in training load; heart-rate zones; editing a measurement entry.
- Changing Today, the tab bar or the header.
- Changing stored records or their sync format.

## 11. Testing

- **GymCore:** §3's rules with exact cases: working and hard sets, period helpers across time zones and DST, the record
  replay (first session silent, ≥N reps, tolerance, ties, deletes), session series, weekly sets over 8 weeks, the trend
  (gaps, same-day averaging, rate), target pace, load (filled-in effort, ratio bands), rest (15-minute cut, same exercise
  only), strength score (band edges, cap, mean, change), report tiles.
- **GymData:** queries over the needed windows; weigh-in precision (lb in → same lb out after save and sync round-trip).
- **Server and sync (stage 4):** migration checks, the entity (ranges, other users refused, tombstones, cap), pull
  order, `get_bodyweight` with the switch on and off, the drift test.
- **UI:** each new screen's identifiers on sample data, empty states, unit switching, accessibility text sizes and the
  accessibility audit on every new screen; chart descriptions for VoiceOver (`accessibilityChartDescriptor`).
- **Screenshots for the owner at each stage's end**, next to the matching canvas boards.
