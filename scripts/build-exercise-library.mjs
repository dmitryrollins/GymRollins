#!/usr/bin/env node
// Builds the bundled exercise library from hasaneyldrm/exercises-dataset (MIT: names, instructions, structure;
// pinned to DATASET_SHA). Its media (images/, videos/) is © Gym visual with no reuse rights and is NEVER emitted.
// Exercise photos come from public-domain yuhonas/free-exercise-db instead (scripts/map-exercise-photos.mjs,
// which must be re-run after rebuilding this library); `Exercise.image`/`gif` stay reserved for own media.
// Some of the dataset's instructions contradict the exercise: scripts/exercise-text-overrides.json corrects them.
//
// Usage: node scripts/build-exercise-library.mjs [<local data/exercises.json>] [<output>]
//   Without a path it downloads data/exercises.json at DATASET_SHA. Then run scripts/gen-exercise-seed.mjs.
// Tests: node --test scripts/build-exercise-library.test.mjs
import { readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'

const DATASET_SHA = '7455efae41b330c265e7cd4b78dfa848e7ce5ebd'
const RAW = `https://raw.githubusercontent.com/hasaneyldrm/exercises-dataset/${DATASET_SHA}/data/exercises.json`
const OVERRIDES = resolve(import.meta.dirname, 'exercise-text-overrides.json')

/** Our corrections: {id: {why, steps: [{step (from 1), from, to}]}}. */
export function readOverrides() {
  const { $comment, ...overrides } = JSON.parse(readFileSync(OVERRIDES, 'utf8'))
  return overrides
}

/** The rows with `find` replaced by `put` in each corrected step. Throws when a row doesn't hold `find` there. */
function replaceSteps(rows, overrides, find, put) {
  const byId = new Map(rows.map(e => [e.id, e]))
  const changed = new Map()
  for (const [id, { why, steps }] of Object.entries(overrides)) {
    const row = byId.get(id)
    if (!row) throw new Error(`Text override ${id}: not in the dataset`)
    if (!why?.trim()) throw new Error(`Text override ${id}: needs a reason in "why"`)
    if (!steps?.length) throw new Error(`Text override ${id}: has no steps`)
    const st = [...row.st]
    for (const change of steps) {
      const at = `Text override ${id}, step ${change.step}`
      if (!change.to?.trim() || change.to === change.from) throw new Error(`${at}: needs a new text in "to"`)
      const now = st[change.step - 1]
      if (now !== change[find]) {
        throw new Error(`${at}: the text is not the one this correction was written for. Look at it again.\n`
          + `  expected: ${change[find]}\n  found:    ${now}`)
      }
      st[change.step - 1] = change[put]
    }
    changed.set(id, { ...row, st })
  }
  return rows.map(e => changed.get(e.id) ?? e)
}

export const applyOverrides = (rows, overrides) => replaceSteps(rows, overrides, 'from', 'to')

/** Back from the bundled library to the dataset's own text, which the server's first seed holds. */
export const undoOverrides = (rows, overrides) => replaceSteps(rows, overrides, 'to', 'from')

async function load(src) {
  if (src) return JSON.parse(readFileSync(src, 'utf8'))
  const res = await fetch(RAW)
  if (!res.ok) throw new Error(`GET ${RAW}: ${res.status}`)
  return res.json()
}

if (process.argv[1] === import.meta.filename) {
  const out = process.argv[3] ?? resolve(import.meta.dirname, '../ios/GymRollins/Resources/exercises.json')
  const fix = s => s.replaceAll('в°', '°').trim()
  const rows = applyOverrides((await load(process.argv[2])).map(e => ({
    id: e.id, n: fix(e.name), bp: e.body_part, eq: e.equipment, tg: e.target,
    ...(e.muscle_group ? { mg: e.muscle_group } : {}),
    sm: e.secondary_muscles ?? [], st: (e.instruction_steps?.en ?? []).map(fix),
  })), readOverrides())
  if (rows.length < 1300) throw new Error(`Expected ~1324 exercises, got ${rows.length}`)
  writeFileSync(out, JSON.stringify(rows))
  console.log(`Wrote ${rows.length} exercises to ${out}`)
}
