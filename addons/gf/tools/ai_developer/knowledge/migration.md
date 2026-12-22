# GF Project Contract Migration

Contract migrations change declared project intent and are never inferred from a generated snapshot. The current kit accepts only its current contract schema for normal context and validation.

## Protocol

1. Request `gf_contract_migration_plan`, or run:

   ```powershell
   python <gf-ai-cli> contract-migration-plan --project-root .
   ```

2. Review `plan_sha256`, source and target hashes, every change, the complete candidate, warnings, owner defaults, selected Recipes, acceptance conditions, package policy, and remaining unknowns.
3. Apply only the reviewed plan hash from a human-operated interactive terminal:

   ```powershell
   python <gf-ai-cli> contract-migrate --project-root . --expected-plan-sha256 <plan-sha256>
   ```

4. Validate the migrated contract and regenerate the project snapshot.

The CLI prints the complete candidate and requires the exact phrase `MIGRATE <plan-sha256>`. MCP exposes the read-only plan only. The plan hash binds the tool version, migration id, contract path, canonical source, and canonical target. Application uses compare-and-swap under an exclusive lock and fails if any bound input changes, a linked/reparsed path is encountered, or the reviewed target cannot be reproduced. Unsupported versions, invalid legacy fields, unknown capabilities, missing provider package declarations, invalid owners, and Recipe mismatches block the write. The tool never maintains two live contract formats and never inserts inferred business acceptance conditions.

The v1-to-v2 migration converts each legacy required capability into one owner-bound requirement with `decision_state: pending_review`, `owner: project`, and empty Recipe, acceptance, and notes fields. Snapshot drift remains blocked until a human chooses a valid owner and advertised Recipe, writes project-owned acceptance conditions, and changes the state to `confirmed`.

Kit 11 keeps the optional v6 intent format. Earlier declarations remain project data. Migrations initialize the Markdown roots when needed, preserve optional package ids and carry forward required and forbidden installations. They never add a module graph or source classification.

Project snapshots are generated evidence. They cannot amend project intent. Snapshot v11 drops game source analysis, resource ownership and API adoption reports. Review consumers before upgrading. Missing reports cannot establish compliance. Archive previous outputs separately and generate a new snapshot.
