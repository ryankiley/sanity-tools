# Sanity Sync for Lightroom Classic

A Lightroom Classic plugin that keeps photos in a Lightroom catalog linked to `media` documents in Sanity. Lightroom publishes the image. Sanity is where the words get written, and they come back into Lightroom.

## Who owns what

Each field has one owner, so the two sides never fight over it.

| Field | Written in | What the plugin does |
|---|---|---|
| The image (edits, crop, color) | Lightroom | Publishing uploads it. After an edit, Lightroom lists the photo under "Modified Photos to Re-Publish", and publishing swaps `image.asset` in place. The hotspot and the document ID stay the same. |
| Title, caption, alt text, tags, location | Sanity | A new document starts from Lightroom's title, caption and GPS, if it has them. After that, the plugin pulls Sanity's values into Lightroom and never pushes them back. |
| Shown or hidden, featured, categories | Sanity | New documents start hidden, with the service's category. Taking a photo out of its collection hides the document; putting it back un-hides it. |
| Capture date | Lightroom | Set once, on the new document. |

Pulled values land in Lightroom here:

- **Title and caption:** Lightroom's own fields.
- **Location:** Lightroom's GPS, so the photo appears in the Map module. If the location is later removed in Sanity, the GPS the plugin wrote is removed too. GPS from the camera is never removed.
- **Alt text, tags, site visibility and document ID:** a **Sanity Sync** section of the Metadata panel. Lightroom has its own Alt Text field, but plugins can't write to it.

The plugin pulls while Lightroom is open, every five minutes, and only asks Sanity for documents changed since the last pull. Library > Plug-in Extras > **Pull from Sanity now** pulls everything at once.

Edits made in Sanity never mark a photo for republishing, so a pull doesn't create uploads. Only edits to the image do.

## Install

1. In Lightroom Classic, open File > Plug-in Manager, click **Add**, and choose `lightroom/SanitySync.lrplugin` in this checkout. Lightroom loads it from there, so `git pull` updates it. Press Reload Plug-in, or restart Lightroom, after pulling.
2. Sign in to Sanity once with `npx sanity login`. The plugin uses the same token as the repo's scripts, read from `~/.config/sanity/config.json`. If you don't use the CLI, paste a token with write access into the service settings instead. Lightroom keeps it in its password store, never in the catalog.
3. In the Publish Services panel, click **Set Up…** next to Sanity. The project ID and dataset come from this repo's `.env`, and so does the Studio URL if `SANITY_STUDIO_URL` is set. Choose the export settings you want (for example JPEG, quality 90, long edge 8192 px), then save. Lightroom makes a collection called **Portfolio**.

## Use it

- **Put a photo on the site:** drag it into the Portfolio collection and press Publish. A new document is created hidden. Write its title, alt text and caption in Studio, then un-hide it.
- **Edit a photo that's already up:** edit it in Lightroom, then press Publish. Only the image changes.
- **Take a photo down:** remove it from the collection and press Publish. Its document is hidden. In the service settings, you can choose to delete the document instead.
- **Photos uploaded before the plugin:** Library > Plug-in Extras > **Link photos already on Sanity…** matches Sanity images to catalog photos and marks the matches as published, without uploading anything.
  - A match needs the uploaded file's name to equal the photo's file name (ignoring the extension), and the document's date to equal the capture date, give or take a day.
  - The dialog shows the counts before anything changes.
  - It never guesses: a name that several photos share on that day, virtual copies, or two documents claiming one photo are all left alone.
- **Open in Studio:** right-click a published photo and choose Open in Sanity Studio.

## Automation inbox

When Lightroom is running, scripts can drive the plugin through `lightroom/send.mjs`. Commands are text files that the plugin picks up from `~/Library/Application Support/Adobe/Lightroom/Sanity Sync/inbox`.

```bash
node lightroom/send.mjs ping
node lightroom/send.mjs pull full
node lightroom/send.mjs link Portfolio          # dry run: what would be linked
node lightroom/send.mjs link Portfolio apply
node lightroom/send.mjs status Portfolio        # photos, document IDs, published or modified
node lightroom/send.mjs publish Portfolio
node lightroom/send.mjs selftest                # the plugin's checks, run in Lightroom's own Lua
```

Commands that act on photos take them on later lines, as `path<TAB>uuid`:

```bash
printf 'add\tPortfolio\n/Volumes/Photos/2026/DSC01234.ARW\t\n' | node lightroom/send.mjs -
```

[`Inbox.lua`](SanitySync.lrplugin/Inbox.lua) lists every command, including:

- `flag` and `unflag`, for pick flags and regular collections;
- `mark`, to queue photos for republishing, and `accept`, to take them out of that queue as they are;
- `info`, to show what was pulled;
- `forget`, to clear the plugin's fields.

## The Sanity side

- **Lightroom link:** each linked document gets a read-only `lightroom` object (`photoId`, `fileName`, `removedAt`). It's defined in `studio/schemas/media.ts` and shown in the Metadata group.
- **Document IDs:** documents the plugin creates have IDs like `lr-<photo uuid>`, so a publish that fails partway can be retried without making a duplicate.
- **Drafts:** if a document has a Studio draft open, the image swap and the hide or un-hide are made to the draft too. Publishing the draft later won't bring the old image back.

## Limits

- **Sanity edits don't flow back as uploads.** Change words in Sanity, not Lightroom: the next pull overwrites a title edited in Lightroom.
- **Deleting a document in Studio doesn't unpublish the photo.** If the photo is edited and published again, the document comes back, hidden. Remove the photo from the collection instead.
- **A Lightroom update can queue published photos for republishing.** When Lightroom moves a photo's develop settings to a new Camera Raw version, it marks the photo modified although nothing was edited, and the next publish uploads it again. Check `status` before a publish; `accept` clears the mark for photos you know are unchanged.
- **Replaced images stay in Sanity.** Republishing leaves the old image asset in the dataset; nothing references it any more.
- **One collection per photo.** A photo in two collections of the same service shares one document.
