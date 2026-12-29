// The CLA check: who has to sign, who has, and saving a new signature.
//
//   node .github/cla/cla.mjs check   in cla.yml, on a pull request, with a read-only token
//   node .github/cla/cla.mjs sign    in cla-sign.yml, on a comment, always the code on main
//
// Signatures are in signatures.json on the cla-signatures branch, which has to exist: GitHub doesn't create a branch
// for a new file. People are matched by account id, because a username can be changed and then taken by someone else.
import { appendFileSync, readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

export const SENTENCE = "I have read the CLA Document and I hereby sign the CLA";
const BRANCH = "cla-signatures";
const FILE = "signatures.json";
const DEPENDABOT_ID = 49699333;

const normalized = (text) => text.trim().replace(/\s+/g, " ").replace(/\.$/, "").toLowerCase();
/** The whole comment has to be the sentence: a quote of it, or a question about it, signs nothing. */
export const isSignature = (body) => normalized(body ?? "") === normalized(SENTENCE);
export const isRecheck = (body) => normalized(body ?? "") === "recheck";

/**
 * Whoever opened the pull request and the authors of its commits. The opener counts because anyone can write any
 * name and email in a commit, also the owner's, but GitHub vouches for who opened the pull request.
 */
export function contributors(pull, commits) {
  const people = new Map();
  if (pull.user) people.set(pull.user.id, pull.user.login);
  const unlinked = [];
  for (const commit of commits) {
    if (commit.author?.id) people.set(commit.author.id, commit.author.login);
    else unlinked.push(commit.sha);
  }
  return { people: [...people].map(([id, login]) => ({ id, login })), unlinked };
}

export function missingSignatures({ people, unlinked }, signatures, ownerId) {
  const covered = new Set([ownerId, DEPENDABOT_ID, ...signatures.map((signature) => signature.id)]);
  return { unsigned: people.filter((person) => !covered.has(person.id)), unlinked };
}

export function report({ unsigned, unlinked }, claUrl) {
  const lines = [];
  if (unsigned.length) {
    lines.push(
      `Not signed yet: ${unsigned.map((person) => `@${person.login}`).join(", ")}.`,
      `Please read the [CLA](${claUrl}), then post this sentence as a comment on the pull request, with nothing else in it:`,
      `> ${SENTENCE}`,
    );
  }
  if (unlinked.length) {
    lines.push(
      `These commits aren't linked to a GitHub account: ${unlinked.map((sha) => sha.slice(0, 7)).join(", ")}.`,
      "Add the email address used in them to your GitHub account, then comment `recheck`.",
    );
  }
  return lines.join("\n\n");
}

export function githubApi({ token, repository, fetch = globalThis.fetch }) {
  return async (method, path, body) => {
    const response = await fetch(`https://api.github.com/repos/${repository}/${path}`, {
      method,
      headers: {
        accept: "application/vnd.github+json",
        authorization: `Bearer ${token}`,
        "x-github-api-version": "2022-11-28",
      },
      body: body && JSON.stringify(body),
    });
    if (!response.ok) {
      const error = new Error(`${method} ${path}: ${response.status} ${await response.text()}`);
      error.status = response.status;
      throw error;
    }
    const text = await response.text();
    return text ? JSON.parse(text) : null;
  };
}

/** Through a comparison: the pull request's own list of commits stops at 250. */
export async function pullCommits(api, pull) {
  const commits = [];
  for (let page = 1; ; page++) {
    const result = await api("GET", `compare/${pull.base.sha}...${pull.head.sha}?per_page=100&page=${page}`);
    commits.push(...result.commits);
    if (commits.length >= result.total_commits) return commits;
    if (!result.commits.length) throw new Error(`Got ${commits.length} of ${result.total_commits} commits`);
  }
}

/** An empty list when there is no file yet. */
export async function readSignatures(api) {
  try {
    const file = await api("GET", `contents/${FILE}?ref=${BRANCH}`);
    return { sha: file.sha, signatures: JSON.parse(Buffer.from(file.content, "base64").toString()).signatures };
  } catch (error) {
    if (error.status === 404) return { sha: undefined, signatures: [] };
    throw error;
  }
}

/** Two people may sign at the same moment. GitHub refuses the second write, which then starts from the new file. */
export async function saveSignature(api, signature, attempts = 5) {
  for (let attempt = 1; ; attempt++) {
    const { sha, signatures } = await readSignatures(api);
    if (signatures.some((existing) => existing.id === signature.id)) return;
    const content = `${JSON.stringify({ signatures: [...signatures, signature] }, null, 2)}\n`;
    try {
      await api("PUT", `contents/${FILE}`, {
        branch: BRANCH,
        message: `CLA signed by ${signature.login}`,
        content: Buffer.from(content).toString("base64"),
        sha,
      });
      return;
    } catch (error) {
      if (![409, 422].includes(error.status) || attempt === attempts) throw error;
    }
  }
}

export async function check(api, event) {
  const pull = event.pull_request;
  const found = contributors(pull, await pullCommits(api, pull));
  const { signatures } = await readSignatures(api);
  return missingSignatures(found, signatures, event.repository.owner.id);
}

/** Runs the failed check of the pull request's latest commit again. One still going may have read the old list. */
export async function rerunCheck(api, headSha, wait = () => new Promise((resolve) => setTimeout(resolve, 5000))) {
  for (let attempt = 0; attempt < 24; attempt++) {
    const path = `actions/workflows/cla.yml/runs?event=pull_request&head_sha=${headSha}&per_page=1`;
    const run = (await api("GET", path)).workflow_runs[0];
    if (!run) return "none";
    if (run.status === "completed") {
      if (run.conclusion !== "failure") return run.conclusion;
      await api("POST", `actions/runs/${run.id}/rerun`);
      return "rerun";
    }
    await wait();
  }
  throw new Error("The CLA check is still running. Comment `recheck` when it has ended.");
}

export async function sign(api, event, { claUrl, wait }) {
  const { comment, issue } = event;
  const signing = isSignature(comment.body);
  if (!issue.pull_request || !(signing || isRecheck(comment.body))) return "ignored";
  const pull = await api("GET", `pulls/${issue.number}`);
  if (signing) {
    const { people } = contributors(pull, await pullCommits(api, pull));
    const isContributor = people.some((person) => person.id === comment.user.id);
    if (isContributor) {
      await saveSignature(api, {
        id: comment.user.id,
        login: comment.user.login,
        signedAt: comment.created_at,
        comment: comment.html_url,
        cla: claUrl,
      });
    }
    try {
      await api("POST", `issues/comments/${comment.id}/reactions`, { content: isContributor ? "+1" : "confused" });
    } catch (error) {
      console.warn(`No reaction on the comment: ${error.message}`); // only a courtesy; the check still has to run
    }
    if (!isContributor) return "not a contributor";
  }
  return rerunCheck(api, pull.head.sha, wait);
}

async function main(command) {
  const { GITHUB_TOKEN, GITHUB_REPOSITORY, GITHUB_EVENT_PATH, GITHUB_STEP_SUMMARY, GITHUB_SHA } = process.env;
  const event = JSON.parse(readFileSync(GITHUB_EVENT_PATH, "utf8"));
  const api = githubApi({ token: GITHUB_TOKEN, repository: GITHUB_REPOSITORY });
  const claUrl = (ref) => `https://github.com/${GITHUB_REPOSITORY}/blob/${ref}/.github/CLA.md`;
  if (command === "check") {
    const text = report(await check(api, event), claUrl("main"));
    if (GITHUB_STEP_SUMMARY) appendFileSync(GITHUB_STEP_SUMMARY, `${text || "Everyone has signed the CLA."}\n`);
    console.log(text ? `::error title=CLA::${text.replaceAll("\n", "%0A")}` : "Everyone has signed the CLA.");
    if (text) process.exitCode = 1;
  } else if (command === "sign") {
    // The commit on main, so the link always shows the text this person agreed to.
    console.log(await sign(api, event, { claUrl: claUrl(GITHUB_SHA) }));
  } else {
    throw new Error("Usage: cla.mjs check|sign");
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main(process.argv[2]);
