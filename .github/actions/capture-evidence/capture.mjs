// Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/capture-evidence/capture.mjs. Profile digest: 667543c8be00. Update with `software-factory update --force`; consumer edits may be overwritten.
//
// Replays a change's verification plan in a headless browser and keeps one screenshot per
// waypoint (feature 009 FR-027). No model and no secret: the plan is the agent kit's
// `plan-verification` output, a fenced YAML block, and every step is followed literally.
//
// The parsing, the validation and the path safety are pure and exported, so the loop's suite tests
// them without a browser. The browser is Playwright's Chromium, at the version toolchain.json pins.
//
// Usage: node capture.mjs <out dir> <plan.md> [<plan.md> ...]
// Environment: EVIDENCE_URL (the app's address, overriding the plan's), EVIDENCE_SIGN_IN (the
// repository's own sign-in file, if any), EVIDENCE_TIMEOUT_MS (per step, default 15000).
// Writes <out dir>/<plan slug>/<NN>-<capture>.png and <out dir>/manifest.json; exits 1 when any
// plan failed, after writing everything it could.

import { mkdir, readFile, writeFile } from "node:fs/promises";
import { basename, dirname, join, relative, resolve, sep } from "node:path";
import { pathToFileURL } from "node:url";

/** The actions a step may take, each with exactly one key. */
export const STEP_ACTIONS = ["open", "click", "fill", "press", "wait", "expect"];
/** The ways a step names an element, in the order the plan format prefers them. */
export const LOCATOR_KEYS = ["role", "label", "text", "placeholder", "testid", "css"];

export class PlanError extends Error {}

/** A waypoint's or plan's name: kebab-case, so it can never leave its directory or overwrite another. */
export function isSafeSlug(name) {
  return typeof name === "string" && name.length <= 60 && /^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(name);
}

/** A path under `root`, refusing any that would land outside it. */
export function safeJoin(root, ...parts) {
  const base = resolve(root);
  const target = resolve(base, ...parts);
  if (target !== base && !target.startsWith(base + sep)) throw new PlanError(`${parts.join("/")} would be written outside ${root}`);
  return target;
}

