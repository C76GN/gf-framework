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

The contract argument is a project-relative host file path such as `.gf/intent[pc].json`. Exit 2 responses carry an `error_code` for diagnosis. Kit forwards only known error categories and rejects the result. Resolve `preload` and scene or resource `ext_resource` paths from the referring file. Runtime loads resolve from the project root. An explicit `res://` always starts at that root. Normalize dot segments within the project and record both the decoded literal and normalized target in the evidence.

Use the JSON integer `6` for `schema_version`. Ownership keys use Unicode 17.0.0 NFC followed by full case folding. The CLI embeds the Kit table at build time. The standalone executable needs no data files.

Only a complete literal first argument, optionally grouped and followed by a comma, establishes a direct load. Runtime loaders accept StringName and string literals. Raw strings keep their backslashes. `preload` accepts ordinary and raw strings. Its target must be fixed at compile time. Names and composed expressions such as `preload(DIR + "file.gd")` remain unresolved because this scanner does no constant evaluation. Each nested directory lookup retains its own scan-root evidence. Fixed arguments outside the supported subset, including literal concatenation, report a file and line with `module_dependency_analysis_incomplete`. The CLI and `validate` exit 1. Check `snapshot.drift` and `complete` in `context`. A path fragment in a dynamic expression may appear among advisory strings. It cannot grant permission or prove the final target. `complete` describes scan coverage.

Method declarations and calls on business objects such as `store.load()` are separate from built-in loads. Scan-root evidence survives inlining a local helper when it passes a positional parameter directly into a directory API. The scanner follows unchanged arguments through named calls within the same class, including `self`. It does not infer arbitrary receivers, aliases or cross-file calls. A directory string passed solely to a display function is insufficient evidence. Known `user://` loads and directory accesses are outside the project graph. Project paths in the same script are still checked.

## Scope and limits

* The aggregate validates the entire v6 contract. The CLI reads its module, adapter, path role and owned resource subset. It understands GDScript class names, recognized literal loads, text scene/resource external references and shader includes. It cannot prove the targets of arbitrary expressions or enforce private APIs.
* Generated roots act as targets. Project ownership, adapter evidence, scan-root policy, ambiguous classes and omitted samples remain visible. The v6 scan limits are 20,000 files, 128 MiB total, 2 MiB per file and 12 examples per edge.
* Use a stable checkout. The first pass indexes classes and stores per-file digests. The second verifies the bytes it analyzes and collects evidence. Both release each file's contents and tokens before reading the next file. The final check verifies the contract and filesystem identities. Concurrent edits can invalidate the operation. A result describes the observed inputs, without providing a filesystem transaction.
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

On Windows use `gf-analyzer.exe`. `package.py` creates a fresh `distribution` directory with the host binary, notices and `SHA256SUMS`. Set `CARGO_TARGET_DIR` consistently for custom builds. The test suite launches the binary with an empty PATH, compares the aggregate against the v6 reference and exercises corrupted, stale, mismatched and missing responses. Run `python -B tests/path_cases.py /path/to/godot` to check the paths and return values with a real engine on the selected host. The Godot smoke test and Kit integration read the same `tests/gf_core/tools/project_bootstrap/fixtures/v6_module_ownership.json` cases.

### Windows memory and time comparison

Build both revisions in release mode with the same toolchain. Keep both binaries outside the game. Use a stable project with no blocking findings. The optional `--kit10` argument points to the original `addons/gf/tools/ai_developer` directory.

```powershell
python -B tests/benchmark_windows.py --before C:\checks\before.exe --after C:\checks\after.exe --project C:\games\sample --kit10 C:\baseline\addons\gf\tools\ai_developer
```

The driver runs each tool in three fresh processes per input, rotates the order and compares complete native reports. It records median Windows peak working set and elapsed wall time including startup for 4, 64 and 120 one-MiB shaders and one real project. The Kit 10 comparison calls the original module scan directly. The shader padding is a line comment. Token-dense scripts and large symbol indexes have different memory costs.
