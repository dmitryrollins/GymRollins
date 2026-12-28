// Unit tests for the 3D exercise matcher, on made-up inputs and without the network:
// node --test scripts/map-3d-exercises.test.mjs
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { test } from 'node:test'
import {
  COMMIT, buildManifest, buildMatches, checkWatched, filesFor, readClipHeader, review, upstreamEquipment,
} from './map-3d-exercises.mjs'

const ours = (id, n, eq) => ({ id, n, eq, bp: 'chest' })
const theirs = (id, name) => ({ id, name, frames: 90, fps: 30, muscles: [{ name: 'Chest', share: 1 }],
  mistakes: [{ id: 'tempo', region: 'elbows', label: 'Too fast' }], set: 'f_bench' })
const sha = b => createHash('sha256').update(b).digest('hex')

/** A clip as upstream writes it: "TTF1", the payload start, the JSON header padded with spaces, the payload. */
function clip(header, { magic = 'TTF1', start } = {}) {
  const json = Buffer.from(JSON.stringify(header))
  const payloadStart = Math.ceil((8 + json.length) / 16) * 16
  const out = Buffer.alloc(payloadStart + 16, ' ')
  out.write(magic, 0)
  out.writeUInt32LE(start ?? payloadStart, 4)
  json.copy(out, 8)
  return out
}

test('upstreamEquipment reads the equipment from the name', () => {
  assert.equal(upstreamEquipment('Barbell Bench Press'), 'barbell')
  assert.equal(upstreamEquipment('Bodyweight Squat'), 'body')
  assert.equal(upstreamEquipment('Smith Machine Squat'), 'smith')
  assert.equal(upstreamEquipment('EZ Bar Preacher Curl'), 'ez')
  assert.equal(upstreamEquipment('Machine Leg Extension'), 'machine')
  assert.equal(upstreamEquipment('Banded Clamshell'), 'band')
  assert.equal(upstreamEquipment('Lever Lateral Wide Pulldown'), 'machine')
  assert.equal(upstreamEquipment('Lat Pulldown'), null)
  assert.equal(upstreamEquipment('Machine Cable V Bar Push Downs'), null, 'two kinds of equipment: unknown')
})

test('buildMatches: equal name and equipment match, different equipment does not', () => {
  const { matches } = buildMatches(
    [ours('1', 'barbell bench press', 'barbell'), ours('2', 'dumbbell curl', 'dumbbell')],
    [theirs('barbell-bench-press', 'Barbell Bench Press'), theirs('cable-bar-curl', 'Cable Curl')], {})
  assert.deepEqual(matches.get('1'), { clip: 'barbell-bench-press', how: 'auto' })
  assert.equal(matches.has('2'), false)
})

test('buildMatches: a name without equipment only ever matches a body-weight exercise', () => {
  const { matches } = buildMatches(
    [ours('1', 'reverse crunch', 'body weight'), ours('2', 'cable reverse crunch', 'cable'),
      ours('3', 'pulldown', 'cable')],
    [theirs('reverse-crunch', 'Reverse Crunch'), theirs('pulldown', 'Pulldown')], {})
  assert.equal(matches.get('1').clip, 'reverse-crunch')
  assert.equal(matches.has('2'), false)
  assert.equal(matches.has('3'), false)
})

test('buildMatches: two candidates are ambiguous and match nothing', () => {
  const { matches, ambiguous } = buildMatches([ours('1', 'squat', 'body weight')],
    [theirs('squat', 'Squat'), theirs('bodyweight-squat', 'Bodyweight Squat')], {})
  assert.equal(matches.size, 0)
  assert.equal(ambiguous.length, 1)
  assert.equal(ambiguous[0].hits.length, 2)
})

test('buildMatches: an alias wins over the automatic rule and a null alias vetoes', () => {
  const { matches, vetoes } = buildMatches(
    [ours('1', 'barbell curl', 'barbell'), ours('2', 'barbell shrug', 'barbell')],
    [theirs('barbell-curl', 'Barbell Curl'), theirs('wide-curl', 'Wide Curl'), theirs('barbell-shrug', 'Barbell Shrug')],
    { 1: { clip: 'wide-curl', why: 'curated' }, 2: { clip: null, why: 'not the same' } })
  assert.deepEqual(matches.get('1'), { clip: 'wide-curl', how: 'alias', why: 'curated' })
  assert.equal(matches.has('2'), false)
  assert.deepEqual(vetoes, [{ id: '2', why: 'not the same' }])
})

