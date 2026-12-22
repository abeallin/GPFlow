<!-- BEGIN:nextjs-agent-rules -->

# This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->

## Merging a PR

Merge a pull request with `scripts/merge-when-green.sh <pr>`, in the background
once the PR is open; `--dry-run` shows what it would do. It merges only when
every check and commit status is green on a head that already contains all of
`main`. If `main` has moved on, it first merges `main` into the PR branch
(GitHub's "Update branch": never a rebase or force-push) and waits for CI on
that head, then squash-merges. A red check, a conflict, or CI that doesn't
finish stops it with `NOT MERGED` and the reason; fix the cause and run it again
rather than merging around it. Why: two PRs that each pass CI on their own base
can break `main` together (on 22 Dec 2026 that stopped cabeazy's `dev`
building). This repository is public, so branch protection could require
up-to-date branches too; until it does, this script is the check, and it works
the same either way.

