# Steam Workshop upload

`.github/workflows/workshop.yml` packs the addon (`addon.json` and `lua/`, the same files as the release zip) into a
`.gma` with [fastgmad](https://github.com/WilliamVenner/fastgmad) and uploads it with Valve's SteamCMD.

- **Every published GitHub release** updates the Workshop item. The release notes become the Workshop change note.
- **Actions > Workshop upload > Run workflow** re-uploads `main` by hand, with an optional change note.
- Plain pushes do not upload, so README and test commits do not send update notices to subscribers.
- Until the item exists (step 2 below), a release skips the upload with a notice instead of failing.

## One-time setup

1. **Save a Steam login as repository secrets.** On your own PC, in the repository folder, with the
   [GitHub CLI](https://cli.github.com/) signed in:

   ```powershell
   powershell -ExecutionPolicy Bypass -File tools/workshop_login.ps1 -SteamUser <your steam account name>
   ```

   It starts SteamCMD in a temporary folder; you type your password and Steam Guard code into SteamCMD. It then
   stores `STEAM_USERNAME` and `STEAM_VDF` (SteamCMD's saved login) as secrets and deletes the folder. Use the
   account that should own the Workshop item, and one that owns Garry's Mod.
   `-SteamUser` is the name you type to sign in, not your profile name (Steam > your name > Account details shows
   it as "<name>'s account"). If it says no login was saved, it lists what SteamCMD wrote and the usual causes.
2. **Create the Workshop item once:** Actions > Workshop upload > Run workflow, tick **create**, pick the
   visibility. The run uploads with the title, `docs/workshop_description.txt` and the animated
   `docs/images/workshop_icon.gif` (keep it under 1 MB, Steam's preview limit), then commits the new item's ID to `.github/workshop_id`. From then on every run updates that item.
3. Set its tags once: `python tools/workshop_tags.py` (see Tags below).
4. If the new item shows as hidden, accept the
   [Workshop legal agreement](https://steamcommunity.com/sharedfiles/workshoplegalagreement) once on that account.

## Later

- **"Steam login failed":** the saved login expired or was signed out. Run `tools/workshop_login.ps1` again.
- **Title, description and preview** come from `docs/workshop_title.txt`, `docs/workshop_description.txt` and
  `docs/images/workshop_icon.gif` on every upload: edit those files, not the Workshop page (page edits are
  overwritten). Workshop search matches title words far more than the description, so keep the words people search
  for (suspension, tool, tank, car, vehicle) in the title.
- **Tags:** SteamCMD cannot set them, so a new item starts untagged and missing from the Workshop's addon filters
  (gmpublish will not touch an untagged item either). Once, with Steam open and signed in as the owner, run
  `python tools/workshop_tags.py`: it sets `Addon`, the `addon.json` type and tags through the Steam API that ships with
  Garry's Mod, and nothing else. Every upload checks the tags afterwards and warns if they are gone.
- **Gallery:** SteamCMD can only send the one preview, so add screenshots and a short YouTube clip by hand on the
  Workshop page (Owner controls > Add/edit images & videos). The description already embeds the README GIFs from
  GitHub, so keep their file names.
- **Moving to another existing item:** put its ID in `.github/workshop_id`.
- The Steam login is only written into the runner's SteamCMD for the upload and deleted at the end of the job.
  Anyone who can push to this repository or edit its workflows can use these secrets, so keep write access tight.
