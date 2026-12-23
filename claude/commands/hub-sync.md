---
description: Mirror the portal's saved tab groups into the Link hub, and pull hub-only links back
---

Sync the portal's saved tab groups with the Link hub artifact. The portal leads.

1. Run `island-portal-hub slug` for the artifact's id. If it fails, show its message and stop.
2. Dump both collections of that artifact to files: call the artifact tool `db_list` twice,
   for `areas` and for `links`, each with `as_file: true` and `limit: 1000`. If you have no
   such tool, or a result carries a `nextCursor`, say so and stop.
3. Run `island-portal-hub plan <areas file> <links file>`. It pulls links that exist only in
   the hub into the portal's groups, then prints a summary line and one line per call to make.
4. Make those calls in the order printed, one at a time, 2 seconds apart:
   - `db_write_files  files = <file>`: pass the file's JSON array as `files`.
   - `db_write        ops   = <file>`: pass the file's JSON array as `ops`.
   Copy each array exactly. If a call is refused because a document changed, start again at
   step 2. Write or remove nothing that the plan does not list.
5. Answer with the summary line, and add only what failed.
