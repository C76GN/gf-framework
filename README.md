# GF Framework

English | [简体中文](README.zh.md)

[![CI](https://github.com/C76GN/gf-framework/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/C76GN/gf-framework/actions/workflows/ci.yml)
[![Docs](https://readthedocs.org/projects/gf-framework/badge/?version=latest)](https://gf-framework.readthedocs.io/)
[![Latest release](https://img.shields.io/github/v/release/C76GN/gf-framework?display_name=tag&sort=semver)](https://github.com/C76GN/gf-framework/releases/latest)
[![GitHub stars](https://img.shields.io/github/stars/C76GN/gf-framework?style=flat&logo=github)](https://github.com/C76GN/gf-framework)
[![License](https://img.shields.io/github/license/C76GN/gf-framework)](LICENSE.md)
[![Godot 4.7+](https://img.shields.io/badge/Godot-4.7%2B-478CBF?logo=godotengine&logoColor=white)](https://godotengine.org/)
[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/C76GN/gf-framework)

GF Framework is a lightweight game architecture framework for Godot 4. It separates data, logic, presentation, runtime services, and pure algorithm helpers so larger projects can keep predictable lifecycles, clear dependency boundaries, and testable gameplay code.

## Documentation

- Official docs: [Read the Docs](https://gf-framework.readthedocs.io/)
- Chinese docs source: [`docs/zh`](docs/zh)
- Generated API Reference source: [`docs/api_catalog`](docs/api_catalog)
- Changelog: [`docs/zh/changelog.md`](docs/zh/changelog.md)
- Contribution workflow: [`CONTRIBUTING.md`](CONTRIBUTING.md)

The legacy GitHub Wiki keeps only entry links. Read the Docs is the single official documentation source.

## Requirements

- Godot 4.7 or newer.
- GUT, only when running the repository test suite.
- Python dependencies from [`docs/requirements.txt`](docs/requirements.txt), only when building the documentation locally.
- Python 3.10 or newer, only when using the optional GF AI Developer Kit project tooling.

## Installation

Choose a version from [GitHub Releases](https://github.com/C76GN/gf-framework/releases). For a new project, import `gf-starter-<version>.zip` into an empty folder with the Godot Project Manager. It starts with a blank scene and includes a separate counter example. [GF Starter guide](docs/zh/editor/tools/project-bootstrap.md)

For an existing project, extract the selected plugin ZIP beside `project.godot`, then enable `GF Framework` in `Project > Project Settings > Plugins`.

| Project | Package |
| --- | --- |
| Windows x64 with native acceleration | `gf-framework-windows-x86_64-<version>.zip` includes the complete framework and prebuilt DLL |
| Linux x86_64 (glibc 2.34+), Android arm64-v8a/x86_64 (API 24+) or iOS arm64 (15+) with native acceleration | Install `gf-framework-<version>.zip` and the same-version `gf-native-multiplatform-<version>.zip` |
| Portable GDScript | `gf-framework-<version>.zip` or the official Godot Asset Store/Asset Library package |
| Same GF version already installed in a Windows x64 project | `gf-native-windows-x86_64-<version>.zip` adds only `addons/gf_native` |
| Tile flip or signal distortion for UI transitions | Add `gf-ui-motion-assets-<version>.zip` for editable Godot materials in `addons/gf_ui_motion_assets`. [Material guide](docs/zh/extensions/action-queue/ui-motion.md) |

For Godot 4.7.2 on an Apple Silicon iOS simulator, select the matching simulator export template. [Simulator setup](native/gf_native/README.md#rebuild-the-godot-472-simulator-template)

For integer row selection, enable Data Batch in `GF Workspace > GF Extensions`. Existing GDScript calls select the available backend automatically. Both game developers and players can use the prebuilt library without installing Rust. When upgrading a native installation, replace both `addons/gf` and `addons/gf_native` with matching versions.

Godot does not automatically enable editor plugins after files are copied into `addons`. This is expected: plugin enablement belongs to the target project's `project.godot`, and the user must opt in before editor plugin code runs.

To upgrade, close Godot, commit or back up the project, and replace the whole `addons/gf` directory with the one from a single newer release. Do not overlay files from different GF versions. Projects that used the GF 10 modular installer should follow the [GF 10 modular-install migration guide](docs/zh/overview/quickstart/package-manager-migration.md) before moving to GF 11.

When enabled, the plugin registers the `Gf` AutoLoad automatically:

```text
Gf -> res://addons/gf/kernel/core/gf.gd
```

The plugin also opens the standalone `GF Workspace`. A new project starts with only the GF kernel and standard library active; bundled optional extensions remain disabled until the project explicitly enables them. Use the `GF Extensions` page to inspect extension manifests, enable or disable GF extensions, auto-run enabled extension installers, exclude disabled extension folders from exported builds, and make disabled-extension references fail export checks when needed.

Bundled GF extensions are atomic: they depend only on the GF kernel/standard surface and do not declare, probe, or load other bundled extensions. Project code or standalone Godot plugins outside `addons/gf` own cross-extension composition. Unused extensions can be disabled, excluded from export, or removed after project scripts, scenes, resources, and preloads no longer reference them.

## Quick Start

For a complete first task, follow [Count, save, load, and exit](docs/zh/overview/quickstart/counter-save-exit.md). It uses native controls and local state; add Model/System roles when the project needs separate state or shared rules. [Minimal startup and Installer](docs/zh/overview/quickstart/minimal-installer.md) explains their lifetime and composition.

The registration example below assumes project-defined `PlayerModel` and `BattleSystem` classes. These names are examples, not built-in GF types.

```gdscript
extends Node


func _ready() -> void:
	if not await Gf.register_model(PlayerModel.new()):
		push_error("PlayerModel registration failed.")
		return
	if not await Gf.register_utility(GFStorageUtility.new()):
		push_error("GFStorageUtility registration failed.")
		return
	if not await Gf.register_system(BattleSystem.new()):
		push_error("BattleSystem registration failed.")
		return

	if not await Gf.init():
		push_error("GF initialization failed.")
		return

	var player_model := Gf.get_model(PlayerModel) as PlayerModel
	var battle_system := Gf.get_system(BattleSystem) as BattleSystem
	if player_model == null or battle_system == null:
		push_error("GF module lookup failed.")
		return
	battle_system.start_encounter(player_model)
```

For larger projects, prefer a project installer:

```gdscript
class_name GameInstaller
extends GFInstaller


func install(architecture: GFArchitecture, scope: GFAsyncScope) -> void:
	var model_registered: bool = await architecture.register_model_instance(PlayerModel.new())
	if scope.is_cancel_requested():
		return
	if not model_registered:
		architecture.fail_initialization("PlayerModel registration failed.")
		return

	var utility_registered: bool = await architecture.register_utility_instance(GFStorageUtility.new())
	if scope.is_cancel_requested():
		return
	if not utility_registered:
		architecture.fail_initialization("GFStorageUtility registration failed.")
		return

	var system_registered: bool = await architecture.register_system_instance(BattleSystem.new())
	if scope.is_cancel_requested():
		return
	if not system_registered:
		architecture.fail_initialization("BattleSystem registration failed.")
		return
```

Add the installer path to `Project Settings > gf/project/installers`, then call `Gf.init()` with `await` and stop the boot flow if it returns `false`. The installer supplies registrations during initialization; it does not replace the initialization call or its result check.

To remove GF, follow the [safe uninstall and recovery order](docs/zh/overview/quickstart/uninstall.md); disable the plugin before deleting `addons/gf`.

## Core Concepts

- `GFModel`: data and state, including snapshot or save/restore entry points such as `to_dict()` and `from_dict()`.
- `GFSystem`: gameplay logic, rules, events, commands, queries, and frame updates.
- `GFController`: Godot `Node` bridge for scenes, UI, input, presentation, and local contexts.
- `GFUtility`: lifecycle-managed runtime services such as storage, resource loading, settings, time, audio, UI stacks, logging, diagnostics, input, jobs, object pools, and scene workflows.
- `standard/foundation`: pure algorithms, values, formatting, validation, formulas, tags, blackboards, graphs, grids, pathfinding, spatial helpers, and data conversion. It does not participate in `GFArchitecture` lifecycle registration.

## Layers And Extensions

GF source is organized around stable ownership boundaries:

- `addons/gf/kernel`: runtime kernel, base contracts, architecture container, binding, events, commands, queries, factories, AutoLoad entry, extension infrastructure, and core editor integration.
- `addons/gf/standard`: stable standard library, including foundation, input, utilities, state machines, command history, sequence helpers, and common support primitives.
- `addons/gf/extensions`: optional atomic GF extensions shipped with the framework, such as capability, interaction, feedback, camera, dialogue, action queue, combat, asset metadata, save, flow, network, turn-based flow, behavior tree, decision scoring, physics helpers, and domain models.

The kernel does not hard reference the standard library or optional extensions. The standard library depends only on the kernel and must not probe optional extensions through extension IDs, paths, dynamic loading, or extension class names. Bundled GF extensions are kept independent of each other; extensions that need to appear in standard diagnostics or tools contribute through generic registration APIs, and cross-extension orchestration stays in project code or standalone plugins.

## Editor Tools

GF includes core editor support for extension management, typed GF/config accessor generation, project constants, script templates, inspectors, docks, export helpers, and Node3D/Mesh/MeshLibrary thumbnail rendering. The standard library contributes Pattern2D editing. Optional extensions contribute their own editor tools, such as SaveGraph diagnostics, only when enabled.

Extension-specific editor tools are declared by `editor/gf_tool_contribution.json` and loaded only when the extension is enabled. Runtime identity and dependencies, plus workspace page order and short labels, remain in `gf_extension.json`. See the [workspace contribution guide](docs/zh/editor/workspace.md).

## AI-Assisted Project Development

The optional GF AI Developer Kit provides a strict project intent contract, an observed-state snapshot, a version-bound GF capability/API catalog, managed agent instructions, and an approval-gated framework feedback workflow. It keeps project business rules and platform SDK adapters outside GF and does not add any dependency to the game runtime or exported build.

See the [AI Developer Kit guide](docs/zh/editor/tools/ai-developer.md). A matching standalone `gf-ai-developer-kit-<version>.zip` is published with each release for supported agent hosts.

## Testing

The test suite uses GUT through the maintenance runner, which imports a clean project first and validates the Godot log and whole-suite pass summary:

```powershell
python tools\gf_maintenance.py check --check gut --failed-only
```

Maintenance checks live under [`tests/gf_core/maintenance`](tests/gf_core/maintenance). They cover API comments, layer boundaries, removed public classes, generated docs consistency, Read the Docs structure, and legacy Wiki entry policy.

## Documentation Build

```powershell
python -m pip install -r docs\requirements.txt
python tools\generate_api_reference.py --check
python tools\check_docs_quality.py --strict
python -m mkdocs serve
python -m mkdocs build --strict
```

`generate_api_reference.py --check` verifies the XML catalog, generated Markdown pages, and class/member coverage for the API Reference.

## License

Apache License 2.0. See [`LICENSE.md`](LICENSE.md).
