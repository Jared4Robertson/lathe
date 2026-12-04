# Contributing to Lathe

Thank you for helping. This page says how a change gets from your branch onto `main`. By contributing, you agree that your contributions are licensed under the [Apache License 2.0](LICENSE), the project's license, and you certify the Developer Certificate of Origin for each commit.

## Before you start

- **Open an issue first** for anything larger than a small fix, so the change can be agreed before you build it.
- **Read the spec.** Lathe describes itself in its own format: its specification is the data in [data/](data/), and [lathe/REFERENCE.md](lathe/REFERENCE.md) explains every kind of record. A change to behavior usually changes the records that describe it in the same branch.
- **Set up your clone** with Node 26 (see [.nvmrc](.nvmrc)), then once per clone:

  ```sh
  npm ci --prefix lathe && npm ci --prefix app && npm ci --prefix desktop && npm ci --prefix examples/tool-library
  git config core.hooksPath .githooks
  git config merge.lathe-data.name "Lathe data files"
  git config merge.lathe-data.driver "node lathe/bin/lathe.ts merge-data %O %A %B %P"
  ```

  The hook checks a squash commit's title on `main`; the merge driver merges the data files row by row (see the [package README](lathe/README.md#the-merge-driver)).

## One work item, one branch

Each change is one **work item**, tracked from the ask to its release. It is made on its own branch, named `wi/` and the work item's full ID (a lowercase UUID, and nothing after it):

```sh
git switch -c wi/01a23f60-1111-7aaa-8bbb-0123456789ab main
```

Keep a branch to one change: a fix and an unrelated cleanup are two work items. Changes reach `main` through the merge queue, never by a pull request: it combines the branches that are ready into a batch, checks the batch, and squash-merges each work item onto `main`.

## Name the work item and sign off every commit

Every commit on the branch ends with a `Work-Item:` trailer naming its work item, and a `Signed-off-by:` line with your name and email, matching the commit's author. The sign-off certifies the [Developer Certificate of Origin](https://developercertificate.org): that you wrote the change, or otherwise have the right to submit it under the project's license. Git adds both for you:

```sh
git commit -s --trailer "Work-Item: 01a23f60-1111-7aaa-8bbb-0123456789ab" -m "Explain what changed"
```

To sign off commits you already made on your branch, run `git rebase --signoff main`. The Commits step of `scripts/ci.sh` checks the branch's name and every commit it adds, with [lathe/scripts/check-commits.ts](lathe/scripts/check-commits.ts).

## Change the spec only through its commands

Spec records live in `data/*.jsonl`, one file per table. Never edit those files by hand: change them with the `lathe` CLI (`npm --prefix lathe run lathe -- <aggregate> <command> --root .. ...`; `lathe help` lists them), the Claude Code plugin's MCP tools, or the web app. Each command checks its aggregate's rules and refuses a write that breaks the model. Then run `npm --prefix lathe run check`: it must report 0 errors.

Specs name roles (Owner, Reader, Agent), never people. Nothing in the repository may name a product Lathe was tried on, a person, or one machine's own folders; a test (`lathe/test/public-tree.test.ts`) refuses them.

## Run the checks

[scripts/ci.sh](scripts/ci.sh) runs the local checks: the branch's commits, types, knip, every package's unit tests and `lathe check`. It exits non-zero if any step failed and writes a summary to `ci-result.md`; `--only "<step>"` runs one step.

```sh
scripts/ci.sh --title "fix(graph): a node keeps its place when its title changes"
```

[sdlc.yaml](sdlc.yaml) lists these checks for the work item lifecycle. Before review, they run on the branch's exact tree (its `git rev-parse 'HEAD^{tree}'`), and their result is signed: a **signed pass**. CI runs one check, `signed-pass` ([ci workflow](.github/workflows/ci.yml)): the head of a work item's branch or of a merge batch must have a signed pass for its exact tree. Nothing else in CI gates a merge.

The browser suites (`scripts/ci.sh --browser`: stability, accessibility and phone layout) run nightly, on each release and by hand ([e2e workflow](.github/workflows/e2e.yml)), never as a gate. If your change touches the web app, add or update the scenarios they need. Every night the [nightly workflow](.github/workflows/nightly.yml) also runs every local check on `main` and fails if CI and the signed pass for `main`'s tree disagree, or `main` has no signed pass.

## The squash commit's title

Each work item lands on `main` as **one squash commit**, whose title must carry a [Conventional Commits](https://www.conventionalcommits.org) type, and whose trailers name the work item:

```
type(scope)!: summary
```

- **type:** `feat`, `fix`, `perf`, `refactor`, `docs`, `test`, `build`, `ci`, `chore`, `revert`, or `spec` for a change to the spec's records alone (`data/*.jsonl`).
- **scope** (optional): the domain or area in lowercase, such as `journeys`, `graph` or `server`.
- **`!`** marks a breaking change.

Commit titles on your branch can be free-form. `scripts/ci.sh --title "<title>"` checks the planned title, and the commit-msg hook checks it on `main`. Release notes are grouped by these types.

## Style

- Plain, direct English with American spelling (modeling, color, center), in code, specs and docs.
- When you rename or reshape something, change every call site, record and test to the new form in the same change, and remove the old one. Lathe keeps no aliases, redirects or compatibility shims.
- When you remove something, remove what only served it too: code, styles, tests, records and docs.

## Reporting a security problem

Please do not open a public issue. See [SECURITY.md](SECURITY.md).

## Code of conduct

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).
