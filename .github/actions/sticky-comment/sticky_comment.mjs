// Creates or updates the one comment a workflow keeps on a pull request, found again by the
// marker it starts with. security-scan/inline_allows.mjs keeps its own copy: a published action
// loads no file from outside its own directory.
import { readFileSync } from 'node:fs';

// The workflow token's login, which writes every comment this action makes.
export const BOT_LOGIN = 'github-actions[bot]';

// An HTML comment on one line, so the comment's text does not show it. An empty marker would
// match every comment the bot has made, another workflow's among them. Checked without a regex
// shaped like an HTML comment, which would read as a filter for comments in markup.
const isMarker = marker => !/[\r\n]/.test(marker) && marker.startsWith('<!-- ') && marker.endsWith(' -->') && marker.slice(5, -4).trim() !== '';

export default async function run({ github, context, core }) {
  const marker = process.env.MARKER || '';
  const create = process.env.CREATE;
  if (!isMarker(marker)) {
    core.setFailed('marker must be an HTML comment on one line, such as <!-- coverage-comment -->');
    return;
  }
  if (create !== 'true' && create !== 'false') {
    core.setFailed('create must be true or false');
    return;
  }
  const pullRequest = context.payload.pull_request;
  if (!pullRequest?.number) {
    core.setFailed('A sticky comment needs a pull_request event');
    return;
  }
  const text = readFileSync(process.env.BODY_FILE, 'utf8');
  const { owner, repo } = context.repo;
  // A fork's pull request runs with a read-only token, which cannot comment. The warning names
  // the text by its first line, and says nothing when there was nothing to post.
  if (pullRequest.head?.repo?.full_name !== `${owner}/${repo}`) {
    if (create === 'true') {
      const title = text.split('\n', 1)[0].replace(/^#+\s*/, '');
      core.warning(`${title}: no comment on a fork's pull request, whose token cannot write one. The job summary has it.`);
    }
    return;
  }
  // The marker's own line heads the comment, so one marker cannot match another that it begins.
  const head = `${marker}\n`;
  const body = `${head}${text}`;
  const issue_number = pullRequest.number;
  // Every page, so a long thread does not hide it, and only this workflow's own: anyone can
  // write the marker into a comment of theirs, and updating someone else's fails.
  const comments = await github.paginate(github.rest.issues.listComments, { owner, repo, issue_number, per_page: 100 });
  const existing = comments.find(comment => comment.user?.login === BOT_LOGIN && (comment.body || '').startsWith(head));
  if (existing) {
    await github.rest.issues.updateComment({ owner, repo, comment_id: existing.id, body });
  } else if (create === 'true') {
    await github.rest.issues.createComment({ owner, repo, issue_number, body });
  }
}
