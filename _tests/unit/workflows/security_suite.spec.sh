#!/usr/bin/env shellspec
# security-suite.yml's analysis goes to the job summary on every pull request, and as one comment
# through the sticky-comment action, which posts nothing on a fork's pull request and warns. The
# names, lines and messages the pull request wrote appear in code spans that none of them can end.

Describe "security-suite.yml"
WORKFLOW="${PROJECT_ROOT}/.github/workflows/security-suite.yml"

analyze_script() {
  yq -r '.jobs["security-analysis"].steps[] | select(.id == "analyze") | .with.script' "$WORKFLOW"
}

Describe "the analysis step"
It "writes the analysis to a file under RUNNER_TEMP and to the job summary, and calls no comments API"
When call analyze_script
The output should include "path.join(process.env.RUNNER_TEMP, 'security-analysis.md')"
The output should include "core.setOutput('comment_file', commentFile)"
The output should include "await core.summary.addRaw(comment).write()"
The output should not include "rest.issues"
End

# Check Critical Issues fails the check on a critical finding or an incomplete scan.
It "heads the analysis with the result the check gives"
When call analyze_script
The output should include "const status = criticalCount > 0 ? '🚨' : incompleteScans.length > 0 ? '⚠️' : '✅';"
The output should include '## ${status} Security Analysis'
End

It "shows the names through compress-images' codeSpan, from the checkout"
When call analyze_script
The output should include "path.join(process.env.GITHUB_WORKSPACE, 'compress-images', 'compress_images.mjs')"
The output should include "const { codeSpan } = await import(pathToFileURL(compressImages).href);"
End

# Parameters repeats every example after it in its block, so the table has a block of its own.
Describe "codeSpan, as the script imports it"
show_code_span() {
  node --input-type=module -e "
const { codeSpan } = await import('${PROJECT_ROOT}/compress-images/compress_images.mjs');
for (const value of process.argv.slice(1)) console.log(codeSpan(value));" -- "$@"
}

Parameters
"a backtick, which would end the span" 'a`b.yml' '``a`b.yml``'
"a line break, which would end the line" "$(printf 'a\n# b.yml')" '`a # b.yml`'
"markdown, which stays inside the span" '[x](https://example.com) **y**' '`[x](https://example.com) **y**`'
End

It "keeps $1 inside one code span"
When call show_code_span "$2"
The output should equal "$3"
End
End

# An Opengrep message can quote the code a rule matched.
It "shows every name, uses: value, line and message the pull request wrote through codeSpan"
When call analyze_script
The output should include 'permSection.push(`\n**${codeSpan(change.file)}**:`);'
The output should include '${unchanged.map(l => `- ${codeSpan(l)}`)'
The output should include 'actionSection.push(`**${codeSpan(change.file)}**:`);'
The output should include 'actionSection.push(`- ${codeSpan(action)}`);'
The output should include 'in ${codeSpan(`${secret.file}:${secret.line}`)}'
The output should include 'vulnSection.push(`- ${codeSpan(`${vuln.file}:${vuln.line}`)} - ${codeSpan(vuln.message)}`);'
The output should include 'vulnSection.push(`  - Rule: ${codeSpan(vuln.rule)}`);'
The output should include 'in ${codeSpan(dep.file)}'
End

# codeSpan takes a string, and SARIF makes a result's ruleId optional.
It "names a result without a rule id Unknown"
When call analyze_script
The output should include "rule: result.ruleId || 'Unknown',"
End
End

Describe "the comment"
comment_step() {
  yq -r '.jobs["security-analysis"].steps[] | select(.name == "Comment on the pull request") | (.["if"] // "every run", .uses, .with.marker, .with["body-file"])' "$WORKFLOW"
}

It "is posted through the sticky-comment action, which handles a fork's pull request"
When call comment_step
The line 1 of output should equal "every run"
The line 2 of output should equal "./.github/actions/sticky-comment"
The line 3 of output should equal "<!-- security-analysis-bot-comment -->"
The line 4 of output should equal '${{ steps.analyze.outputs.comment_file }}'
End

It "follows the analysis and comes before the check that fails the job"
When call yq -r '.jobs["security-analysis"].steps[].name' "$WORKFLOW"
The output should include "$(printf '%s\n' 'Analyze Security Results' 'Comment on the pull request' 'Check Critical Issues')"
End
End

# The check's script, run as github-script runs it: the body of an async function, with a
# stand-in for core.
Describe "the check"
It "runs whatever the analysis did, and reads its outcome"
When call yq -r '.jobs["security-analysis"].steps[] | select(.name == "Check Critical Issues") | (.["if"], .env.ANALYZE_OUTCOME, .env.CRITICAL_COUNT)' "$WORKFLOW"
The line 1 of output should equal "always()"
The line 2 of output should equal '${{ steps.analyze.outcome }}'
The line 3 of output should equal '${{ steps.analyze.outputs.critical_issues }}'
End

Describe "on each result of the analysis"
run_check() {
  ANALYZE_OUTCOME=$1 CRITICAL_COUNT=$2 INCOMPLETE_SCANS=$3 \
    SCRIPT="$(yq -r '.jobs["security-analysis"].steps[] | select(.name == "Check Critical Issues") | .with.script' "$WORKFLOW")" \
    node --input-type=module -e '
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const core = {
  setFailed: message => {
    console.log(`::error::${message}`);
    process.exitCode = 1;
  },
};
await new AsyncFunction("core", process.env.SCRIPT)(core);'
}

NOT_FINISHED="::error::The analysis did not finish, so it counted no findings. See the Analyze Security Results step."

Parameters
success 0 "" success "No critical security issues found."
success 2 "" failure "::error::Found 2 critical security issue(s). Please review and address them before merging."
success 0 "Opengrep" failure "::error::These scanners did not complete: Opengrep. See the workflow log."
failure "" "" failure "$NOT_FINISHED"
failure 0 "" failure "$NOT_FINISHED"
skipped "" "" failure "$NOT_FINISHED"
success "" "" failure "$NOT_FINISHED"
End

It "gives $4 when the analysis gives $1, critical count \"$2\" and incomplete scans \"$3\""
When call run_check "$1" "$2" "$3"
The status should be "$4"
The output should equal "$5"
End
End
End

It "runs on a pull request that changes an .mjs file"
When call yq -r '.on.pull_request.paths[]' "$WORKFLOW"
The output should include "**/*.mjs"
End
End
