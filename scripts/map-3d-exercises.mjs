#!/usr/bin/env node
// Decides which library exercises get a 3D version from cihataykas/talktofit-3d-exercises (MIT) and writes the
// manifest the app bundles: per exercise, the catalogue entry and the files to download, each with size and SHA-256.
//
// Showing the wrong movement is worse than showing none, so an exercise is matched only when
//   1. a curated alias in scripts/exercise-3d-aliases.json names the clip, or
//   2. its normalized name equals exactly ONE clip's name AND the equipment agrees.
// A `null` alias vetoes. A match ships only after a person has watched that clip and recorded `ok` in
// scripts/exercise-3d-watched.json, for the same clip at the same upstream commit. `accepted` ships too: the clip
// differs from our text in the way its note says, and a review decided to show it anyway.
//
// Usage: node scripts/map-3d-exercises.mjs [--data <local copy of upstream's data/>]
//   --data must be a copy of data/ at COMMIT: its catalogue and hashes go into a manifest that names that commit.
//   Without --data the needed files are downloaded at COMMIT into a folder under the system temp folder. Writes
//   ios/GymRollins/Resources/exercise-3d.json and docs/import/exercise-3d-review.md.
// Tests: node --test scripts/map-3d-exercises.test.mjs
import { createHash } from 'node:crypto'
import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { matchKey, nameTokens, ourEquipment } from './map-exercise-photos.mjs'

export const SOURCE = 'cihataykas/talktofit-3d-exercises'
/** A clip names its body only by hash, so every file has to come from this one commit. */
export const COMMIT = 'bb23e63eb1ffb52d192842584e12abadb783ffe4'
export const BASE_URL = `https://cdn.jsdelivr.net/gh/${SOURCE}@${COMMIT}/data/`

const ROOT = resolve(import.meta.dirname, '..')
const LIBRARY = resolve(ROOT, 'ios/GymRollins/Resources/exercises.json')
const FITBOD_ALIASES = resolve(ROOT, 'ios/GymRollins/Resources/fitbod-aliases.json')
const OWNER_SEED = resolve(ROOT, 'ios/Packages/GymData/Sources/GymData/Seed/SampleSeed.swift')
const ALIASES = resolve(ROOT, 'scripts/exercise-3d-aliases.json')
const WATCHED = resolve(ROOT, 'scripts/exercise-3d-watched.json')
const OUT_JSON = resolve(ROOT, 'ios/GymRollins/Resources/exercise-3d.json')
const OUT_REVIEW = resolve(ROOT, 'docs/import/exercise-3d-review.md')

// --- Matching -----------------------------------------------------------------------------------------------
/** Upstream has no equipment field, only names. Smith and EZ come first: "Smith Machine" and "EZ Bar" also
 *  contain words that would otherwise mean something else. */
const NAME_EQUIPMENT = {
  barbell: 'barbell', dumbbell: 'dumbbell', cable: 'cable', kettlebell: 'kettlebell', band: 'band',
  machine: 'machine', leverage: 'machine', bodyweight: 'body',
}

/** Upstream writes "Banded Clamshell" where we write "band ...". The name rules shared with the photos only know
 *  "band", so the word is changed here. */
const plainName = name => name.replace(/\bbanded\b/gi, 'band')

/** Canonical equipment an upstream name states; null when it states none, or two that disagree. */
export function upstreamEquipment(name) {
  const tokens = nameTokens(plainName(name)) // also turns "lever" into "leverage"
  if (tokens.includes('smith')) return 'smith'
  if (tokens.includes('ez')) return 'ez'
  const found = new Set(tokens.map(t => NAME_EQUIPMENT[t]).filter(Boolean))
  return found.size === 1 ? [...found][0] : null
}

/**
 * @param library our exercises ({id, n, eq})
 * @param catalog upstream catalog.json entries ({id, name, …})
 * @param aliases {ourId: {clip: upstreamId|null, why}}
 * @returns {{matches: Map<string,{clip,how,why?}>, vetoes: {id,why}[], ambiguous: {ours,hits}[]}}
 */
