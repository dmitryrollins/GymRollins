import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import {
  SENTENCE, check, contributors, githubApi, isRecheck, isSignature, missingSignatures, pullCommits, readSignatures, report,
  rerunCheck, saveSignature, sign,
} from "./cla.mjs";

const OWNER = 1;
const ada = { id: 10, login: "ada" };
const abbott = { id: 11, login: "abbott" };
const pull = { user: ada, base: { sha: "base" }, head: { sha: "head" } };
const commit = (author, sha = "abcdef1234") => ({ sha, author });
const httpError = (status) => Object.assign(new Error(String(status)), { status });

/** GitHub in memory: one pull request, the signature file and the runs of the check. */
function fakeGitHub({ commits = [commit(ada)], signatures, runs = [], conflicts = 0, noReactions = false } = {}) {
  const state = { signatures, version: 1, calls: [], commits, runs };
  const api = async (method, path, body) => {
    state.calls.push(`${method} ${path.split("?")[0]}`);
    if (path.startsWith("compare/")) {
      const page = Number(new URLSearchParams(path.split("?")[1]).get("page"));
      return { total_commits: commits.length, commits: commits.slice((page - 1) * 100, page * 100) };
    }
    if (path.startsWith("contents/") && method === "GET") {
      if (!state.signatures) throw httpError(404);
      const content = Buffer.from(JSON.stringify({ signatures: state.signatures })).toString("base64");
      return { sha: `v${state.version}`, content };
    }
    if (path.startsWith("contents/")) {
      if (conflicts-- > 0) {
        state.signatures = [...(state.signatures ?? []), { id: 900 + conflicts }];
        state.version++;
        throw httpError(409);
      }
      assert.equal(body.branch, "cla-signatures");
      assert.equal(body.sha, state.signatures ? `v${state.version}` : undefined);
      state.signatures = JSON.parse(Buffer.from(body.content, "base64")).signatures;
      state.version++;
      return {};
    }
    if (path.startsWith("pulls/")) return pull;
    if (path.includes("/runs?")) return { workflow_runs: state.runs.length > 1 ? [state.runs.shift()] : state.runs };
    if (path.endsWith("/reactions")) {
      if (noReactions) throw httpError(403);
      state.reaction = body.content;
      return {};
    }
    if (path.endsWith("/rerun")) return null;
    throw new Error(`Unexpected ${method} ${path}`);
  };
  return { api, state };
}

const prEvent = { pull_request: pull, repository: { owner: { id: OWNER } } };
const commentEvent = (body, user = ada, issue = { number: 5, pull_request: {} }) => ({
  issue,
  comment: { id: 77, body, user, created_at: "2027-01-02T03:04:05Z", html_url: "https://github.com/c/77" },
});
const failed = { id: 42, status: "completed", conclusion: "failure" };
const options = { claUrl: "https://github.com/o/r/blob/abc/.github/CLA.md", wait: async () => {} };

test("only the sentence alone is a signature", () => {
  assert.ok(isSignature(SENTENCE));
  assert.ok(isSignature(`  ${SENTENCE.toLowerCase()}.\r\n`));
  for (const body of [`> ${SENTENCE}`, `Do I write "${SENTENCE}"?`, `${SENTENCE}, except the patents`, "", null]) {
    assert.ok(!isSignature(body), String(body));
  }
  assert.ok(isRecheck(" Recheck "));
  assert.ok(!isRecheck("please recheck"));
});

test("the opener and every commit author have to sign, each once", () => {
  assert.deepEqual(contributors(pull, [commit(abbott), commit(abbott), commit(ada)]).people, [ada, abbott]);
});

test("a commit under the owner's name doesn't let its opener through", () => {
  const found = contributors(pull, [commit({ id: OWNER, login: "owner" })]);
  assert.deepEqual(missingSignatures(found, [], OWNER).unsigned, [ada]);
});

test("the owner and Dependabot need no signature; a name with bot in it does", () => {
  const people = [{ id: OWNER, login: "owner" }, { id: 49699333, login: "dependabot[bot]" }, abbott];
  assert.deepEqual(missingSignatures({ people, unlinked: [] }, [], OWNER).unsigned, [abbott]);
});

test("a signature belongs to the account, not to the username", () => {
  const found = contributors(pull, []);
  assert.deepEqual(missingSignatures(found, [{ id: 10, login: "old-name" }], OWNER).unsigned, []);
  assert.deepEqual(missingSignatures(found, [{ id: 99, login: "ada" }], OWNER).unsigned, [ada]);
});

test("a commit without an account fails the check", async () => {
  const { api } = fakeGitHub({ commits: [commit(ada), commit(null, "1234567890")], signatures: [ada] });
  const missing = await check(api, prEvent);
  assert.deepEqual(missing, { unsigned: [], unlinked: ["1234567890"] });
  assert.match(report(missing, "url"), /1234567\b.*\n\n.*recheck/);
});

