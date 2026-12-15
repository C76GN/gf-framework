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

The v2-to-v3 step initializes the closed `architecture.path_roles` array. The v3-to-v4 step initializes only `architecture.source_domains: []`. The v4-to-v5 step initializes only `architecture.documentation_roots: []`; v1 through v3 sources chain through every later step. A legacy v1/v2 source that predeclares `path_roles`, any v1/v2/v3 source that predeclares `source_domains`, or any v1/v2/v3/v4 source that predeclares `documentation_roots` is invalid and must not be preserved with `.get()` defaults. The source-domain migration warns that unmatched scripts default fail-safe to `runtime` and that legacy test-directory or `test_` filename heuristics are no longer authoritative. The documentation migration keeps the stale-reference check disabled until a human declares exact Markdown roots; an empty list is not evidence that project documentation is clean.

The v5-to-v6 step separates package presence from package usage. The v6-to-v7 step leaves module GF rules disabled. Review and remove legacy `gf` dependency targets before retrying a blocked plan. After migration, declare reviewed `gf_api` policies on the relevant source modules. The tool never infers exceptions from current usage.

Project snapshots are generated evidence. Snapshot v11 includes `project.module_api_analysis`. Check both coverage and violations. Module rules default to `strict`. Set `gf_api.mode` to `report` only when the project reviews unresolved references separately. A module with `status: passed_with_unresolved` retains `complete: false` and its evidence. Confirmed violations and coverage errors still block validation. Keep the installed API index in sync with the kit. Generate a fresh snapshot at a new path when the previous file uses an older schema.
