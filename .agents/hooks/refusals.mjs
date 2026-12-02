// The refusals the kit enforces under every engine (feature 011 FR-006): one list, read by the
// OpenCode plugin (.opencode/plugins/system-reminders.js) and the Claude Code pre-tool hook
// (claude-pre-tool.mjs). The rules up to `git push --force` and the default-branch and scratch
// checks were the plugin's own (feature 009 FR-034), moved here unchanged.
import { execFile } from "node:child_process"
import path from "node:path"
import { promisify } from "node:util"

const run = promisify(execFile)

// Git operations an agent may not run in a tree it may be sharing, tested against each
// segment of a command with its quoted text removed (a commit message is not a flag).
const GIT_REFUSALS = [
  {
    test: /^git add\b.*\s(-A|--all|\.)(\s|$)/,
    rule: "`git add -A` and `git add .` stage the whole tree, putting another agent's or a person's unfinished edits in your commit.",
    fix: "Stage the paths you changed: `git add -- <path> <path>`.",
  },
  // The unattended contract already forbade these two (plan-run, FR-163); the hook let them
  // through (deep review D10, 01/12/2026).
  {
    test: /^git add\b.*\s(-u|--update)(\s|$)/,
    rule: "`git add -u` stages every tracked change in the tree, including work that is not yours.",
    fix: "Stage the paths you changed: `git add -- <path> <path>`.",
  },
  {
    test: /^git add\b.*\s[^\s-][^\s]*\/(\s|$)/,
    rule: "Adding a directory stages every edit beneath it, including another agent's or a person's.",
    fix: "Stage the files you changed by name: `git add -- <path> <path>`.",
  },
  {
    test: /^git commit\b.*\s(--all|-[a-zA-Z]*a[a-zA-Z]*)(\s|$)/,
    rule: "`git commit -a` commits every tracked change, including work that is not yours.",
    fix: "Stage the paths you changed, then commit without `-a`.",
  },
  {
    test: /^git clean\b(?!.*\s(--\s+\S|-n\b|--dry-run\b))/,
    rule: "`git clean` without `-- <paths>` deletes untracked files anywhere in the tree, including work nobody has committed.",
    fix: "Scope it: `git clean -f -- <path>`.",
  },
  {
    test: /^git reset\b.*\s--hard\b/,
    rule: "`git reset --hard` discards uncommitted work in a tree you may be sharing.",
    fix: "Revert only the paths you touched: `git checkout -- <path>`.",
  },
  {
    test: /^git stash (drop|clear)\b/,
    rule: "Dropping a stash destroys work that may not be yours.",
    fix: "Leave the stash and report its `git stash list` entry.",
  },
  {
    test: /^git (checkout|restore)\b.*\s(--\s+)?\.(\s|$)/,
    rule: "`git checkout .` and `git restore .` discard every uncommitted change in the tree.",
    fix: "Name the paths to revert: `git checkout -- <path>`.",
  },
  {
    test: /^git push\b.*\s(--force(?!-with-lease|-if-includes)\b|-f\b)/,
    rule: "`git push --force` can overwrite commits someone else pushed.",
    fix: "Use `--force-with-lease`, which refuses when the remote moved.",
  },
  {
    test: /^gh pr merge\b.*\s(--delete-branch|-d)\b/,
    rule: "Deleting the head branch on merge has deleted default branches; branches are kept until the loop's keepBranchUntil says otherwise.",
    fix: "Merge without `--delete-branch`.",
  },
  {
    test: /^git push\b(.*\s(--delete|-d)\b|(\s+-\S+)*\s+\S+\s+:\S)/,
    rule: "Deleting a remote branch is a person's decision, not an agent's.",
    fix: "Leave the branch and say in your report that it can go.",
  },
  {
    test: /^git branch\b.*\s(-[a-zA-Z]*D[a-zA-Z]*\b|--delete\b.*\s(--force|-f)\b|(--force|-f)\b.*\s--delete\b)/,
    rule: "Force-deleting a branch loses work that was never merged.",
    fix: "Leave it, or delete it with `git branch -d` once it is merged.",
  },
  {
    // Deleting a branch through the API is the same act as `git push --delete` (deep review D10).
    test: /^gh api\b(?=.*\s(-X|--method)\s*DELETE\b)(?=.*\/git\/refs\/)/,
    rule: "Deleting a branch through the API is a person's decision, not an agent's.",
    fix: "Leave the branch and say in your report that it can go.",
  },
  {
    test: /^git rebase\b.*\s--onto\b/,
    rule: "`git rebase --onto` rewrites history others build on; the factory forbids it for promotion recovery.",
    fix: "Rebase onto the branch's own base, or hand the branch to a person.",
  },
]

