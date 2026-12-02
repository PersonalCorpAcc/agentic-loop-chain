// Claude Code's PreToolUse hook for the kit's refusals (feature 011 FR-007). Claude Code passes
// the tool call as JSON on standard input; exit 2 stops the call and shows standard error to the
// model, exit 0 lets it run. The rules are the ones the OpenCode plugin enforces, read from the
// same list. Fails closed on a refusal and open on its own failure, saying which (FR-008).
import { pathToFileURL } from "node:url"
import { refusalFor } from "./refusals.mjs"

const TOOLS = { Bash: "bash", Write: "write", Edit: "edit", MultiEdit: "edit" }

/** The refusal for one Claude Code tool call, or null. */
export async function verdict(call, directory) {
  const tool = TOOLS[call?.tool_name]
  if (!tool) return null
  const input = call.tool_input ?? {}
  const args = tool === "bash" ? { command: input.command } : { filePath: input.file_path }
  return refusalFor(directory, tool, args)
}

/** Runs the hook on one raw standard input; returns the exit code and what to print. */
export async function hook(raw, env = process.env, cwd = process.cwd()) {
  try {
    const call = JSON.parse(raw)
    const refused = await verdict(call, call.cwd ?? env.CLAUDE_PROJECT_DIR ?? cwd)
    return refused ? { code: 2, stderr: refused } : { code: 0, stderr: "" }
  } catch (error) {
    return { code: 0, stderr: `[kit refusals] check failed open: ${error?.message}` }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  let raw = ""
  process.stdin.setEncoding("utf-8")
  for await (const chunk of process.stdin) raw += chunk
  const { code, stderr } = await hook(raw)
  if (stderr) process.stderr.write(`${stderr}\n`)
  process.exitCode = code
}
