# GF module analyzer

`gf-analyzer` 0.1.0 checks direct module dependencies and resource ownership in a Godot project with a v6 intent contract. Run the executable on Windows x64 or Linux x86-64. It reads files and prints one UTF-8 JSON object. It does not launch Godot, import Python, invoke Cargo, download anything, execute project code or write a snapshot.

## Run an installed binary

Use the executable from a trusted build and check its SHA-256 against an independently pinned value. Keep it outside the project. An example on Linux follows.

```sh
/opt/gf/0.1.0/gf-analyzer check-modules --project-root /games/demo --contract .gf/project_contract.json --json
```

`--contract` defaults to `.gf/project_contract.json`. Use a project-relative file, with no link or parent traversal. `--expected-sha256` accepts the lowercase digest of the exact contract bytes, including newlines. `--request-id` is an opaque correlation value. The aggregate supplies both. A digest mismatch is a tool failure.

| Exit | Meaning |
|---|---|
| 0 | No blocking observation. Warnings remain visible. `not_configured` means no modules configured. It carries no assurance of compliance. |
| 1 | A blocking module diagnostic, including a partial scan or conflicting declarations. |
| 2 | No usable report. Reject this response. Examples include an unreadable contract, incompatible schema or changed inputs. |

Protocol 1 echoes `project_root`, `contract_path`, `contract_sha256`, `request_id` and `tool_version`. For exit 0 or 1 it includes `ok`, `status`, `module_dependency_analysis` and `issues`. The `result_sha256` field covers the other fields serialized as compact JSON with sorted keys and UTF-8 characters. This detects transport damage. Trust in the binary comes from the host pin.

## Use from the existing Kit

Install the updated Kit for the selected project. Place a trusted JSON lock outside the inspected project, and forward its absolute path through `GF_ANALYZER_LOCK` to the process that calls `gf_ai_project.py`. Kit 11 requires the host lock for every project inspection, even if no modules are configured. Do not pass a lock from an untrusted checkout.

```json
{
  "project_root": "/games/demo",
  "executable": "/opt/gf/0.1.0/gf-analyzer",
  "sha256": "<trusted lowercase SHA-256 of the executable>",
  "tool_version": "0.1.0",
  "protocol_version": 1
}
```

Use canonical absolute host paths, including the drive letter on Windows. Select one lock per project. Run `validate` and `context` through the normal project checks. The aggregate retains its 0/1 contract and all unrelated checks. An unavailable or invalid analyzer blocks the aggregate and leaves coverage incomplete. Never replace a failed result with a Python scan. The existing Kit still needs Python. Keep the project's own resource gate and file-specific source checks.

Unmigrated projects stay on their pinned Kit 10. Kit 11 only ships the Rust module-scan integration. The previous scanner is a frozen test oracle outside the addon. Project-specific Python callers can still use `gf_ai.dependencies.lex_gdscript`. Roll back by restoring the previous Kit, launcher and host configuration together.

The contract argument is a project-relative host file path such as `.gf/intent[pc].json`. Exit 2 responses carry an `error_code` for diagnosis. Kit forwards only known error categories and rejects the result. Static `preload` paths resolve from the source directory or the explicit `res://` root. Relative strings in ordinary text, dynamic expressions or other objects' methods do not establish such an edge.

## Scope and limits

* The aggregate validates the entire v6 contract. The CLI reads its module, adapter, path role and owned resource subset. It understands GDScript class names, recognized literal loads, text scene/resource external references and shader includes. It cannot prove the targets of arbitrary expressions or enforce private APIs.
* Generated roots act as targets. Project ownership, adapter evidence, scan-root policy, ambiguous classes and omitted samples remain visible. The v6 scan limits are 20,000 files, 128 MiB total, 2 MiB per file and 12 examples per edge.
* Use a stable checkout. The tool checks contract and file identities and re-reads source digests. Concurrent edits can invalidate the operation. A result describes the observed inputs, without providing a filesystem transaction.
* Keep binaries, Cargo directories and lock material out of game exports. The GitHub workflow creates per-host review artifacts only.

## Reproduce from source

Use the pinned Rust toolchain, a C linker for the target and Python 3.13 for integration tests. From `native/gf_analyzer`, use a clean Cargo target directory. Network access is needed only to provision build dependencies.

```sh
cargo fetch --locked
cargo fmt --check
cargo clippy --offline --locked --all-targets -- -D warnings
cargo test --offline --locked
cargo build --release --locked --offline
python package.py
python -B tests/test_kit.py target/distribution/gf-analyzer
```

On Windows use `gf-analyzer.exe`. `package.py` creates a fresh `distribution` directory with the host binary, notices and `SHA256SUMS`. Set `CARGO_TARGET_DIR` consistently for custom builds. The test suite launches the binary with an empty PATH, compares the aggregate against the v6 reference and exercises corrupted, stale, mismatched and missing responses.
