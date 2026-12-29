# 3D exercises: design

Status: approved by the owner on 2026-12-27, including the library's origin (see Risks) and the fork.
The look was approved the same day from a clickable mockup. Date: 2026-12-27.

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
- New exercises in our library from their catalogue, or changes to our muscles or MCP tools. Our instructions change
  only where they contradict the exercise itself (`scripts/exercise-text-overrides.json`).
- Hosting the files ourselves, or any server change.
- Deciding whether to keep generating our own AI photos. That stays an open owner decision.

## Anti-goals

- **Showing the wrong movement.** No 3D is better than a near miss.
- Hiding the photo behind a spinner, or showing an error where a photo would do.
- Breaking the build or old app versions because someone else's repository changed.

## What the user sees

    ┌──────────────────────────────┐
    │        ( 3D | Photos )       │
    │                              │
    │     3D body, moving          │   10:9 card with 3D, 3:2 without
    │                              │
    │ [AI]                    [⏸]  │
    └──────────────────────────────┘
     (Right form) (Elbows flare out) (Bar path drifts)   scrolls sideways

     Barbell Bench Press
     History and records                          >
     [ Instructions | Muscles | Equipment ]

**The card**

- The photo shows first. 3D fades in over it when its first frame is drawn. There is no error message on failure.
- The card is 10:9 when the exercise's 3D files are already on the phone, from the moment the screen opens. Otherwise it
  opens at today's 3:2 and grows once, when the download finishes. If the player fails it goes back to 3:2.
- With no 3D version, or no signal and nothing downloaded, the screen is exactly as today: no switch, no mistakes.
- In the 10:9 card the photos keep their full width, with a plain band above and below.

**3D and photos**

- The card has two pages: 3D, then the moving start and end photos the app has today.
- A "3D | Photos" switch at the top centre changes page and always works.
- Swiping left from a 44 pt strip at the card's right edge goes to the photos. Swiping right anywhere on the photos goes
  back. A swipe counts from 20% of the card's width; a shorter one springs back. A tap on the photos still flips them.
- 3D shows first. After that the app opens on whichever side was used last, on every exercise.
- 3D pauses while the photos show.
- An exercise that has 3D but no photos has no switch and no second page (our call, not in the mockup).

**Turning the body**

- Dragging sideways turns the body, and pinching zooms. **Dragging up or down still scrolls the page**, and turning the
  body never triggers the system's swipe back. The upstream player takes every drag, so this needs a change in our copy.
- Tapping a muscle shows only that one (upstream behaviour). Colours are the player's `darkest` theme with the app's
  coral accent.

**Forms**

- "Right form" is selected at first, and is green when selected (`Theme.success` on `Theme.successFill`). A selected
  mistake is red (`Theme.primaryFill`).
- Choosing a mistake moves the camera to that part of the body and plays it, and the player marks the place. Choosing
  "Right form" returns to the whole body. Choosing either while the photos show goes back to 3D.

**Labels and accessibility**

- The 3D page carries the app's "AI" badge at the bottom left, with its own wording: the body and the movement are
  computer-made and the form may differ. Play/pause is at the bottom right. The photos keep their own badge and credit.
- With Reduce Motion on, 3D opens paused and the user presses play, and pages change without sliding.
- VoiceOver reads the card as one image named after the exercise and the selected form. Play/pause, the switch and the
  forms are ordinary labelled buttons. A mistake is read as "Mistake: ⟨name⟩", since its colour can't be heard.
- Low Power Mode opens it paused too. Playback stops when the screen is covered, also by the AI badge's
  note, or when the app leaves the foreground.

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
- A match ships as `ok` when the clip agrees with our name, equipment and instructions. It ships as `accepted` when a
  review decided to show it although it differs; the note says how. `doubtful` and `wrong` don't ship.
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

- Four of the five upstream Swift source files are copied into a local package under `ios/Packages/`, with the MIT licence
  and a note of the commit and our changes. The fifth is their SwiftUI wrapper, which we replace.
  Not a remote package: that would clone the whole repository (over 200 MB) and break our builds if it disappeared.
- The app uses `ExercisePlayerView` through its own SwiftUI wrapper, because the upstream wrapper doesn't expose the
  ready and error callbacks the photo fallback needs.
- The upstream `Exercise` type clashes with ours. Only the wrapper file imports the package.
- Changes to the copied files stay small: a drag that starts only sideways and wins over the system's swipe back,
  and whatever Swift 6 needs.

### Download and storage

- A new store, separate from `ExercisePhotoStore`, which accepts only images and flattens file names. It keeps the
  upstream folder layout the player reads, in Application Support and excluded from backup, because the system may
  empty Caches at any time and that would break the no-signal goal.
- Https only, through `PhotoURLPolicy`. Each file's size and SHA-256 are checked before it is moved into place.
  An exercise plays only when all its files are present. When the player fails on an exercise, its files are checked
  again and the damaged ones deleted, so the next visit downloads them again.
- Files are grouped by commit. When an app update pins a new commit, the old folder is deleted.
- Limit: 200 MB. Over it, the least recently used exercises outside the coming week go first. Shared files go only when
  no kept exercise needs them.
- Settings gets one row showing the space used, with a button to remove the downloads.

### Fetching ahead

- Covers matched exercises in the plan for today and the next six days, including changes made to single dates.
- Runs in the background at launch, when the app opens on a new day, and after the plan changes,
  one exercise at a time, nearest day first.
- Only on an unmetered connection, never in Low Data Mode or Low Power Mode. Opening an exercise downloads it on any
  connection.
- Failures are silent. A run that stopped before the end of its list (no Wi-Fi, Low Power Mode, a lost connection) runs
  again when the user returns to the app: one attempt per return, and never two runs at once. If a run is still going,
  the return waits to see how it ends.
- A single file that can't be fetched or fails its check doesn't stop the run. It is tried again at the next launch, on
  a new day, after a plan change, or when the exercise is opened.
- Removing the downloads ends the run, and returning to the app doesn't bring them back. The next launch, new day or
  plan change fetches the week again.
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
  launch flag supplies a stand-in player to test the switch, swipes, mistake row, pause and fallback.
- On a real iPhone, checked by hand: smooth playback, page scrolling over the player, the swipe from the right edge, the
  system's swipe back, and airplane mode after a fetch-ahead.

## Risks

- **Origin.** Upstream took version 1 down and rebuilt it as version 2, days before this was written. Its provenance
  page says this was "not a strict clean room". The bodies were generated with Tripo on a paid plan.
- **Young project.** We pin a commit and copy the player source. A full copy of the pinned repository is kept as a
  GitHub fork, `dmitryrollins/talktofit-3d-exercises` (made and checked 2026-12-27). jsDelivr serves the fork too,
  so if upstream disappears an app update with the fork's address restores downloads. Until then, installed versions
  keep what they have downloaded and show photos for the rest.
- **Form accuracy.** Movements are calculated, not recorded. A match that looks wrong is vetoed.

## Left to the builder

Type and file names, the manifest's exact shape, download concurrency within one exercise, and how the work is split
into steps.