export function buildMatches(library, catalog, aliases) {
  const clipIds = new Set(catalog.map(e => e.id))
  const libraryIds = new Set(library.map(e => e.id))
  for (const [ourId, alias] of Object.entries(aliases)) {
    if (!libraryIds.has(ourId)) throw new Error(`Alias for ${ourId}: not in the library`)
    if (alias.clip !== null && !clipIds.has(alias.clip)) throw new Error(`Alias for ${ourId}: unknown clip ${alias.clip}`)
  }
  const byKey = new Map()
  for (const e of catalog) {
    // A name without equipment can only stand for a body-weight movement: "Reverse Crunch" is not the cable one.
    const equipment = upstreamEquipment(e.name) ?? 'body'
    const key = matchKey(plainName(e.name), equipment)
    if (key) byKey.set(key, [...(byKey.get(key) ?? []), e])
  }
  const matches = new Map()
  const vetoes = []
  const ambiguous = []
  for (const ex of library) {
    const alias = aliases[ex.id]
    if (alias) {
      if (alias.clip === null) vetoes.push({ id: ex.id, why: alias.why })
      else matches.set(ex.id, { clip: alias.clip, how: 'alias', why: alias.why })
      continue
    }
    const equipment = ourEquipment(ex.eq)
    const key = equipment && matchKey(ex.n, equipment)
    const hits = key ? byKey.get(key) ?? [] : []
    if (hits.length > 1) ambiguous.push({ ours: ex, hits })
    else if (hits.length === 1) matches.set(ex.id, { clip: hits[0].id, how: 'auto' })
  }
  return { matches, vetoes, ambiguous }
}

// --- Files and manifest -------------------------------------------------------------------------------------
/** The JSON header of a clip: "TTF1", a uint32 payload start, then JSON padded with spaces up to it. */
export function readClipHeader(buffer) {
  if (buffer.length < 16 || buffer.toString('latin1', 0, 4) !== 'TTF1') throw new Error('Not a TTF1 clip')
  const start = buffer.readUInt32LE(4)
  if (start < 16 || start % 16 || start >= buffer.length) throw new Error('Damaged TTF1 clip')
  return JSON.parse(buffer.toString('utf8', 8, start))
}

const DATA_PATH = /^(clips|rigs|equipment|skins)\/[A-Za-z0-9_-]+\.(bin|json|jpg)$/

/** The names come out of a downloaded file and end up in file paths here and on the phone, so only plain names
 *  inside the four data folders are accepted. */
function dataPath(folder, name, extension) {
  const path = `${folder}/${name}.${extension}`
  if (typeof name !== 'string' || !DATA_PATH.test(path)) throw new Error(`Unsafe data path: ${path}`)
  return path
}

/** Everything one clip needs to play. The clip is last: the app's download store relies on that order. */
export function filesFor(clipId, header) {
  const { rig, prop, stationary, pieces = [], rigid = [] } = header
  const equipment = [prop, stationary, ...pieces.map(p => p[0]), ...rigid].filter(n => n !== undefined && n !== null)
  const pair = folder => name => [dataPath(folder, name, 'json'), dataPath(folder, name, 'bin')]
  return [...new Set([
    'skins/male.jpg', ...pair('rigs')(rig), ...equipment.flatMap(pair('equipment')),
    dataPath('clips', `${clipId}-male`, 'bin'),
  ])]
}

const sha256 = buffer => createHash('sha256').update(buffer).digest('hex')
const sorted = object => Object.fromEntries(Object.entries(object).sort(([a], [b]) => (a < b ? -1 : 1)))

const SHIPPING = ['ok', 'accepted']
const VERDICTS = [...SHIPPING, 'doubtful', 'wrong']

/** Throws on a record that a typing mistake would otherwise turn silently into "not watched". An exercise without
 *  a match may keep its record: `wrong` also becomes a veto. */
export function checkWatched(watched, library) {
  const libraryIds = new Set(library.map(e => e.id))
  for (const [id, { verdict, note }] of Object.entries(watched.matches)) {
    if (!libraryIds.has(id)) throw new Error(`Watched ${id}: not in the library`)
    if (!VERDICTS.includes(verdict)) {
      throw new Error(`Watched ${id}: unknown verdict "${verdict}", expected ${VERDICTS.join(', ')}`)
    }
    if (verdict !== 'ok' && !note?.trim()) throw new Error(`Watched ${id}: the verdict "${verdict}" needs a note`)
  }
}

