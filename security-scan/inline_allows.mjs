// Lists the inline gitleaks:allow comments a pull request adds, in one pull request comment
// that each run of security-scan updates. Gitleaks skips the line such a comment is on. When
// the base branch keeps a Gitleaks config or ignore file, that is where an allowance can be
// reviewed in one place, so the comment names each new inline one until it is gone, and then
// says none remain. A pull request that never added one gets no comment.
//
// actions/github-script imports it and calls run({ github, context, core }). check-configs
// supplies BASE_SHA and HEAD_SHA, commits it has checked exist in the clone, and
// GITLEAKS_CONFIG is the gitleaks-config input, .gitleaks.toml when that is empty. The
// comment names a file and a line, never the line's text, which holds the secret the comment
// allows.

import { execFileSync } from 'node:child_process';

export const MARKER = '<!-- ivuorinen/actions security-scan: inline gitleaks:allow -->';
const ALLOW = 'gitleaks:allow';

// git ARGS, with attributes read from the base commit like the Gitleaks scan: a -diff the
// pull request adds would otherwise hide a file's changes. git's stderr, which can name the
// pull request's files, is kept from the log; the error thrown carries it.
function git(args, base) {
  return execFileSync('git', args, {
    encoding: 'utf8',
    env: { ...process.env, GIT_ATTR_SOURCE: base },
    maxBuffer: 1024 * 1024 * 1024,
    stdio: ['ignore', 'pipe', 'pipe'],
  });
}

function inCommit(commit, file) {
  try {
    execFileSync('git', ['cat-file', '-e', `${commit}:${file}`], { stdio: 'ignore' });
    return true;
  } catch {
    return false;
  }
}

// The bytes git's C-style quoting writes as a backslash and a letter.
const ESCAPES = new Map([
  ['a', 7],
  ['b', 8],
  ['f', 12],
  ['n', 10],
  ['r', 13],
  ['t', 9],
  ['v', 11],
  ['"', 34],
  ['\\', 92],
]);

