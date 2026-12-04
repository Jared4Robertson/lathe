// LA-STD-ENGINEERING-R01 (the commit-msg hook and lathe/scripts/check-commits.ts, LA-CHK-TOOL01): each change is made
// on its work item's branch, wi/<id>, whose every commit names that work item and is signed off, and lands on main as
// one squash commit whose title carries a Conventional Commits type. Its rules on titles, branches and
// commits, its entry points (--title, as scripts/ci.sh passes it, --message-file, --branch and --range), and the
// commit-msg hook and a branch's commits in temporary git repos made here, which get their author from the environment,
// read no machine git config and set core.hooksPath in their own config only.
import { spawnSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterAll, describe, expect, it } from 'vitest';
import { branchProblem, commitProblems, isWorkItemId, messageTitle, messageTrailers, titleProblem } from '../scripts/check-commits.ts';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const SCRIPT = path.join(REPO, 'lathe', 'scripts', 'check-commits.ts');
const GIT_ENV = {
  ...process.env,
  GIT_CONFIG_GLOBAL: '/dev/null',
  GIT_CONFIG_NOSYSTEM: '1',
  GIT_AUTHOR_NAME: 'Owner',
  GIT_AUTHOR_EMAIL: 'owner@example.com',
  GIT_COMMITTER_NAME: 'Owner',
  GIT_COMMITTER_EMAIL: 'owner@example.com',
};
const temps: string[] = [];
afterAll(() => temps.forEach((dir) => rmSync(dir, { recursive: true, force: true })));

function temp() {
  const dir = mkdtempSync(path.join(tmpdir(), 'lathe-commits-'));
  temps.push(dir);
  return dir;
}
function git(cwd: string, ...args: string[]) {
  return spawnSync('git', args, { cwd, env: GIT_ENV, encoding: 'utf8' });
}
function check(cwd: string, ...args: string[]) {
  return spawnSync(process.execPath, [SCRIPT, ...args], { cwd, env: GIT_ENV, encoding: 'utf8' });
}

describe('LA-STD-ENGINEERING-R01-T01 the squash commit a change lands on main with carries a type', () => {
  it('passes typed titles, with or without a scope and a breaking mark', () => {
    for (const title of [
      'feat(journeys): a journey runs from a trigger to a result',
      'fix: the Graph frames the focus',
      'spec(graph): the walk test starts in Test planning',
      'feat(server)!: drop the old route',
      'refactor(local-network): one serving use case',
      'chore(main): release 6.1.0',
    ]) expect(titleProblem(title), title).toBeNull();
  });

  it('refuses a title with no type, an unknown type, a bad scope or no summary, each with its reason', () => {
    expect(titleProblem('Merge 241-generators (four more Adds generated)')).toMatch(/opens with no type/);
    expect(titleProblem("Merge branch 'main' into 243-typed-commits")).toMatch(/opens with no type/);
    expect(titleProblem('Stability: the walk starts from Test planning')).toMatch(/"Stability" is not a type/);
    expect(titleProblem('feature: something')).toMatch(/"feature" is not a type/);
    expect(titleProblem('Fix: capitalized')).toMatch(/"Fix" is not a type/);
    expect(titleProblem('feat(Journeys): upper-case scope')).toMatch(/scope \(Journeys\)/);
    expect(titleProblem('feat:no space')).toMatch(/one space/);
    expect(titleProblem('feat: ')).toMatch(/one space/);
    expect(titleProblem('')).toMatch(/opens with no type/);
  });

  it('reads a message\'s title past blank lines and the comments git strips', () => {
    expect(messageTitle('\n# Squash commit -- not updating HEAD\nfix: the title\n\n* A branch commit\n')).toBe('fix: the title');
  });

  it('--title and --message-file pass a typed title and refuse an untyped one, naming it', () => {
    const dir = temp();
    expect(check(dir, '--title', 'docs: the README says how to enable the hook').status).toBe(0);
    const refused = check(dir, '--title', 'Add the hook');
    expect(refused.status).toBe(1);
    expect(refused.stderr).toContain('Add the hook');
    const file = path.join(dir, 'COMMIT_EDITMSG');
    writeFileSync(file, 'ci: check PR titles\n\n* Stability: a free-form branch commit\n');
    expect(check(dir, '--message-file', file).status).toBe(0);
    writeFileSync(file, 'Check PR titles\n');
    expect(check(dir, '--message-file', file).status).toBe(1);
    expect(check(dir).status).toBe(2);
  });

  it('the commit-msg hook refuses an untyped title on main and lets a branch\'s commits be free-form', () => {
    const repo = temp();
    mkdirSync(path.join(repo, 'lathe', 'scripts'), { recursive: true });
    cpSync(SCRIPT, path.join(repo, 'lathe', 'scripts', 'check-commits.ts'));
    cpSync(path.join(REPO, '.githooks'), path.join(repo, '.githooks'), { recursive: true });
    expect(git(repo, 'init', '--quiet', '--initial-branch=main').status).toBe(0);
    expect(git(repo, 'config', 'core.hooksPath', '.githooks').status).toBe(0);
    expect(git(repo, 'add', '.').status).toBe(0);

    const untyped = git(repo, 'commit', '--quiet', '-m', 'Add the check');
    expect(untyped.status).not.toBe(0);
    expect(untyped.stderr).toContain('Add the check');
    expect(git(repo, 'commit', '--quiet', '-m', 'build: add the check').status).toBe(0);

    expect(git(repo, 'switch', '--quiet', '-c', 'work').status).toBe(0);
    expect(git(repo, 'commit', '--quiet', '--allow-empty', '-m', 'Stability: a free-form branch commit').status).toBe(0);
    expect(git(repo, 'switch', '--quiet', 'main').status).toBe(0);
    expect(git(repo, 'merge', '--quiet', '--squash', 'work').status).toBe(0);
    expect(git(repo, 'commit', '--quiet', '--allow-empty', '-m', 'Squash work').status).not.toBe(0);
    expect(git(repo, 'commit', '--quiet', '--allow-empty', '-m', 'test(graph): squash work\n\n* Stability: a free-form branch commit').status).toBe(0);
    expect(git(repo, 'log', '--format=%s', 'main').stdout).toBe('test(graph): squash work\nbuild: add the check\n');
  });
});

