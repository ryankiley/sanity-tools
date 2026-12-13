// Sends one command to the Sanity Sync plugin's automation inbox and prints the answer.
// Lightroom must be open with the plugin enabled. Commands are listed in
// SanitySync.lrplugin/Inbox.lua.
//
//   node lightroom/send.mjs ping
//   node lightroom/send.mjs pull full
//   node lightroom/send.mjs link Portfolio            # dry run
//   printf 'add\tPortfolio\n/path/to/DSC01234.ARW\t\n' | node lightroom/send.mjs -
//
// SANITY_SYNC_DIR overrides the inbox location (default: Lightroom's app data folder on a Mac).
import fs from "fs";
import os from "os";
import path from "path";

const dir =
  process.env.SANITY_SYNC_DIR ||
  path.join(os.homedir(), "Library/Application Support/Adobe/Lightroom/Sanity Sync");
const args = process.argv.slice(2);
if (args.length === 0) {
  console.error("Usage: node lightroom/send.mjs <action> [args…]   or   … | node lightroom/send.mjs -");
  process.exit(2);
}
const body = args[0] === "-" ? fs.readFileSync(0, "utf8") : args.join("\t") + "\n";
const timeout = Number(process.env.SANITY_SYNC_TIMEOUT || 120) * 1000;

const name = `${Date.now()}-${process.pid}`;
const inbox = path.join(dir, "inbox");
const done = path.join(dir, "outbox", `${name}.done`);
if (!fs.existsSync(inbox)) {
  console.error(`No inbox at ${inbox}. Is Lightroom open with Sanity Sync enabled?`);
  process.exit(1);
}
fs.writeFileSync(path.join(inbox, `${name}.tmp`), body);
fs.renameSync(path.join(inbox, `${name}.tmp`), path.join(inbox, `${name}.cmd`));

const started = Date.now();
while (Date.now() - started < timeout) {
  if (fs.existsSync(done)) {
    const answer = fs.readFileSync(done, "utf8");
    fs.rmSync(done);
    process.stdout.write(answer);
    process.exit(answer.startsWith("ok") ? 0 : 1);
  }
  await new Promise((r) => setTimeout(r, 300));
}
fs.rmSync(path.join(inbox, `${name}.cmd`), { force: true });
console.error(`No answer in ${timeout / 1000} s. Is Lightroom open with Sanity Sync enabled?`);
process.exit(1);
