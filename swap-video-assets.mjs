/**
 * Swap a media document's uploaded video for a re-encoded file.
 *
 *   node swap-video-assets.mjs plan.json          # dry run: shows what would change
 *   node swap-video-assets.mjs plan.json --apply  # upload + patch
 *
 * plan.json is an array of { id, title, file } — the PUBLISHED document id,
 * a label, and the local path of the new mp4. For each entry the script
 * uploads the file as a new file asset, then points `video.asset._ref` at it
 * on the published document AND on its draft if one exists (otherwise a
 * later publish of that draft would silently restore the old file). The old
 * asset document is left in place — Studio's unused-asset view can delete
 * it once production has been checked — and its id is printed.
 *
 * Uses the CLI session token via _lib/client.mjs (the MCP patch tool only
 * writes drafts; see the wiki's sanity-writes-need-cli-token-not-env).
 */
import { readFileSync, statSync } from "fs";
import { basename } from "path";
import { client } from "./_lib/client.mjs";

const [planPath, flag] = process.argv.slice(2);
if (!planPath) {
  console.error("usage: node swap-video-assets.mjs plan.json [--apply]");
  process.exit(1);
}
const apply = flag === "--apply";
const plan = JSON.parse(readFileSync(planPath, "utf8"));

for (const { id, title, file } of plan) {
  const [pub, draft] = await Promise.all([
    client.getDocument(id),
    client.getDocument(`drafts.${id}`),
  ]);
  if (!pub) {
    console.log(`✗ ${title}: no published document ${id}`);
    continue;
  }
  const oldRef = pub.video?.asset?._ref ?? null;
  const mb = (statSync(file).size / 1048576).toFixed(1);
  console.log(
    `${apply ? "→" : "·"} ${title} (${id})\n    old asset ${oldRef}\n    new file  ${basename(file)} ${mb} MB${draft ? "\n    draft exists: will patch too" : ""}`
  );
  if (!apply) continue;

  const asset = await client.assets.upload("file", readFileSync(file), {
    filename: basename(file),
    contentType: "video/mp4",
  });
  const tx = client.transaction().patch(id, (p) => p.set({ "video.asset._ref": asset._id }));
  if (draft) tx.patch(`drafts.${id}`, (p) => p.set({ "video.asset._ref": asset._id }));
  await tx.commit();
  console.log(`    uploaded ${asset._id} (${(asset.size / 1048576).toFixed(1)} MB) and patched${draft ? " published + draft" : ""}`);
}
console.log(apply ? "\nDone. Old assets listed above are now unreferenced." : "\nDry run only. Re-run with --apply to write.");
