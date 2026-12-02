---
name: plan-verification
description: Write verification-plan.md beside the change, a journey through the new behaviour as a fenced YAML block that the loop's evidence job replays in a headless browser with no model, or a not-applicable stub. Never runs checks, starts the app or opens a browser. Invoked by the /plan-verification command.
license: MIT
metadata:
  command: "true"
---

# Plan Verification

Write the verification plan for the current change: a journey through the new behaviour, one screenshot per waypoint. The checks (lint, typecheck, test, build) belong to `plan-implement` and `repo-verify`; this skill writes only the plan.

The plan is followed by a machine, not read by one. When the loop's evidence job is on, it starts the app, replays every step below in a headless browser with no model and no secret, and keeps one screenshot per waypoint, linked from the pull request. A step it cannot follow literally is a screenshot of the wrong screen, so write every step to be followed from a freshly started app.

Work on the current HEAD only. Never switch branches, stage, commit, push, open a pull request, start the app, open a browser or take a screenshot. The plan file is the only thing written.

## Where the app's facts come from

How this project's app starts, where it answers, how a person signs in locally and what data a fresh start already has are the repository's facts, not this skill's. Read them from the repository's `AGENTS.md` and the documents it routes to (a development or setup guide, a README), and from the source when those say nothing. When `.github/evidence/sign-in.yml` exists, the replay signs in with it before the journey; otherwise write the local sign-in steps into the first waypoint.

## Step 1: Read the change

1. Resolve the change: the id the caller passed, or the one unarchived change under `openspec/changes/<change-id>/`. Read `proposal.md`, `tasks.md` and `design.md` when present.
2. Read `.opencode/source-roots.json` when it exists and scope the search for user-facing code to its `roots`; otherwise use the repository root.
3. Read `git diff` against the branch base, and the working tree, for what changed.

## Step 2: Decide whether a person can see it

1. **Direct**: the diff changes something a person sees or does: a page, a view, a template, a style, navigation, a route.
2. **Indirect**: the diff changes only a contract (an endpoint, a handler, a query, an exported function) that user-facing code calls. Search the user-facing code for each changed name or path; any reference means a person can see it, through the views that use it.
3. **None**: nothing a person sees reaches the change. Write the stub (Step 3) and stop. Never invent a journey.

Mixed or unknown counts as reachable.

## Step 3: Write the plan

Write `openspec/changes/<change-id>/verification-plan.md`. Prose around the block is for people; the replay reads the first fenced `yaml` block holding a `journey`:

````markdown
# Verification plan: <change-id>

One or two sentences on what the journey proves.

```yaml
url: http://localhost:8080
journey:
  - capture: list-before
    expect: the item list, with no status column
    steps:
      - open: /items
      - wait: { role: heading, name: Items }

  - capture: item-active
    expect: the status reads Active after activating the item
    steps:
      - click: { role: button, name: Activate }
      - wait: { text: Active }
```
````

Keys:

- `url`: where the app answers, from the repository's documents or its source. Relative `open:` paths resolve against it.
- `viewport` (optional): `1280x800` unless the change is about another size.
- `journey`: the waypoints, in order, in one browser tab. Each has a `capture` (kebab-case, unique), an `expect` (what the screenshot shows) and the `steps` that reach it from the previous waypoint.

Each step is a map with exactly one action:

| Step | Does |
|---|---|
| `open: /path` | navigate, relative to `url` or a full address |
| `click: <locator>` | click |
| `fill: { <locator>, value: text }` | replace a field's text |
| `press: Enter` or `press: { <locator>, key: Enter }` | press a key |
| `wait: <locator>` | until the element is visible |
| `wait: { text: Saved }` | until the text is visible |
| `wait: { url: /items/ }` | until the address contains it |
| `expect: <locator>` or `expect: { text: Saved }` | fail the replay unless it is visible now |

A locator names what a person sees: `{ role: button, name: Save }` first, then `{ label: Name }`, `{ text: Save }`, `{ placeholder: Search }`, `{ testid: save }`; `{ css: ".row" }` only when nothing visible names it. Add `nth: 1` when several match. Copy visible text from the source's default-language strings, never from memory.

Rules:

1. The first waypoint starts with `open`. The replay starts from a freshly started app with nothing in the browser; sign in as the repository's documents say.
2. Create through the interface everything the journey needs that a fresh start lacks. Never assume data from a developer's machine.
3. Place waypoints as a pair around the change: the state just before it is exercised and just after.
4. Use the fewest waypoints that prove the behaviour, normally three to six.
5. End each waypoint's steps with a `wait` or `expect` on what its screenshot is meant to show.
6. Only the steps above replay. Network traffic, console output and direct API calls do not; prove those in tests.

When Step 2 concluded **None**, write the stub and stop:

````markdown
# Verification plan: <change-id>

```yaml
status: not-applicable
reason: <why nothing a person sees reaches the change, naming the changed contracts>
```
````

## Step 4: Result

Report one of:

- `PLAN_WRITTEN <change-id>`: a journey was written.
- `STUB_WRITTEN <change-id>`: the `not-applicable` stub was written, with its reason.
- `NOT_WRITTEN`: a hard blocker (no change directory, an unreadable change), with the exact next step.

When the repository's documents do not say how the app starts, where it answers or how a person signs in locally, and you found it in the source, say so in the result: that is a gap in the repository's own documents for a person to fill, not something to record here.
