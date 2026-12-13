#!/usr/bin/env node
// Backfill `videoWidth` / `videoHeight` / `videoHasAudio` on media docs that
// have a self-hosted video file. Sanity file assets carry no pixel dimensions
// (image assets do) and say nothing about audio, so the frontend can't reserve
// the right box before `loadedmetadata`, or know whether a sound toggle would
// do anything.
//
// For each published doc with `video.asset`, ffprobe the asset URL (first
// video stream, honouring a 90/270 rotate tag by swapping width/height), and
// decode its first audio stream, if it has one, to tell a real soundtrack from
// a silent track. Patch the three fields only where they're missing or differ.
// Nothing else is touched: no drafts, no other fields, no document creation.
//
// Dry-run by default; pass --apply to write. Requires ffprobe and ffmpeg on
// PATH (or set FFPROBE / FFMPEG to their absolute paths).

import { execFile } from "child_process";
import { promisify } from "util";
import { client } from "./_lib/client.mjs"; // also loads .env at import time

const APPLY = process.argv.includes("--apply");
const FFPROBE = process.env.FFPROBE || "ffprobe";
const FFMPEG = process.env.FFMPEG || "ffmpeg";
const execFileAsync = promisify(execFile);

// Peak level at or under which an audio stream counts as silence: a screen
// recording's empty mic track, or a render exported with a muted track.
const SILENCE_DB = -60;

const query = `*[_type == "media" && defined(video.asset) && !(_id in path("drafts.**"))]{
  _id,
  title,
  "url": video.asset->url,
  videoWidth,
  videoHeight,
  videoHasAudio
} | order(title asc)`;

async function probe(url) {
  const { stdout } = await execFileAsync(
    FFPROBE,
    [
      "-v", "error",
      "-select_streams", "v:0",
      "-show_entries", "stream=width,height:stream_tags=rotate:stream_side_data=rotation",
      "-of", "json",
      url,
    ],
    { timeout: 60_000, maxBuffer: 1024 * 1024 },
  );
  const stream = JSON.parse(stdout).streams?.[0];
  if (!stream?.width || !stream?.height) throw new Error("no video stream with dimensions");

  // Rotation can live in a legacy `rotate` tag or in display-matrix side data
  // (newer ffmpeg reports the latter; sign can be negative). Either way a
  // quarter-turn means the displayed frame is the stored frame transposed.
  const tagRotate = Number(stream.tags?.rotate ?? 0);
  const sideRotate = Number(
    (stream.side_data_list || []).find((s) => s.rotation != null)?.rotation ?? 0,
  );
  const rotate = ((Math.round(tagRotate || sideRotate) % 360) + 360) % 360;
  const swap = rotate === 90 || rotate === 270;
  return {
    width: swap ? stream.height : stream.width,
    height: swap ? stream.width : stream.height,
    rotate,
  };
}

// True when the file has an audio stream whose peak rises above SILENCE_DB.
// Only files with an audio stream are decoded, and only that stream.
async function probeAudio(url) {
  const { stdout } = await execFileAsync(
    FFPROBE,
    ["-v", "error", "-select_streams", "a", "-show_entries", "stream=index", "-of", "json", url],
    { timeout: 60_000, maxBuffer: 1024 * 1024 },
  );
  if (!JSON.parse(stdout).streams?.length) return { hasAudio: false, peak: null };

  const { stderr } = await execFileAsync(
    FFMPEG,
    ["-hide_banner", "-nostats", "-i", url, "-map", "0:a:0", "-af", "volumedetect", "-f", "null", "-"],
    { timeout: 300_000, maxBuffer: 8 * 1024 * 1024 },
  );
  // "-inf" (pure digital silence) parses to NaN, which compares false below.
  const peak = Number(stderr.match(/max_volume:\s*(\S+) dB/)?.[1]);
  return { hasAudio: peak > SILENCE_DB, peak: Number.isFinite(peak) ? peak : -Infinity };
}

const docs = await client.fetch(query);
console.log(`Fetched ${docs.length} published media docs with a video file.\n`);

const rows = [];
const plans = [];
for (const d of docs) {
  const row = {
    id: d._id,
    title: d.title || "(untitled)",
    current: fmt(d.videoWidth, d.videoHeight, d.videoHasAudio),
  };
  if (!d.url) {
    rows.push({ ...row, probed: "-", action: "skip (no asset url)" });
    continue;
  }
  try {
    const { width, height, rotate } = await probe(d.url);
    const { hasAudio, peak } = await probeAudio(d.url);
    row.probed =
      fmt(width, height, hasAudio) +
      (rotate ? ` (rot ${rotate})` : "") +
      (peak != null && !hasAudio ? ` (silent track, peak ${peak} dB)` : "");

    const set = {};
    if (d.videoWidth !== width || d.videoHeight !== height) {
      set.videoWidth = width;
      set.videoHeight = height;
    }
    if (d.videoHasAudio !== hasAudio) set.videoHasAudio = hasAudio;

    if (Object.keys(set).length === 0) {
      rows.push({ ...row, action: "ok (matches)" });
    } else {
      rows.push({ ...row, action: `set ${Object.keys(set).join(", ")}` });
      plans.push({ _id: d._id, set });
    }
  } catch (err) {
    const msg = (err.stderr || err.message || String(err)).trim().split("\n")[0];
    rows.push({ ...row, probed: "-", action: `skip (probe: ${msg})` });
  }
}

printTable(rows);
console.log(`\nTo patch: ${plans.length}   unchanged: ${rows.filter((r) => r.action.startsWith("ok")).length}   skipped: ${rows.filter((r) => r.action.startsWith("skip")).length}`);

if (!APPLY) {
  console.log(`\nDry run. Re-run with --apply to write changes.`);
  process.exit(0);
}

if (plans.length === 0) {
  console.log(`\nNothing to apply.`);
  process.exit(0);
}

console.log(`\nApplying ${plans.length} patches...`);
let done = 0;
let failed = 0;
for (const p of plans) {
  try {
    await client.patch(p._id).set(p.set).commit({ autoGenerateArrayKeys: false });
    done++;
    process.stdout.write(`  ${done}/${plans.length}\r`);
  } catch (err) {
    failed++;
    console.error(`\n  ${p._id} failed: ${err.message}`);
  }
}
console.log(`\nDone. ${done} patched, ${failed} failed.`);

function fmt(w, h, audio) {
  const size = w == null && h == null ? "-" : `${w ?? "?"}x${h ?? "?"}`;
  const sound = audio == null ? "" : audio ? " sound" : " silent";
  return size + sound;
}

function printTable(rows) {
  const cols = [
    ["id", "id"],
    ["title", "title"],
    ["current", "current"],
    ["probed", "probed"],
    ["action", "action"],
  ];
  const widths = cols.map(([k, label]) =>
    Math.max(label.length, ...rows.map((r) => String(r[k]).length)),
  );
  const line = (cells) => cells.map((c, i) => String(c).padEnd(widths[i])).join("  ");
  console.log(line(cols.map(([, label]) => label)));
  console.log(line(widths.map((w) => "-".repeat(w))));
  for (const r of rows) console.log(line(cols.map(([k]) => r[k])));
}