/** What was decided about this clip, for this exercise, at this commit. Null counts as not watched. */
function verdictOf(watched, id, clipId) {
  const record = watched.matches[id]
  return watched.commit === COMMIT && record?.clip === clipId ? record : null
}

/**
 * @param matches from buildMatches
 * @param watched {commit, matches: {ourId: {clip, verdict, note}}}
 * @param catalog upstream catalog.json entries
 * @param readFile (path under data/) => Buffer or a promise of one
 */
export async function buildManifest(matches, watched, catalog, readFile) {
  const entries = new Map(catalog.map(e => [e.id, e]))
  const files = {}
  const exercises = {}
  const read = async path => {
    const bytes = await readFile(path)
    files[path] = { size: bytes.length, sha256: sha256(bytes) }
    return bytes
  }
  const shipped = [...matches].filter(([id, m]) => SHIPPING.includes(verdictOf(watched, id, m.clip)?.verdict))
  await Promise.all(shipped.map(async ([id, { clip }]) => {
    const found = entries.get(clip)
    if (!found) throw new Error(`Match for ${id}: unknown clip ${clip}`)
    const { set, ...entry } = found
    const clipPath = dataPath('clips', `${clip}-male`, 'bin')
    const header = readClipHeader(await read(clipPath))
    const list = filesFor(clip, header)
    await Promise.all(list.filter(path => path !== clipPath).map(read))
    const rig = dataPath('rigs', header.rig, 'bin')
    if (files[rig].sha256 !== header.rigHash) throw new Error(`${clip}: ${rig} does not match the clip's rigHash`)
    exercises[id] = { entry, files: list }
  }))
  // Sorted so that a re-run with the same inputs writes the same bytes.
  return { source: SOURCE, license: 'MIT', commit: COMMIT, baseURL: BASE_URL, files: sorted(files),
    exercises: sorted(exercises) }
}

// --- Upstream data ------------------------------------------------------------------------------------------
/** Runs at most `width` of the given tasks at once. */
function limiter(width) {
  let free = width
  const waiting = []
  return async task => {
    if (free > 0) free--
    else await new Promise(resume => waiting.push(resume))
    try {
      return await task()
    } finally {
      const next = waiting.shift()
      if (next) next()
      else free++
    }
  }
}

/** Reads upstream's data/ from a local folder, or downloads each file once and keeps it between runs. */
function dataReader(folder) {
  if (folder) return async path => readFileSync(join(folder, path))
  const cache = join(tmpdir(), 'gymrollins-3d', COMMIT)
  const limit = limiter(8)
  const pending = new Map()
  const fetchOnce = async path => {
    const local = join(cache, path)
    try {
      return readFileSync(local)
    } catch (error) {
      if (error.code !== 'ENOENT') throw error
    }
    const res = await fetch(BASE_URL + path)
    if (!res.ok) throw new Error(`GET ${BASE_URL + path} -> ${res.status}`)
    const bytes = Buffer.from(await res.arrayBuffer())
    // Written aside and renamed, so that an interrupted run never leaves half a file to be hashed next time.
    mkdirSync(dirname(local), { recursive: true })
    writeFileSync(`${local}.part`, bytes)
    renameSync(`${local}.part`, local)
    return bytes
  }
  return path => {
    if (!pending.has(path)) pending.set(path, limit(() => fetchOnce(path)))
    return pending.get(path)
  }
}

// --- Review doc ---------------------------------------------------------------------------------------------
const cell = s => String(s).replaceAll('|', '\\|')
const STAPLE_EQUIPMENT = ['barbell', 'dumbbell', 'cable', 'leverage machine', 'ez barbell', 'smith machine',
  'body weight', 'kettlebell', 'sled machine']
const PER_BODY_PART = 10