test("the report asks for the sentence, and is empty when everyone signed", () => {
  const text = report({ unsigned: [ada, abbott], unlinked: [] }, "https://cla");
  assert.match(text, /@ada, @abbott/);
  assert.ok(text.includes(`\n\n> ${SENTENCE}`) && text.includes("https://cla"));
  assert.equal(report({ unsigned: [], unlinked: [] }, "url"), "");
});

test("reads every commit of a long pull request", async () => {
  const commits = Array.from({ length: 304 }, (_, i) => commit(ada, String(i)));
  const { api } = fakeGitHub({ commits });
  assert.equal((await pullCommits(api, pull)).length, 304);
});

test("fails when GitHub leaves commits out", async () => {
  await assert.rejects(pullCommits(async () => ({ total_commits: 3, commits: [] }), pull), /0 of 3/);
});

test("without a signature file nobody has signed, but any other error stops the check", async () => {
  assert.deepEqual((await check(fakeGitHub().api, prEvent)).unsigned, [ada]);
  await assert.rejects(readSignatures(async () => { throw httpError(500); }), { status: 500 });
});

test("signing saves who, when, where and which text, then runs the check again", async () => {
  const { api, state } = fakeGitHub({ signatures: [], runs: [failed] });
  assert.equal(await sign(api, commentEvent(SENTENCE), options), "rerun");
  assert.deepEqual(state.signatures, [{
    id: 10, login: "ada", signedAt: "2027-01-02T03:04:05Z", comment: "https://github.com/c/77", cla: options.claUrl,
  }]);
  assert.equal(state.reaction, "+1");
  assert.ok(state.calls.includes("POST actions/runs/42/rerun"));
  assert.deepEqual((await check(api, prEvent)).unsigned, []);
});

test("the check runs again even when the reaction is refused", async () => {
  const { api, state } = fakeGitHub({ signatures: [], runs: [failed], noReactions: true });
  assert.equal(await sign(api, commentEvent(SENTENCE), options), "rerun");
  assert.equal(state.signatures.length, 1);
});

test("nobody can sign for someone else's pull request", async () => {
  const { api, state } = fakeGitHub({ signatures: [], runs: [failed] });
  assert.equal(await sign(api, commentEvent(SENTENCE, abbott), options), "not a contributor");
  assert.deepEqual(state.signatures, []);
  assert.equal(state.reaction, "confused");
});

test("other comments, and comments on issues, do nothing", async () => {
  const { api, state } = fakeGitHub();
  assert.equal(await sign(api, commentEvent("Looks good"), options), "ignored");
  assert.equal(await sign(api, commentEvent(SENTENCE, ada, { number: 5 }), options), "ignored");
  assert.deepEqual(state.calls, []);
});

test("recheck signs nothing", async () => {
  const { api, state } = fakeGitHub({ signatures: [], runs: [failed] });
  assert.equal(await sign(api, commentEvent("recheck"), options), "rerun");
  assert.deepEqual(state.signatures, []);
});

test("two signatures at once are both kept", async () => {
  const { api, state } = fakeGitHub({ signatures: [], conflicts: 2 });
  await saveSignature(api, { id: 10, login: "ada" });
  assert.deepEqual(state.signatures.map((s) => s.id), [901, 900, 10]);
});

test("signing twice keeps the first signature", async () => {
  const { api, state } = fakeGitHub({ signatures: [{ id: 10, signedAt: "first" }] });
  await saveSignature(api, { id: 10, signedAt: "second" });
  assert.deepEqual(state.signatures, [{ id: 10, signedAt: "first" }]);
});

test("a check still going is waited for, and one that passed is left alone", async () => {
  const going = fakeGitHub({ runs: [{ id: 42, status: "in_progress" }, failed] });
  assert.equal(await rerunCheck(going.api, "head", async () => {}), "rerun");
  const passed = fakeGitHub({ runs: [{ id: 42, status: "completed", conclusion: "success" }] });
  assert.equal(await rerunCheck(passed.api, "head"), "success");
  assert.ok(!passed.state.calls.some((call) => call.startsWith("POST")));
});

test("an API error has its status", async () => {
  const fetch = async () => new Response("no", { status: 403 });
  await assert.rejects(githubApi({ token: "t", repository: "o/r", fetch })("GET", "pulls/1"), { status: 403 });
});

test("the sentence is the same everywhere a contributor reads it", () => {
  for (const file of ["../CLA.md", "../CONTRIBUTING.md", "../pull_request_template.md"]) {
    assert.ok(readFileSync(new URL(file, import.meta.url), "utf8").includes(SENTENCE), file);
  }
});
