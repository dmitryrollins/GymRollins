# 3D exercises: design

Status: approved by the owner on 2026-12-27, including the library's origin (see Risks) and the fork. Date: 2026-12-27.

Source: [cihataykas/talktofit-3d-exercises](https://github.com/cihataykas/talktofit-3d-exercises), version 2.0.2,
commit `bb23e63eb1ffb52d192842584e12abadb783ffe4`, MIT.

## Intent

Show how an exercise is done as a moving 3D body the user can turn, with the working muscles highlighted and the common
mistakes shown, where the app has two still photos or a body-part drawing today.

The owner asked for this library in the app and chose how it is delivered (see Approaches). The owner has not said what
prompted it. This design assumes the reason is a clearer how-to on the exercise screen, both when choosing an
exercise and between sets.

## Goals

- An exercise with a reviewed match plays in 3D at the top of its detail screen, wherever that screen opens from
  (Today, Library, a live workout).
- The user can turn the body, pause, and switch between the right form and each common mistake.
- Exercises in the coming week's plan play without signal once they have been fetched ahead.
- The screen is never worse than today: the photo or drawing shows until 3D is ready, and stays if 3D can't load.

## Non-goals

- 3D in list rows, the logging screen's hero, the Watch app, widgets or the Live Activity. Those keep photos.
- A female body or a body setting. The male body matches the current photos.
- New exercises in our library from their catalogue, or changes to our muscles, instructions or MCP tools.
- Hosting the files ourselves, or any server change.
- Deciding whether to keep generating our own AI photos. That stays an open owner decision.

## Anti-goals

- **Showing the wrong movement.** No 3D is better than a near miss.
- Hiding the photo behind a spinner, or showing an error where a photo would do.
- Breaking the build or old app versions because someone else's repository changed.

## What the user sees

    ┌──────────────────────────────┐
    │                              │
    │     3D body, moving          │   same 3:2 card as the photo
    │                        [⏸]  │
    └──────────────────────────────┘
     (Right form) (Elbows flare out) (Bar path drifts)   scrolls sideways

     Barbell Bench Press
     History and records                          >
     [ Instructions | Muscles | Equipment ]

- The photo shows first. 3D fades in over it when its first frame is drawn. There is no error message on failure.
- Dragging sideways turns the body, and pinching zooms. **Dragging up or down still scrolls the page.** The upstream
  player takes every drag, so this needs a change in our copy.
- "Right form" is selected at first. Choosing a mistake moves the camera to that part of the body and plays it, and
  the player marks the place. Choosing "Right form" returns to the whole body.
- The mistake row appears only when 3D is on screen.
- Tapping a muscle shows only that one (upstream behaviour). Colours are the player's `darkest` theme with the app's
  coral accent.
- The card carries the app's "AI" badge, like our own AI photos, with its own wording: the body and the movement are
  computer-made and the form may differ. It stays clear of the pause button.
- With Reduce Motion on, 3D opens paused and the user presses play.
- VoiceOver reads the card as one image named after the exercise and the selected form. Play/pause and the mistakes are
  ordinary labelled buttons.
- Low Power Mode opens it paused too. Playback stops when the screen is covered or the app leaves the foreground.

## Constraints

- The app targets iOS 26 with Swift 6 strict concurrency. The upstream player needs iOS 18 and RealityKit, and its
  package builds in Swift 5 mode.
- All upstream data is about 300 MB, about 190 MB for one body. A male clip is about 0.15 to 0.2 MB, and equipment
  adds 0 to about 0.9 MB in the exercises checked. The four male bodies plus the skin are about 5.7 MB, shared by all.
- A clip names its body and equipment only inside its own binary header, and names its body by SHA-256. All files must
  therefore come from one commit.
- jsDelivr serves the clips, bodies, skin and equipment at the pinned commit (checked 2026-12-27).
- The repository is public: no personal data in code, fixtures, docs or commit messages.

## Approaches

1. **Download when needed, from jsDelivr (chosen by the owner, 2026-12-27).** Small app, every matched exercise
   available, no deploy. An unplanned exercise needs signal the first time, and we depend on an outside host.
2. Bundle one body and about 100 exercises. Always offline and no download code, but tens of MB in the app and an app
   update for every addition.
3. Download from our own Cloudflare storage. Independent of the upstream repository, but needs an upload step, a server
   change and an approved deploy. It stays the fallback: only the base address changes.

## How it is built

### Matching

A build-time script, `scripts/map-3d-exercises.mjs`, follows `scripts/map-exercise-photos.mjs` and reuses its name rules.

- Automatic only when the normalized names are equal, the equipment agrees and the match is unique.
- Everything else goes through a curated file of aliases and vetoes, each with a one-line reason.
- Upstream has no equipment field, so equipment comes from its names, and "bodyweight" counts as equipment. A name with
  none ("Lat Pulldown", "Reverse Crunch") never matches automatically, except to a body-weight exercise. Otherwise it
  needs an alias: "cable reverse crunch" is not "Reverse Crunch".
- Grip, angle, stance and one-arm variants are different movements and are never aliased to each other.
- It writes a review document, like the photo one, listing every match, veto and uncovered common exercise.

A first count with slightly looser rules matched 121 of 1,324 library exercises, 10 of the 24 sample routine exercises and 29 of
the 78 Fitbod-import exercises. Many of the misses have a clear counterpart under another name.
**Done means** every sample-routine and Fitbod-import exercise has been decided by hand (alias, veto or no counterpart),
and every match that ships, automatic or alias, has been watched in the upstream web player against our instructions.
The builder does the watching and records it in the review document. The owner gets the list of doubtful ones.

### Manifest

The script also writes one bundled JSON file with the commit, the base address and, per matched library id, the upstream
catalogue entry (id, name, frames, fps, muscles, mistakes) and its file list. Each distinct file has a path, size and
SHA-256. The script reads each clip's header to find its body and equipment.

### Player

- The five upstream Swift source files are copied into a local package under `ios/Packages/`, with the MIT licence and a
  note of the commit and our changes. Not a remote package: that would clone the whole repository (over 200 MB) and
  break our builds if it disappeared.
- The app uses `ExercisePlayerView` through its own SwiftUI wrapper, because the upstream wrapper doesn't expose the
  ready and error callbacks the photo fallback needs.
- The upstream `Exercise` type clashes with ours. Only the wrapper file imports the package.
- Changes to the copied files stay small: the sideways-only drag, and whatever Swift 6 needs.

### Download and storage

- A new store, separate from `ExercisePhotoStore`, which accepts only images and flattens file names. It keeps the
  upstream folder layout the player reads, in Application Support and excluded from backup, because the system may
  empty Caches at any time and that would break the no-signal goal.
- Https only, through `PhotoURLPolicy`. Each file's size and SHA-256 are checked before it is moved into place.
  An exercise plays only when all its files are present.
- Files are grouped by commit. When an app update pins a new commit, the old folder is deleted.
- Limit: 200 MB. Over it, the least recently used exercises outside the coming week go first. Shared files go only when
  no kept exercise needs them.
- Settings gets one row showing the space used, with a button to remove the downloads.

### Fetching ahead

- Covers matched exercises in the plan for today and the next six days, including changes made to single dates.
- Runs in the background at launch and after the plan changes, one exercise at a time, nearest day first.
- Only on an unmetered connection, never in Low Data Mode or Low Power Mode. Opening an exercise downloads it on any
  connection.
- Failures are silent and retried at the next launch.
- Changes to a later date raise no change signal in the app today, so one has to be added.

## Credits, licences and privacy

- `docs/licenses/` gets a page for the library, including where its parts come from. `CREDITS.md` gets a line.
- Both MIT texts ship in the app: the library's and gym3d's, which made the gym machines and requires it.
- The TalktoFit name is used only for credit. Its logo is not licensed and is not used.
- The credit line says the movements are computer-made, not recorded from a person.
- jsDelivr already serves our photos, so there is no new recipient of data. No user data is sent.

## Testing

- Script: matching rules, vetoes, header reading and manifest output, on small made-up inputs.
- Store: hash mismatch, partial download, offline, eviction that keeps shared files, change of commit.
- Fetch-ahead: which exercises are chosen, and that it stays off on metered or Low Data connections.
- UI tests use no network. Under `-uiTesting` there is no 3D by default, so the current photo tests keep passing; a
  launch flag supplies a stand-in player to test the mistake row, pause and fallback.
- On a real iPhone, checked by hand: smooth playback, page scrolling over the player, and airplane mode after a
  fetch-ahead.

## Risks

- **Origin.** Upstream took version 1 down and rebuilt it as version 2, days before this was written. Its provenance
  page says this was "not a strict clean room". The bodies were generated with Tripo on a paid plan.
- **Young project.** We pin a commit and copy the player source. A full copy of the pinned repository is kept as a
  GitHub fork, `dmitryrollins/talktofit-3d-exercises` (made and checked 2026-12-27). jsDelivr serves the fork too,
  so if upstream disappears an app update with the fork's address restores downloads. Until then, installed versions
  keep what they have downloaded and show photos for the rest.
- **Form accuracy.** Movements are calculated, not recorded. A match that looks wrong is vetoed.

## Left to the builder

Type and file names, the manifest's exact shape, the look of the pause button and mistake row within the existing design
system, download concurrency within one exercise, and how the work is split into steps.
