// Unit tests for the corrections to the exercise text, on made-up inputs and on the bundled files, without the network:
// node --test scripts/build-exercise-library.test.mjs
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { test } from 'node:test'
import { applyOverrides, readOverrides, undoOverrides } from './build-exercise-library.mjs'
import { correctionsSql, seedSql } from './gen-exercise-seed.mjs'

const root = resolve(import.meta.dirname, '..')
const row = (id, ...st) => ({ id, n: `exercise ${id}`, bp: 'back', eq: 'cable', tg: 'lats', sm: [], st })
const fix = (step, from, to) => ({ why: 'the grip was wrong', steps: [{ step, from, to }] })

test('applyOverrides changes only the named step and leaves its input alone', () => {
  const rows = [row('1', 'Sit down.', 'Pull up.'), row('2', 'Pull up.')]
  const out = applyOverrides(rows, { 1: fix(2, 'Pull up.', 'Pull down.') })
  assert.deepEqual(out, [row('1', 'Sit down.', 'Pull down.'), row('2', 'Pull up.')])
  assert.deepEqual(rows[0].st, ['Sit down.', 'Pull up.'])
})

test('applyOverrides stops on an exercise the dataset does not have', () => {
  assert.throws(() => applyOverrides([row('1', 'a')], { 42: fix(1, 'a', 'b') }), /42.*not in the dataset/)
})

test('applyOverrides stops when the text it corrects has changed', () => {
  assert.throws(() => applyOverrides([row('1', 'Something new.')], { 1: fix(1, 'Pull up.', 'Pull down.') }),
    /1, step 1.*Something new\./s)
  assert.throws(() => applyOverrides([row('1', 'Pull up.')], { 1: fix(2, 'Pull up.', 'Pull down.') }), /1, step 2/)
})

test('applyOverrides refuses an incomplete correction', () => {
  const rows = [row('1', 'Pull up.')]
  assert.throws(() => applyOverrides(rows, { 1: fix(1, 'Pull up.', ' ') }), /1, step 1.*new text/)
  assert.throws(() => applyOverrides(rows, { 1: fix(1, 'Pull up.', 'Pull up.') }), /1, step 1.*new text/)
  assert.throws(() => applyOverrides(rows, { 1: { ...fix(1, 'Pull up.', 'Pull down.'), why: '' } }), /1.*reason/)
  assert.throws(() => applyOverrides(rows, { 1: { why: 'x', steps: [] } }), /1.*no steps/)
})

test('undoOverrides gives the original text back', () => {
  const rows = [row('1', 'Sit down.', 'Pull up.'), row('2', 'Pull up.')]
  const overrides = { 1: fix(2, 'Pull up.', 'Pull down.') }
  assert.deepEqual(undoOverrides(applyOverrides(rows, overrides), overrides), rows)
})

test('the bundled library holds every correction', () => {
  const library = JSON.parse(readFileSync(resolve(root, 'ios/GymRollins/Resources/exercises.json'), 'utf8'))
  const overrides = readOverrides()
  // Undoing checks that the corrected text is there, applying that the original comes back.
  assert.deepEqual(applyOverrides(undoOverrides(library, overrides), overrides), library)
})

test('the seed keeps the original text, and the migration after it corrects the server', () => {
  const overrides = { 1: fix(2, 'Pull up.', "Pull down, don't jerk.") }
  const corrected = [row('1', 'Sit down.', "Pull down, don't jerk."), row('2', 'Pull up.')]
  const seed = seedSql(corrected, overrides)
  assert.match(seed, /'\["Sit down\.","Pull up\."\]'/)
  assert.doesNotMatch(seed, /Pull down/)
  const sql = correctionsSql(corrected, overrides, { '0494': [['power-rack']] })
  assert.match(sql, /UPDATE exercises SET st = '\["Sit down\.","Pull down, don''t jerk\."\]' WHERE id = '1';/)
  assert.equal(sql.match(/UPDATE exercises /g).length, 1)
  assert.match(sql, /UPDATE exercise_requirements SET groups = '\[\["power-rack"\]\]' WHERE exercise_id = '0494';/)
})

test('the committed migrations are the generated ones', () => {
  const library = JSON.parse(readFileSync(resolve(root, 'ios/GymRollins/Resources/exercises.json'), 'utf8'))
  const { requirements } = JSON.parse(
    readFileSync(resolve(root, 'ios/GymRollins/Resources/equipment-requirements.json'), 'utf8'))
  const migration = name => readFileSync(resolve(root, 'server/migrations', name), 'utf8')
  assert.equal(migration('0003_seed_exercises.sql'), seedSql(library, readOverrides()))
  assert.equal(migration('0015_correct_exercise_text.sql'), correctionsSql(library, readOverrides(), requirements))
})
