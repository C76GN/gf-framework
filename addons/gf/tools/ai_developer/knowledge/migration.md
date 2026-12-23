# GF Project Contract Migration

Contract migrations change declared project intent and are never inferred from a generated snapshot. The current kit accepts only its current contract schema for normal context and validation.

## Protocol

1. Preserve the original intent and snapshot. Make a separate copy at `.gf/intent-review.json`. Follow the policy review below before applying anything. For a read-only plan, pass `contract` set to `.gf/intent-review.json` to `gf_contract_migration_plan` or run the CLI on the same copy.

   ```powershell
   python <gf-ai-cli> contract-migration-plan --project-root . --contract .gf/intent-review.json
   ```

2. Review `plan_sha256`, source and target hashes, every change, the complete candidate, warnings, owner defaults, selected Recipes, acceptance conditions, package policy, and remaining unknowns.
3. Apply only the reviewed plan hash from a human-operated interactive terminal:

   ```powershell
   python <gf-ai-cli> contract-migrate --project-root . --contract .gf/intent-review.json --expected-plan-sha256 <plan-sha256>
   ```

4. Validate the migrated copy, inspect context and write a new v12 snapshot. Keep the legacy snapshot at its original path or archive it separately. Use a fresh output path if the example path is occupied. Switch consumers only after these checks.

   ```powershell
   python <gf-ai-cli> validate --project-root . --contract .gf/intent-review.json
   python <gf-ai-cli> context --project-root . --contract .gf/intent-review.json
   python <gf-ai-cli> snapshot --project-root . --contract .gf/intent-review.json --output .gf/ai/snapshot-v12.json
   ```

The CLI prints the complete candidate and requires the exact phrase `MIGRATE <plan-sha256>`. MCP exposes the read-only plan only. The plan hash binds the tool version, migration id, contract path, canonical source, and canonical target. Application uses compare-and-swap under an exclusive lock and fails if any bound input changes, a linked/reparsed path is encountered, or the reviewed target cannot be reproduced. Unsupported versions, invalid legacy fields, unknown capabilities, missing provider package declarations, invalid owners, and Recipe mismatches block the write. The tool never maintains two live contract formats and never inserts inferred business acceptance conditions.

The v1-to-v2 migration converts each legacy required capability into one owner-bound requirement with `decision_state: pending_review`, `owner: project`, and empty Recipe, acceptance, and notes fields. Snapshot drift remains blocked until a human chooses a valid owner and advertised Recipe, writes project-owned acceptance conditions, and changes the state to `confirmed`.

## Project policies

Kit 12 reads intent v8 and produces snapshot v12. Intent v7 and snapshot v11 identify incompatible experimental formats. Keep older tools pinned until each project has migrated its checks.

1. Preserve the original intent and generated evidence. Run the plan on a copy with `--contract .gf/intent-review.json`. The same path is required for review, apply and validation.
2. For v1 through v6, any occurrence of `framework.package_usage`, `architecture.modules`, `architecture.path_roles`, `architecture.owned_resources` or `architecture.source_domains` blocks migration with `retired_project_policy`. The plan names each field. No plan hash authorizes discarding those declarations. Deal with even empty fields explicitly.
3. Review downstream consumers. Move rules that still matter into project checks. If ownership is required, exercise both a covered resource and a deliberately unowned one. A missing report never establishes coverage.
4. Remove the retired fields only from the reviewed copy. Keep its original schema version and run the plan again. Intent v8 has no `framework.optional_packages` field. Archive optional selections separately. For v1 through v5, empty the required list only in a reviewed copy. Later contracts must omit the field. A pending selection blocks planning and has no applicable hash. Only required and forbidden installations carry forward. Review the candidate and approve the same path and digest. Switch consumers only after verification. Experimental intent v7 requires manual review.

Project snapshots are generated evidence. They cannot amend project intent. Snapshot v12 drops game source analysis, resource ownership and API adoption reports. Archive previous outputs separately and generate a new snapshot.