test('buildMatches: an alias for an unknown id on either side throws', () => {
  assert.throws(() => buildMatches([], [theirs('a', 'A')], { 42: { clip: 'a', why: '' } }), /library/)
  assert.throws(() => buildMatches([ours('1', 'x', 'cable')], [], { 1: { clip: 'nope', why: '' } }), /unknown/)
})

test('buildMatches: "banded" names a band, but not next to other equipment', () => {
  const { matches } = buildMatches(
    [ours('1', 'band clamshell', 'band'), ours('2', 'barbell back squat', 'barbell'), ours('3', 'band back squat', 'band')],
    [theirs('banded-clamshell', 'Banded Clamshell'), theirs('barbell-banded-back-squat', 'Barbell Banded Back Squat')], {})
  assert.deepEqual([...matches], [['1', { clip: 'banded-clamshell', how: 'auto' }]])
})

test('checkWatched accepts verdicts for library exercises, matched or not', () => {
  const record = (verdict, note) => ({ clip: 'press', verdict, note })
  checkWatched({ commit: COMMIT, matches: {} }, [])
  checkWatched({ commit: COMMIT, matches: { 1: record('ok', ''), 2: record('wrong', 'grip'), 3: record('doubtful', 'bench angle'),
    4: record('accepted', 'the bench is a little lower') } },
    ['1', '2', '3', '4'].map(id => ours(id, id, 'cable')))
})

test('checkWatched refuses an unknown verdict, an unknown exercise and a missing note', () => {
  const library = [ours('1', 'x', 'cable')]
  const check = (id, record) => () => checkWatched({ commit: COMMIT, matches: { [id]: { clip: 'press', ...record } } }, library)
  assert.throws(check('1', { verdict: 'OK', note: '' }), /1: unknown verdict "OK"/)
  assert.throws(check('1', { note: '' }), /1: unknown verdict/)
  assert.throws(check('42', { verdict: 'ok', note: '' }), /42: not in the library/)
  for (const verdict of ['accepted', 'doubtful', 'wrong']) for (const note of [undefined, '', '  ']) {
    assert.throws(check('1', { verdict, note }), /1: .*needs a note/)
  }
})

test('readClipHeader parses the header and refuses a damaged file', () => {
  assert.deepEqual(readClipHeader(clip({ rig: 'body', pieces: [] })), { rig: 'body', pieces: [] })
  assert.throws(() => readClipHeader(clip({ rig: 'body' }, { magic: 'TTF2' })), /TTF1/)
  assert.throws(() => readClipHeader(clip({ rig: 'body' }, { start: 4096 })), /Damaged/)
  assert.throws(() => readClipHeader(Buffer.from('TTF1')), /TTF1/)
})

test('filesFor lists every file once, the skin first and the clip last', () => {
  const header = { rig: 'body-male', prop: 'bar', stationary: 'rack', parts: [[0, 1, 1, 0]],
    pieces: [['bench', 0, 0, 0, 0, 0, 0, 1], ['rack', 0, 0, 0, 0, 0, 0, 1]], rigid: ['arm'] }
  const pair = (folder, name) => [`${folder}/${name}.json`, `${folder}/${name}.bin`]
  assert.deepEqual(filesFor('press', header), [
    'skins/male.jpg', ...pair('rigs', 'body-male'), ...pair('equipment', 'bar'), ...pair('equipment', 'rack'),
    ...pair('equipment', 'bench'), ...pair('equipment', 'arm'), 'clips/press-male.bin',
  ])
})

test('filesFor refuses a name that would leave the data folders', () => {
  assert.throws(() => filesFor('press', { rig: '../secret' }), /path/)
  assert.throws(() => filesFor('press', { rig: 'body', prop: 'a/b' }), /path/)
  assert.throws(() => filesFor('a.b', { rig: 'body' }), /path/)
  assert.throws(() => filesFor('press', {}), /path/, 'a clip must name its rig')
})

