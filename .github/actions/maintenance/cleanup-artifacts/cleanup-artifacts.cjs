// Managed by @software-factory-dev/loop@0.5.1. Source: payload/actions/maintenance/cleanup-artifacts/cleanup-artifacts.cjs. Profile digest: 785a8c606d65. Update with `software-factory update --force`; consumer edits may be overwritten.
//
// Delete the repository's artifacts past their retention window.
//
// Two windows. The general one is short (ARTIFACT_RETENTION_DAYS, 3 by default): an agent's
// output and its safe-output items are read within the run that made them. The usage window is
// long (USAGE_RETENTION_DAYS, the profile's `limits.usageRetentionDays`, 90 by default): each agent
// job's `usage` and `info` artifacts are where cost is read from (feature 006 FR-008), and cost per
// merged change sums every run from refine to merge, so a change that sat in review or soak for
// more than three days lost its early runs' cost to this sweep (FR-173, audit 30/11/2026).
//
// Called from the action through actions/github-script, with its `github`, `context` and `core`.
"use strict";

/** The usage artifacts, with or without the run's artifact prefix: `usage`, `info`, `<prefix>-usage`. */
const USAGE_ARTIFACT = /(^|-)(usage|info)$/;

const days = (value, fallback) => {
  const parsed = Number.parseInt(value, 10);
  return Number.isInteger(parsed) && parsed > 0 ? parsed : fallback;
};

module.exports = async function cleanupArtifacts({ github, context, core, env = process.env, now = Date.now(), pause }) {
  const wait = pause ?? ((ms) => new Promise((resolve) => setTimeout(resolve, ms)));
  const generalDays = days(env.ARTIFACT_RETENTION_DAYS, 3);
  const usageDays = days(env.USAGE_RETENTION_DAYS, 90);
  const cutoff = new Date(now - generalDays * 24 * 60 * 60 * 1000);
  const usageCutoff = new Date(now - usageDays * 24 * 60 * 60 * 1000);
  const isUsage = (artifact) => USAGE_ARTIFACT.test(artifact.name);

  core.info(`Retention: ${generalDays} days (cutoff ${cutoff.toISOString()}); usage artifacts ${usageDays} days (cutoff ${usageCutoff.toISOString()})`);

  const artifacts = await github.paginate(github.rest.actions.listArtifactsForRepo, {
    ...context.repo,
    per_page: 100,
  });

  const expired = artifacts.filter((artifact) => new Date(artifact.created_at) < (isUsage(artifact) ? usageCutoff : cutoff));

  let deleted = 0;
  const failed = [];

  for (const artifact of expired) {
    // GitHub answers a delete with a 5xx now and then. Three tries, because the
    // alternative is a red daily run over one artifact that tomorrow's run would
    // have removed anyway.
    let lastError;
    for (let attempt = 1; attempt <= 3; attempt += 1) {
      try {
        await github.rest.actions.deleteArtifact({
          ...context.repo,
          artifact_id: artifact.id,
        });

        core.info(`Deleted ${artifact.name} (created ${artifact.created_at})`);
        deleted += 1;
        lastError = undefined;
        break;
      } catch (error) {
        lastError = error;
        if (attempt < 3) await wait(attempt * 2000);
      }
    }

    if (lastError) {
      core.warning(`Could not delete ${artifact.name} (${artifact.id}) after 3 tries: ${lastError.message}`);
      failed.push({ name: artifact.name, status: lastError.status });
    }
  }

  await core.summary
    .addHeading("Artifact cleanup", 2)
    .addList([
      `Retention: ${generalDays} days (cutoff ${cutoff.toISOString()})`,
      `Usage artifacts: ${usageDays} days (cutoff ${usageCutoff.toISOString()})`,
      `Deleted: ${deleted}`,
      `Failed to delete: ${failed.length}`,
      `Within retention: ${artifacts.length - expired.length}`,
    ])
    .write();

  // Deleting nothing at all while expired artifacts exist is a permission or
  // configuration problem, and has to be loud. One stubborn artifact among many is
  // the API having a bad minute: tomorrow's run picks it up, and failing here only
  // teaches people to ignore a red cleanup. A 4xx is never transient, so it fails
  // whatever else succeeded.
  const names = failed.map((entry) => entry.name).join(", ");
  const structural = failed.some((entry) => entry.status && entry.status < 500);
  if (failed.length > 0 && (deleted === 0 || structural)) {
    core.setFailed(`${failed.length} artifact(s) could not be deleted: ${names}`);
  } else if (failed.length > 0) {
    core.warning(`${failed.length} artifact(s) survived this run and will be retried tomorrow: ${names}`);
  }
  return { deleted, failed: failed.length };
};