// The name git's C-style quoting of QUOTED stands for: the bytes between the quotes, with
// each \ooo octal escape and each escape above decoded, read as UTF-8. Each byte is one
// latin1 character while the escapes are decoded.
function unquote(quoted) {
  const bytes = Buffer.from(quoted.slice(1, -1), 'utf8').toString('latin1');
  const decoded = bytes.replace(/\\([0-7]{3}|[abfnrtv"\\])/g, (_, escape) => String.fromCharCode(escape.length === 3 ? Number.parseInt(escape, 8) : ESCAPES.get(escape)));
  return Buffer.from(decoded, 'latin1').toString('utf8');
}

// The path a "+++ b/PATH" header names, or null for "+++ /dev/null". With
// core.quotePath=false git quotes only a path holding a quote, a backslash or a control
// character, and ends the header of an unquoted path holding a space with a tab, which is
// not part of the name.
function headerPath(header) {
  const name = header.slice('+++ '.length);
  if (name === '/dev/null') {
    return null;
  }
  if (name.startsWith('"')) {
    return unquote(name).slice('b/'.length);
  }
  return name.slice('b/'.length, name.endsWith('\t') ? -1 : undefined);
}

// The new-file line number a hunk header "@@ -A,B +C,D @@" starts at: C.
function hunkStart(header) {
  return Number.parseInt(header.split(' ')[2].slice(1), 10);
}

// Reads one line of a git diff -U0 into STATE, adding to FOUND each added line that holds
// gitleaks:allow. A "+++ " line names a file only in a file's header, before its first hunk:
// inside a hunk it is an added line that starts with "++".
function readLine(state, text, found) {
  if (text.startsWith('diff --git ')) {
    state.inHeader = true;
    state.file = null;
  } else if (state.inHeader && text.startsWith('+++ ')) {
    state.file = headerPath(text);
  } else if (text.startsWith('@@ ')) {
    state.inHeader = false;
    state.line = hunkStart(text);
  } else if (!state.inHeader && state.file !== null && text.startsWith('+')) {
    if (text.includes(ALLOW)) {
      found.push({ file: state.file, line: state.line });
    }
    state.line += 1;
  }
}

// The file and new line number of each added line in DIFF, a git diff -U0, that holds
// gitleaks:allow.
export function addedAllows(diff) {
  const found = [];
  const state = { file: null, inHeader: false, line: 0 };
  for (const text of diff.split('\n')) {
    readLine(state, text, found);
  }
  return found;
}

export function render(allows, link) {
  if (allows.length === 0) {
    return `${MARKER}\n### ✅ Inline \`${ALLOW}\` comments\n\nNo inline \`${ALLOW}\` found anymore.\n`;
  }
  // The name is shown escaped: a line break in it would end the code span and let the rest of
  // the name render as markdown.
  const shown = file => JSON.stringify(file).slice(1, -1).replaceAll('`', "'");
  // Each item starts with a word: one that starts with [ reads as a link reference definition
  // when the name holds ]: and renders as an empty bullet.
  const items = allows.map(({ file, line }) => `- File [\`${shown(file)}:${line}\`](${link(file, line)})`);
  return [
    MARKER,
    `### ⚠️ Inline \`${ALLOW}\` comments`,
    '',
    `This pull request adds ${allows.length} inline \`${ALLOW}\` comment${allows.length === 1 ? '' : 's'}. ` +
      'Gitleaks skips the line each one is on. The base branch keeps a Gitleaks config or ignore file, ' +
      'where an allowance can be reviewed in one place:',
    '',
    ...items,
    '',
  ].join('\n');
}

// The workflow token's identity. It cannot ask who it is, as a user's token can.
const WORKFLOW_TOKEN_LOGIN = 'github-actions[bot]';

// The comment an earlier run posted: one that starts with the marker and was written by the
// identity posting now, so a comment with the marker by any other user or bot is never taken
// for it. A token that cannot tell its login, as the workflow token cannot, is taken for the
// workflow token; another app's token then posts a new comment on each run.
async function ownComment(github, comments) {
  let login = WORKFLOW_TOKEN_LOGIN;
  try {
    login = (await github.rest.users.getAuthenticated()).data.login;
  } catch {
    login = WORKFLOW_TOKEN_LOGIN;
  }
  return comments.find(comment => (comment.body || '').startsWith(MARKER) && comment.user && comment.user.login === login);
}

export default async function run({ github, context, core }) {
  const base = process.env.BASE_SHA;
  const head = process.env.HEAD_SHA;
  // GITLEAKS_CONFIG is the config Gitleaks scans with, a root .gitleaks.toml when the caller
  // names no other; check-configs has failed already when a named one is not in the base commit.
  const configs = [process.env.GITLEAKS_CONFIG, '.gitleaksignore'].filter(Boolean);
  if (!configs.some(file => inCommit(base, file))) {
    core.info('The base branch keeps no Gitleaks config or ignore file, so inline gitleaks:allow comments are not listed');
    return;
  }

  // The prefixes and the empty context are set here, because diff.noprefix,
  // diff.mnemonicPrefix and diff.interHunkContext would otherwise change what the reader gets.
  let diff;
  try {
    diff = git(['-c', 'core.quotePath=false', 'diff', '--no-color', '--no-ext-diff', '--src-prefix=a/', '--dst-prefix=b/', '-U0', '--inter-hunk-context=0', `${base}...${head}`], base);
  } catch (error) {
    // github-script would print a thrown error as it is, git's stderr and all; setFailed prints
    // it as a workflow command's data, escaped, where it cannot start a command of its own.
    core.setFailed(`git could not diff ${base}...${head}: ${error.stderr || error.message}`);
    return;
  }
  const allows = addedAllows(diff);
  const { owner, repo } = context.repo;
  const issue_number = context.payload.pull_request.number;
  // encodeURIComponent leaves ( and ) as they are, and an unbalanced one would end the link early
  // and let the rest of the name render as markdown.
  const segment = part => encodeURIComponent(part).replace(/[()]/g, c => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);
  const link = (file, line) => `${context.serverUrl}/${owner}/${repo}/blob/${head}/${file.split('/').map(segment).join('/')}#L${line}`;

  try {
    const comments = await github.paginate(github.rest.issues.listComments, { owner, repo, issue_number, per_page: 100 });
    const existing = await ownComment(github, comments);
    if (allows.length === 0 && !existing) {
      return;
    }
    const body = render(allows, link);
    if (existing) {
      await github.rest.issues.updateComment({ owner, repo, comment_id: existing.id, body });
    } else {
      await github.rest.issues.createComment({ owner, repo, issue_number, body });
    }
  } catch (error) {
    for (const { file, line } of allows) {
      core.warning(`Inline ${ALLOW} added: Gitleaks skips this line`, { file, startLine: line });
    }
    core.warning(`Could not post the inline ${ALLOW} comment, which needs pull-requests: write, a scope a fork's pull request does not get: ${error.message}`);
  }
}