/** A made-up data folder holding one clip with its rig and a bench. */
function data(header = {}) {
  const rigBin = Buffer.from('rig bytes')
  const files = {
    'skins/male.jpg': Buffer.from('skin'),
    'rigs/body-male.json': Buffer.from('{}'),
    'rigs/body-male.bin': rigBin,
    'equipment/bench.json': Buffer.from('{}'),
    'equipment/bench.bin': Buffer.from('bench'),
    'clips/press-male.bin': clip({ rig: 'body-male', rigHash: sha(rigBin),
      pieces: [['bench', 0, 0, 0, 0, 0, 0, 1]], ...header }),
  }
  return { files, readFile: async path => files[path] ?? assert.fail(`read ${path}`) }
}
const matched = new Map([['1', { clip: 'press', how: 'auto' }]])
const catalog = [theirs('press', 'Press')]
const watched = (verdict = 'ok', clipId = 'press', commit = COMMIT) =>
  ({ commit, matches: { 1: { clip: clipId, verdict, note: '' } } })

test('buildManifest writes the entry, the file list and each file\'s size and hash', async () => {
  const { files, readFile } = data()
  const out = await buildManifest(matched, watched(), catalog, readFile)
  assert.equal(out.commit, COMMIT)
  assert.equal(out.license, 'MIT')
  assert.equal(out.source, 'cihataykas/talktofit-3d-exercises')
  assert.equal(out.baseURL, `https://cdn.jsdelivr.net/gh/cihataykas/talktofit-3d-exercises@${COMMIT}/data/`)
  const { set, ...entry } = catalog[0]
  assert.deepEqual(out.exercises['1'].entry, entry)
  assert.equal(out.exercises['1'].files.at(-1), 'clips/press-male.bin')
  assert.deepEqual(Object.keys(out.files).sort(), Object.keys(files).sort())
  assert.deepEqual(out.files['rigs/body-male.bin'], { size: 9, sha256: sha(files['rigs/body-male.bin']) })
})

test('buildManifest ships a match accepted in review like one watched as ok', async () => {
  const accepted = await buildManifest(matched, watched('accepted'), catalog, data().readFile)
  assert.deepEqual(accepted, await buildManifest(matched, watched('ok'), catalog, data().readFile))
  assert.deepEqual(Object.keys(accepted.exercises), ['1'])
})

test('review tells an accepted match from an ok one and shows its note', () => {
  const library = [ours('1', 'press', 'cable'), ours('2', 'row', 'cable'), ours('3', 'curl', 'cable')]
  const clips = ['press', 'row', 'curl'].map(id => theirs(id, id))
  const mapping = { matches: new Map(clips.map((c, i) => [`${i + 1}`, { clip: c.id, how: 'auto' }])), vetoes: [], ambiguous: [] }
  const doc = review(library, clips, mapping, { commit: COMMIT, matches: {
    1: { clip: 'press', verdict: 'ok', note: '' },
    2: { clip: 'row', verdict: 'accepted', note: 'the stance is longer' },
    3: { clip: 'curl', verdict: 'doubtful', note: 'another grip' } } })
  assert.match(doc, /shipping \(watched, and ok or accepted\): \*\*2\*\*/)
  assert.match(doc, /Watched: ok 1, accepted 1, doubtful 1, wrong 0, not yet watched 0/)
  const section = title => doc.split(`## ${title}\n`)[1].split('\n## ')[0]
  assert.match(section('Accepted in review (shipping)'), /\| 2 \| row \|.*\| the stance is longer \|/)
  assert.doesNotMatch(section('Accepted in review (shipping)'), /another grip/)
  assert.match(section('Doubtful and wrong (not shipping)'), /\| 3 \| curl \|.*\| doubtful \| another grip \|/)
  assert.doesNotMatch(section('Doubtful and wrong (not shipping)'), /longer/)
})

test('buildManifest ships only matches watched as ok or accepted, for this clip, at this commit', async () => {
  const none = async path => assert.fail(`read ${path}`)
  for (const record of [{ commit: COMMIT, matches: {} }, watched('doubtful'), watched('wrong'),
    watched('ok', 'other'), watched('ok', 'press', 'a'.repeat(40)),
    watched('accepted', 'other'), watched('accepted', 'press', 'a'.repeat(40))]) {
    const out = await buildManifest(matched, record, catalog, none)
    assert.deepEqual(out.exercises, {})
    assert.deepEqual(out.files, {})
  }
})

test('buildManifest refuses a rig that is not the one the clip was made for', async () => {
  await assert.rejects(buildManifest(matched, watched(), catalog, data({ rigHash: sha('other') }).readFile), /rigHash/)
})

test('buildManifest refuses a path outside the data folders', async () => {
  await assert.rejects(buildManifest(matched, watched(), catalog, data({ prop: '../../x' }).readFile), /path/)
})