function commonIds() {
  const owner = [...readFileSync(OWNER_SEED, 'utf8').matchAll(/ex\("(\d{4})"/g)].map(m => m[1])
  const fitbod = Object.values(JSON.parse(readFileSync(FITBOD_ALIASES, 'utf8'))).filter(Boolean)
  return { owner: [...new Set(owner)], fitbod: [...new Set(fitbod)] }
}

/** The same "most common" stand-in as the photo review: staple equipment, no variants, shortest names first. */
function uncoveredSample(library, matches) {
  const pool = library.filter(e => !matches.has(e.id) && STAPLE_EQUIPMENT.includes(e.eq)
    && !/\((male|female)\)|\bv\. ?\d|stretch/i.test(e.n))
  const byPart = new Map()
  for (const e of pool) byPart.set(e.bp, [...(byPart.get(e.bp) ?? []), e])
  return [...byPart].sort((a, b) => a[0].localeCompare(b[0])).map(([bp, list]) => [bp,
    list.sort((a, b) => a.n.length - b.n.length || a.n.localeCompare(b.n)).slice(0, PER_BODY_PART)])
}

export function review(library, catalog, { matches, vetoes, ambiguous }, watched) {
  const byId = new Map(library.map(e => [e.id, e]))
  const clipName = new Map(catalog.map(e => [e.id, e.name]))
  const verdict = id => verdictOf(watched, id, matches.get(id).clip)?.verdict ?? 'unwatched'
  const ids = [...matches.keys()].sort()
  const withVerdict = (...verdicts) => ids.filter(id => verdicts.includes(verdict(id)))
  const how = h => ids.filter(id => matches.get(id).how === h).length
  const { owner, fitbod } = commonIds()
  const coverage = list => `**${list.filter(id => matches.has(id)).length} / ${list.length}** matched, `
    + `${list.filter(id => matches.has(id) && SHIPPING.includes(verdict(id))).length} shipping`
  const hit = id => `\`${matches.get(id).clip}\` ${cell(clipName.get(matches.get(id).clip))}`
  const row = id => {
    const e = byId.get(id)
    const m = matches.get(id)
    const vetoed = vetoes.some(v => v.id === id)
    return `| ${id} | ${cell(e?.n ?? '?')} | ${e?.eq ?? '?'} | ${m ? hit(id) : '—'} | ${m?.how ?? (vetoed ? 'veto' : 'none')} | ${m ? verdict(id) : '—'} |`
  }
  const table = ['| Id | Library name | Equipment | 3D clip | How | Watched |', '|---|---|---|---|---|---|']
  return [
    '# 3D exercise review',
    '',
    `Generated by \`node scripts/map-3d-exercises.mjs\` from ${SOURCE} at \`${COMMIT}\``,
    '(MIT). Do not edit by hand: change `scripts/exercise-3d-aliases.json` or',
    '`scripts/exercise-3d-watched.json` and re-run.',
    '',
    `- Library exercises matched: **${matches.size} / ${library.length}**; shipping (watched, and ok or accepted): **${withVerdict(...SHIPPING).length}**`,
    `  - automatic (exact normalized name + agreeing equipment): ${how('auto')}`,
    `  - curated alias: ${how('alias')}; vetoed by a \`null\` alias: ${vetoes.length}`,
    `- Watched: ok ${withVerdict('ok').length}, accepted ${withVerdict('accepted').length}, doubtful ${withVerdict('doubtful').length}, wrong ${withVerdict('wrong').length}, not yet watched ${withVerdict('unwatched').length}`,
    `- Sample routine exercises (\`SampleSeed\`): ${coverage(owner)}`,
    `- Fitbod-import exercises (\`fitbod-aliases.json\`): ${coverage(fitbod)}`,
    `- Ambiguous automatic keys left unmatched: ${ambiguous.length}`,
    '',
    '## Rules',
    '',
    '1. Showing the wrong movement is worse than showing none. When in doubt there is no 3D.',
    '2. Automatic: names are normalized as for the photos (see `exercise-photo-review.md`) and the equipment must',
    '   agree. Upstream has no equipment field, so it is read from the name; a name that states none only ever',
    '   matches a body-weight exercise.',
    '3. Automatic matches must be unique: if two clips share the key, neither is used.',
    '4. Curated aliases cover the same movement under another name. Grip, angle, stance and one-arm variants are',
    '   different movements and are never aliased to each other. A `null` alias vetoes.',
    '5. Only a match watched in the upstream web player and judged against our name, equipment and instructions',
    '   ships: `ok` when they agree, `accepted` when they differ in the way the note says and a review decided to',
    '   show the clip anyway. `doubtful` and `wrong` do not ship, and neither does a match whose clip or upstream',
    '   commit changed since it was watched.',
    '',
    '## Sample routine exercises',
    '',
    ...table,
    ...owner.map(row),
    '',
    '## Fitbod-import exercises',
    '',
    ...table,
    ...fitbod.map(row),
    '',
    '## Every match',
    '',
    ...table,
    ...ids.map(row),
    '',
    '## Curated aliases',
    '',
    '| Id | Library name | 3D clip | Why |',
    '|---|---|---|---|',
    ...ids.filter(id => matches.get(id).how === 'alias')
      .map(id => `| ${id} | ${cell(byId.get(id).n)} | ${hit(id)} | ${cell(matches.get(id).why)} |`),
    '',
    '## Vetoes',
    '',
    '| Id | Library name | Why |',
    '|---|---|---|',
    ...vetoes.map(v => `| ${v.id} | ${cell(byId.get(v.id).n)} | ${cell(v.why)} |`),
    '',
    '## Accepted in review (shipping)',
    '',
    '| Id | Library name | 3D clip | Note |',
    '|---|---|---|---|',
    ...withVerdict('accepted')
      .map(id => `| ${id} | ${cell(byId.get(id).n)} | ${hit(id)} | ${cell(watched.matches[id].note)} |`),
    '',
    '## Doubtful and wrong (not shipping)',
    '',
    '| Id | Library name | 3D clip | Verdict | Note |',
    '|---|---|---|---|---|',
    ...withVerdict('doubtful', 'wrong')
      .map(id => `| ${id} | ${cell(byId.get(id).n)} | ${hit(id)} | ${verdict(id)} | ${cell(watched.matches[id].note)} |`),
    '',
    '## Ambiguous automatic keys (left unmatched)',
    '',
    '| Id | Library name | Clips |',
    '|---|---|---|',
    ...ambiguous.map(a => `| ${a.ours.id} | ${cell(a.ours.n)} | ${a.hits.map(h => `\`${h.id}\``).join(', ')} |`),
    '',
    '## Uncovered, most common first (by body part)',
    '',
    `Proxy for "common": staple gym equipment (${STAPLE_EQUIPMENT.join(', ')}), no gendered/versioned/stretch`,
    `variants, shortest names first, up to ${PER_BODY_PART} per body part.`,
    '',
    '| Body part | Id | Library name | Equipment |',
    '|---|---|---|---|',
    ...uncoveredSample(library, matches)
      .flatMap(([bp, list]) => list.map(e => `| ${bp} | ${e.id} | ${cell(e.n)} | ${e.eq} |`)),
    '',
  ].join('\n')
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const args = process.argv.slice(2)
  const at = args.indexOf('--data')
  const readFile = dataReader(at >= 0 ? resolve(args[at + 1]) : null)
  const catalog = JSON.parse(await readFile('catalog.json'))
  const library = JSON.parse(readFileSync(LIBRARY, 'utf8'))
  const aliases = JSON.parse(readFileSync(ALIASES, 'utf8'))
  delete aliases.$comment
  const watched = JSON.parse(readFileSync(WATCHED, 'utf8'))
  checkWatched(watched, library)
  const mapping = buildMatches(library, catalog, aliases)
  const manifest = await buildManifest(mapping.matches, watched, catalog, readFile)
  writeFileSync(OUT_JSON, `${JSON.stringify(manifest)}\n`)
  writeFileSync(OUT_REVIEW, review(library, catalog, mapping, watched))
  const count = how => [...mapping.matches.values()].filter(m => m.how === how).length
  console.log(`Matched ${mapping.matches.size} / ${library.length} exercises (${count('auto')} automatic, `
    + `${count('alias')} alias, ${mapping.vetoes.length} vetoed, ${mapping.ambiguous.length} ambiguous); `
    + `${Object.keys(manifest.exercises).length} shipping -> ${OUT_JSON}`)
}
