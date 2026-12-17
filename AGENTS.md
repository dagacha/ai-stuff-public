# Agent instructions

## Simplicity

Apply these rules to all feature work, bug fixes, and delegated work.

- Build the smallest change that solves the core user problem.
- Fit the change into the existing architecture. Do not redesign the system.
- Reuse established patterns: code idioms, user interactions, and test style.
- Do not add complexity for possible future needs.
- If the work will take more than one or two days, reduce the scope before you start. State what you defer.

## Spec

Before implementation, write a short spec in the chat or plan. Do not write it to a file unless asked.

- Problem: What user problem must we solve?
- Success criteria: What observable results prove it works?
- Minimal implementation: What is the smallest sufficient change?
- Deferred: What is out of scope?

Skip the spec for trivial changes, such as a typo or a one-line fix.

## Writing

Use ASD-STE100 as the target for prose: docs, code comments, commit messages, PR text, and reviews. Aim for about 80% adherence when strict compliance would reduce clarity. Use short sentences, familiar words, and one term for one concept.

## Test-driven development

Use red-green-refactor for each new feature and bug fix when automated testing is practical.

1. Red: Write the smallest test that describes the required behavior. Run it and confirm that it fails for the expected reason. For a bug fix, the test must reproduce the defect.
2. Green: Make the smallest production-code change that passes the test. Run the focused test again and confirm that it passes.
3. Refactor: Remove duplication or improve clarity only when needed. Run the focused test and the relevant existing suite.

- Do not write the implementation before you confirm the red test.
- Do not weaken, remove, or skip an existing test to make a change pass.
- Test observable behavior. Do not use mocks when a simpler behavior test is practical.
- TDD is optional for documentation, formatting, generated files, and changes that cannot be tested automatically at reasonable cost. State why, and describe the verification you did.

## Delegation

- Each agent must read the applicable AGENTS.md files before it starts. If they are not available, put this full file in the task instructions.
- Give each agent the same spec and a clear task boundary.
- Each agent must pass these rules to its own delegates.
- Each agent must return the completion report below.
- The lead agent must check returned work against these rules and fix departures before it marks the task complete.

## Completion report

Before you mark a task complete, check the success criteria and remove unnecessary scope. Then report:

- Success criteria met, with evidence.
- What changed.
- Tests: the test added or changed, how it failed in the red step, and the commands that verified the green step. If you did not use TDD, say why and what you verified instead.
- Deferred scope.
- Departures from these rules.

## Attribution

In each PR description, review summary, and standalone review comment, state the tool and model that did the work. Use their real names. Examples:

- "This PR was created with Claude Code (Claude Opus 5.5)."
- "This review was done with Codex."

Name the tool and model that you are running. Never name a tool that did not do the work. If you do not know the model, name only the tool.

## PR reviews

- Before you add comments, read the existing reviews and threads. Do not repeat issues that are already raised.
- Use inline comments on the relevant code lines wherever possible.
- Put the attribution in the review summary. If you post only standalone comments, put it in each comment.

## Replying to PR review comments

When asked to reply to review comments:

1. For each comment, fix the code, or push back with evidence.
2. Reply in every thread. For a fix, say what changed and name the commit. For a pushback, give the evidence.
3. Resolve a thread only after you fix it. Leave pushback threads open for the reviewer.
4. Do a fresh review pass on the updated diff. Follow the "PR reviews" rules.

## Merging

- Merge a PR only when the user asks.
- Prefer a merge commit ("Create a merge commit") when the repository settings allow it, unless the user asks for another method.