/** Where `open:` goes: a path is relative to the plan's URL; a full address must be http(s). */
export function resolveUrl(base, target) {
  if (/^https?:\/\//i.test(target)) return target;
  if (/^[a-z][a-z0-9+.-]*:/i.test(target)) throw new PlanError(`open: ${target} is neither a path nor an http(s) address`);
  if (!base) throw new PlanError(`open: ${target} is a path, and the plan names no url`);
  return new URL(target, base.endsWith("/") ? base : `${base}/`).toString();
}

/** The first fenced yaml block of a plan document, or undefined. */
export function firstYamlBlock(markdown) {
  const match = /^(`{3,})ya?ml[^\n]*\n([\s\S]*?)^\1\s*$/m.exec(markdown.replace(/\r\n/g, "\n"));
  return match ? match[2] : undefined;
}

function isLocator(value) {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const keys = LOCATOR_KEYS.filter((key) => key in value);
  return keys.length === 1;
}

/** The problems with one step, empty when it is one the replay can follow. */
export function stepProblems(step, where) {
  if (step === null || typeof step !== "object" || Array.isArray(step)) return [`${where}: a step is a map with one action`];
  const actions = Object.keys(step).filter((key) => STEP_ACTIONS.includes(key));
  const unknown = Object.keys(step).filter((key) => !STEP_ACTIONS.includes(key));
  if (unknown.length > 0) return [`${where}: ${unknown.join(", ")} is not a step; the steps are ${STEP_ACTIONS.join(", ")}`];
  if (actions.length !== 1) return [`${where}: a step has exactly one action`];
  const [action] = actions;
  const value = step[action];
  switch (action) {
    case "open":
      return typeof value === "string" && value !== "" ? [] : [`${where}: open names a path or an address`];
    case "click":
      return isLocator(value) ? [] : [`${where}: click names one element (${LOCATOR_KEYS.join(", ")})`];
    case "fill":
      return isLocator(value) && typeof value.value === "string" ? [] : [`${where}: fill names one element and a value`];
    case "press":
      return typeof value === "string" || (isLocator(value) && typeof value.key === "string") ? [] : [`${where}: press names a key, or an element and a key`];
    case "wait":
    case "expect":
      return isLocator(value) || (value && typeof value === "object" && (typeof value.text === "string" || typeof value.url === "string"))
        ? [] : [`${where}: ${action} names an element, { text } or { url }`];
    default:
      return [`${where}: ${action} is not a step`];
  }
}

/**
 * The plan in a verification-plan document: a journey, the not-applicable stub, or a PlanError
 * naming every problem. Reading the YAML is the caller's (`parse`), so this stays pure.
 */
export function readPlan(markdown, parse) {
  const block = firstYamlBlock(markdown);
  if (block === undefined) throw new PlanError("the plan has no fenced yaml block");
  let plan;
  try {
    plan = parse(block);
  } catch (error) {
    throw new PlanError(`the plan's yaml does not parse: ${error.message}`);
  }
  if (plan === null || typeof plan !== "object") throw new PlanError("the plan's yaml block is not a map");
  if (plan.status === "not-applicable") return { status: "not-applicable", reason: String(plan.reason ?? "") };

  const problems = [];
  if (plan.url !== undefined && !/^https?:\/\//i.test(String(plan.url))) problems.push("url must be an http(s) address");
  if (plan.viewport !== undefined && !/^\d{3,4}x\d{3,4}$/.test(String(plan.viewport))) problems.push("viewport is WIDTHxHEIGHT, e.g. 1280x800");
  if (!Array.isArray(plan.journey) || plan.journey.length === 0) problems.push("journey lists at least one waypoint");
  const seen = new Set();
  for (const [index, waypoint] of (Array.isArray(plan.journey) ? plan.journey : []).entries()) {
    const where = `journey[${index}]`;
    if (!isSafeSlug(waypoint?.capture)) problems.push(`${where}: capture is kebab-case, at most 60 characters`);
    else if (seen.has(waypoint.capture)) problems.push(`${where}: capture ${waypoint.capture} is used twice`);
    else seen.add(waypoint.capture);
    if (!Array.isArray(waypoint?.steps) || waypoint.steps.length === 0) problems.push(`${where}: steps lists at least one step`);
    for (const [n, step] of (Array.isArray(waypoint?.steps) ? waypoint.steps : []).entries()) problems.push(...stepProblems(step, `${where}.steps[${n}]`));
  }
  if (problems.length > 0) throw new PlanError(problems.join("; "));
  const [width, height] = String(plan.viewport ?? "1280x800").split("x").map(Number);
  return { status: "journey", url: plan.url === undefined ? undefined : String(plan.url), viewport: { width, height }, journey: plan.journey };
}

/** A plan's directory name, from its change: `openspec/changes/<id>/verification-plan.md`. */
export function planSlug(path) {
  const id = basename(dirname(path)).toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 60);
  return isSafeSlug(id) ? id : "plan";
}

function locate(page, spec) {
  let locator;
  if (spec.role !== undefined) locator = page.getByRole(spec.role, spec.name === undefined ? {} : { name: spec.name });
  else if (spec.label !== undefined) locator = page.getByLabel(spec.label);
  else if (spec.text !== undefined) locator = page.getByText(spec.text);
  else if (spec.placeholder !== undefined) locator = page.getByPlaceholder(spec.placeholder);
  else if (spec.testid !== undefined) locator = page.getByTestId(spec.testid);
  else locator = page.locator(spec.css);
  return typeof spec.nth === "number" ? locator.nth(spec.nth) : locator.first();
}

async function runStep(page, step, baseUrl, timeout) {
  if (step.open !== undefined) return page.goto(resolveUrl(baseUrl, step.open), { timeout });
  if (step.click !== undefined) return locate(page, step.click).click({ timeout });
  if (step.fill !== undefined) return locate(page, step.fill).fill(step.fill.value, { timeout });
  if (step.press !== undefined) {
    return typeof step.press === "string" ? page.keyboard.press(step.press) : locate(page, step.press).press(step.press.key, { timeout });
  }
  const target = step.wait ?? step.expect;
  const limit = step.expect !== undefined ? Math.min(timeout, 5000) : timeout;
  if (typeof target.url === "string") return page.waitForURL((url) => url.toString().includes(target.url), { timeout: limit });
  const locator = typeof target.text === "string" && Object.keys(target).length === 1 ? page.getByText(target.text).first() : locate(page, target);
  return locator.waitFor({ state: "visible", timeout: limit });
}

/** The repository's own sign-in steps, with `{account}` filled, or none. */
export function signInSteps(signIn, account) {
  if (!signIn || !Array.isArray(signIn.steps)) return [];
  const chosen = account ?? (Array.isArray(signIn.accounts) ? signIn.accounts[0] : undefined) ?? "";
  return JSON.parse(JSON.stringify(signIn.steps).replaceAll("{account}", String(chosen).replace(/["\\]/g, "")));
}

async function main(argv) {
  const [outDir, ...plans] = argv;
  if (!outDir || plans.length === 0) {
    console.error("usage: capture.mjs <out dir> <plan.md> [<plan.md> ...]");
    return 2;
  }
  const { parse } = await import("yaml");
  const { chromium } = await import("playwright");
  const timeout = Number(process.env.EVIDENCE_TIMEOUT_MS ?? 15000);
  const signIn = process.env.EVIDENCE_SIGN_IN ? parse(await readFile(process.env.EVIDENCE_SIGN_IN, "utf8")) : undefined;
  const manifest = [];
  let failed = false;
  const browser = await chromium.launch();
  try {
    for (const path of plans) {
      const slug = planSlug(path);
      const entry = { plan: path, slug, status: "", shots: [], error: "" };
      manifest.push(entry);
      try {
        const plan = readPlan(await readFile(path, "utf8"), parse);
        if (plan.status === "not-applicable") {
          entry.status = "not-applicable";
          entry.error = plan.reason;
          continue;
        }
        const baseUrl = process.env.EVIDENCE_URL || plan.url;
        const page = await browser.newPage({ viewport: plan.viewport });
        // A plan that starts signed out but names an account in prose signs in first, with the
        // repository's own steps; the plan's first step is then wherever it begins.
        for (const step of signInSteps(signIn)) await runStep(page, step, baseUrl, timeout);
        for (const [index, waypoint] of plan.journey.entries()) {
          for (const step of waypoint.steps) await runStep(page, step, baseUrl, timeout);
          const file = safeJoin(outDir, slug, `${String(index + 1).padStart(2, "0")}-${waypoint.capture}.png`);
          await mkdir(dirname(file), { recursive: true });
          await page.screenshot({ path: file, fullPage: true });
          entry.shots.push({ capture: waypoint.capture, expect: String(waypoint.expect ?? ""), file: relative(outDir, file).split(sep).join("/") });
        }
        entry.status = "captured";
        await page.close();
      } catch (error) {
        failed = true;
        entry.status = "failed";
        entry.error = String(error.message ?? error).split("\n")[0].slice(0, 300);
        console.error(`${path}: ${entry.error}`);
      }
    }
  } finally {
    await browser.close();
  }
  await mkdir(outDir, { recursive: true });
  await writeFile(join(outDir, "manifest.json"), `${JSON.stringify(manifest, null, 2)}\n`);
  for (const entry of manifest) console.log(`${entry.slug}: ${entry.status}${entry.shots.length ? `, ${entry.shots.length} screenshot(s)` : ""}${entry.error ? ` -- ${entry.error}` : ""}`);
  return failed ? 1 : 0;
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  process.exitCode = await main(process.argv.slice(2));
}
