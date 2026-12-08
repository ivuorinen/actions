// Runs semantic-release through its JavaScript API and sets the npm-semantic-release outputs:
// the API returns the release it made, which semantic-release's command line only logs. As that
// command line does, the script first checks the running Node.js against semantic-release's
// engines range.
//
// The install step copies this script into the prefix npm ci installed this action's
// package-lock.json into, so the packages it imports resolve there, as Node resolves them for
// a module: @actions/core, which sets the outputs, has no entry require can resolve.
// semantic-release reads the rest itself: its configuration from the current directory, the
// tokens and the CI's details from the environment.

import { createRequire } from 'node:module';

// The runner's escaping for a workflow command's data, as compress_images.mjs has it: each
// action ships its own files.
const escapeData = text => text.replace(/%/g, '%25').replace(/\r/g, '%0D').replace(/\n/g, '%0A');

// semantic-release's API and @actions/core, once the running Node.js is in the range
// semantic-release's engines field gives, read with the semver semantic-release itself loads.
// Both load before any release, so a release is never made that the outputs cannot report.
async function load() {
  const require = createRequire(import.meta.url);
  const { engines } = require('semantic-release/package.json');
  const { satisfies } = createRequire(require.resolve('semantic-release/package.json'))('semver');
  if (!satisfies(process.version, engines.node)) {
    throw new Error(`semantic-release needs Node.js ${engines.node}, and this is ${process.version}`);
  }
  return { semanticRelease: (await import('semantic-release')).default, core: await import('@actions/core') };
}

async function main() {
  let semanticRelease;
  let core;
  try {
    ({ semanticRelease, core } = await load());
  } catch (error) {
    console.log(`::error::${escapeData(String(error?.message ?? error))}`);
    return 1;
  }
  let result;
  try {
    result = await semanticRelease();
  } catch {
    // semantic-release has logged the error, with the values of the environment it takes for
    // secrets hidden; it stops hiding them before it throws, so the message is not repeated.
    console.log('::error::semantic-release failed: its log above gives the reason');
    return 1;
  }
  // semantic-release returns false when it made no release, or a result whose nextRelease is
  // the release it made.
  const version = result?.nextRelease?.version || '';
  core.setOutput('new_release_published', version ? 'true' : 'false');
  core.setOutput('new_release_version', version);
  return 0;
}

process.exitCode = await main();