describe('LA-STD-ENGINEERING-R01-T02 a work item\'s branch is wi/<id>, and each of its commits names the work item and is signed off', () => {
  const ID = '01a23f60-1111-7aaa-8bbb-0123456789ab';
  const OTHER = '01a23f61-2222-7ccc-8ddd-0123456789cd';
  const AUTHOR = 'Owner <owner@example.com>';
  const signed = (body: string) => ({ sha: 'abc', author: AUTHOR, message: `fix: a thing\n\n${body}\n` });

  it('knows a full work item ID of any UUID version, lowercase, and nothing shorter or longer', () => {
    expect(isWorkItemId(ID)).toBe(true);
    expect(isWorkItemId('01a23f49-2daa-4117-9596-28183256d288')).toBe(true);
    for (const id of [ID.toUpperCase(), ID.slice(1), `${ID}0`, ID.replace(/-/g, ''), '01a23f60', 'TASK-COST', '']) expect(isWorkItemId(id), id).toBe(false);
  });

  it('passes the branch wi/<id> alone, and refuses a slug, another prefix, a short ID or no ID', () => {
    expect(branchProblem(`wi/${ID}`)).toBeNull();
    for (const branch of [`wi/${ID}-dark-mode`, `${ID}`, `feat/${ID}`, 'wi/01a23f60', `wi/${ID.toUpperCase()}`, 'ci/work-item-lifecycle']) {
      expect(branchProblem(branch), branch).toMatch(/wi\/<work item id>/);
    }
  });

  it('reads trailers from the last paragraph only, past the comments git strips, and none from a title alone', () => {
    expect(messageTrailers(`fix: a\n\nThe body.\n\nWork-Item: ${ID}\nSigned-off-by: ${AUTHOR}\n# a comment\n`)).toEqual([
      { key: 'Work-Item', value: ID },
      { key: 'Signed-off-by', value: AUTHOR },
    ]);
    expect(messageTrailers(`Work-Item: ${ID}`)).toEqual([]);
    expect(messageTrailers(`fix: a\n\nWork-Item: ${ID}\n\nThe body comes last.`)).toEqual([]);
  });

  it('passes a commit naming its work items with its author\'s sign-off, the key in any case, and names each thing a commit lacks', () => {
    expect(commitProblems(signed(`Work-Item: ${ID}\nSigned-off-by: ${AUTHOR}`))).toEqual([]);
    expect(commitProblems(signed(`work-item: ${ID}\nSigned-off-by: ${AUTHOR}`))).toEqual([]);
    expect(commitProblems(signed(`Work-Item: ${ID}\nWork-Item: ${OTHER}\nSigned-off-by: ${AUTHOR}`))).toEqual([]);
    expect(commitProblems(signed(`Signed-off-by: ${AUTHOR}`))).toEqual(["no 'Work-Item: <id>' trailer"]);
    expect(commitProblems(signed(`Work item: ${ID}\nSigned-off-by: ${AUTHOR}`))).toEqual(["no 'Work-Item: <id>' trailer"]);
    expect(commitProblems(signed(`Work-Item: ${ID}`))).toEqual([`no 'Signed-off-by: ${AUTHOR}'`]);
    expect(commitProblems(signed(`Work-Item: ${ID}\nSigned-off-by: Someone Else <else@example.com>`))).toEqual([`no 'Signed-off-by: ${AUTHOR}'`]);
    expect(commitProblems(signed(`Work-Item: 01a23f60\nSigned-off-by: ${AUTHOR}`))[0]).toMatch(/is not a full work item ID/);
    expect(commitProblems({ sha: 'abc', author: AUTHOR, message: 'fix: a title alone\n' })).toHaveLength(2);
  });

  it('--branch and --range check a branch in a git repo, leaving out main\'s commits and merges', () => {
    const repo = temp();
    expect(git(repo, 'init', '--quiet', '--initial-branch=main').status).toBe(0);
    expect(git(repo, 'commit', '--quiet', '--allow-empty', '-m', 'build: start').status).toBe(0);
    expect(git(repo, 'switch', '--quiet', '-c', `wi/${ID}`).status).toBe(0);
    expect(git(repo, 'commit', '--quiet', '--allow-empty', '-s', '--trailer', `Work-Item: ${ID}`, '-m', 'Stability: free-form').status).toBe(0);
    expect(check(repo, '--branch', `wi/${ID}`).status).toBe(0);
    expect(check(repo, '--branch', 'work').status).toBe(1);
    const passed = check(repo, '--range', `main...wi/${ID}`);
    expect(passed.status, passed.stderr).toBe(0);
    expect(passed.stdout).toContain('All 1 commits');

    expect(git(repo, 'commit', '--quiet', '--allow-empty', '--trailer', `Work-Item: ${ID}`, '-m', 'unsigned').status).toBe(0);
    const refused = check(repo, '--range', 'main...HEAD');
    expect(refused.status).toBe(1);
    expect(refused.stderr).toContain("unsigned: no 'Signed-off-by: Owner <owner@example.com>'");
    expect(refused.stderr).toContain('1 of 2 commits refused');
    expect(check(repo, '--range', 'main...nowhere').status).toBe(2);
  });
});