// Writing somewhere outside the repository, where nothing after this step can find it.
// `/tmp/gh-aw/` is the agent workflow runtime's own directory, which its prompts name.
const SHELL_WRITE = /(>>?|\btee\b|\bcp\b|\bmv\b|\bmkdir\b|\btouch\b|\bdd\b|\bmktemp\b|\bOut-File\b|\bSet-Content\b|\bNew-Item\b)/
const OUTSIDE_SCRATCH = /(\/tmp\/(?!gh-aw\/)|\/var\/tmp\/|\$TMPDIR|\$\{TMPDIR|\$TEMP\b|\$env:TEMP|%TEMP%|\bmktemp\b)/
const SCRATCH_FIX = "Write scratch files under `.opencode/.tmp/` in the repository."

function stripQuoted(text) {
  return text.replace(/"(?:[^"\\]|\\.)*"|'[^']*'/g, '""')
}

// Every segment of a compound command has to pass on its own, with git's global options
// (`-C <dir>`, `-c <key>=<value>`) and leading variable assignments removed.
function segments(command) {
  return stripQuoted(command)
    .split(/\|\||&&|;|\||\n/)
    .map(part => part.trim().replace(/^(\w+=\S*\s+)+/, "").replace(/^git(\s+(-C|-c)\s+\S+)+/, "git").replace(/\s+/g, " "))
    .filter(Boolean)
}

function refusal(rule, fix) {
  return `Refused by the kit's guardrails: ${rule}\n${fix}`
}

async function gitOutput(directory, args) {
  return (await run("git", args, { cwd: directory })).stdout.trim()
}

async function defaultBranch(directory) {
  const remote = await gitOutput(directory, ["symbolic-ref", "--short", "refs/remotes/origin/HEAD"]).catch(() => "")
  if (remote) return remote.replace(/^origin\//, "")
  return gitOutput(directory, ["config", "--get", "init.defaultBranch"]).catch(() => "")
}

async function pushRefusal(directory, segment, branch) {
  if (!branch) return null
  const words = segment.split(/[\s:]+/).slice(2).filter(word => !word.startsWith("-")).map(word => word.replace(/^\+/, ""))
  if (words.includes(branch) || words.includes(`refs/heads/${branch}`)) {
    return refusal(`This pushes \`${branch}\`, the default branch. Work reaches it through a pull request.`, "Push your work branch instead.")
  }
  if (words.length <= 1 && await gitOutput(directory, ["branch", "--show-current"]).catch(() => "") === branch) {
    return refusal(`You are on \`${branch}\`, the default branch, and this pushes it.`, "Move the work to a branch first: `git switch -c <branch>`.")
  }
  return null
}

function outsideRepository(directory, target) {
  if (typeof target !== "string" || !path.isAbsolute(target)) return false
  const normalise = value => (process.platform === "win32" ? path.resolve(value).toLowerCase() : path.resolve(value))
  const relative = path.relative(normalise(directory), normalise(target))
  return relative.startsWith("..") || path.isAbsolute(relative)
}

/** Why the kit refuses this tool call, or null. Throws only on its own failure. */
export async function refusalFor(directory, tool, args) {
  if (tool === "write" || tool === "edit") {
    const target = args?.filePath ?? args?.path
    return outsideRepository(directory, target) ? refusal(`\`${target}\` is outside the repository, so nothing later in the run can see it.`, SCRATCH_FIX) : null
  }
  if (tool !== "bash" || typeof args?.command !== "string") return null
  if (SHELL_WRITE.test(args.command) && OUTSIDE_SCRATCH.test(args.command)) {
    return refusal("Scratch files belong inside the repository, where the next step and the next agent can find them.", SCRATCH_FIX)
  }
  let branch
  for (const segment of segments(args.command)) {
    const hit = GIT_REFUSALS.find(entry => entry.test.test(segment))
    if (hit) return refusal(hit.rule, hit.fix)
    if (!/^git push\b/.test(segment)) continue
    branch ??= await defaultBranch(directory)
    const pushed = await pushRefusal(directory, segment, branch)
    if (pushed) return pushed
  }
  return null
}
