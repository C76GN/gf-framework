# GF Framework Context

This glossary describes GF concepts. The [architecture decision records](docs/adr/index.md) explain the choices behind them.

## Product tracks

### Runtime Track

The code required while a game is running or exported. It owns framework lifecycle, composition, stable runtime mechanisms, standard runtime capabilities, and optional runtime extensions. It must not depend on editor, distribution, or repository-maintenance code.

### Authoring Track

The code used while creating and maintaining a game project. It owns the GF editor host, extension configuration, Project Layout, import/build assistance, and other development-time tools. It may depend on the Runtime Track. GF ships both tracks as [one complete addon](docs/adr/0001-runtime-authoring-tracks.md).

### Maintenance Toolchain

Repository-only validation, release, generation, and CI code. It verifies the product tracks but is not shipped as a runtime dependency. A product tool may have a distributable implementation plus a thin repository wrapper; the repository wrapper is not the product.

### GF Testing

An [independently distributed test runner](docs/adr/0008-independent-testing.md) for Godot projects. The Python host evaluates a concrete test plan. The [maintenance toolchain](docs/adr/0003-validation-authority.md) decides which checks GF requires to merge or release.

## Project Layout

### Project Inventory

A frozen observation of project files, directories, relevant Godot metadata, and capture completeness. It identifies what was observed without applying a layout policy.

### Project Dependency Graph

A graph of project resources, scripts, settings, packages, and their evidenced references. Every edge records its source, target, evidence, coverage family, and rewrite capability. Missing or dynamic evidence remains explicit.

### Layout Profile

Project-owned JSON that describes the project's chosen organization rules. It is not a universal GF directory convention.

### Layout Analysis

The findings, coverage, explanations, and reverse indexes produced from one Project Inventory, one Project Dependency Graph, and an optional Layout Profile.

### Operation Plan

An ordered, reviewable graph of proposed project changes with preconditions, evidence, risk, and manual fallbacks. Planning does not imply permission to mutate the project.

## Validation

### Validation Catalog

The shared declarations of checks, dependencies, execution modes, time budgets and suite membership. Some checks also declare inputs for advisory impact analysis.

### Validation Plan

A frozen selection of the required checks, their dependencies and the lanes in which they run.

### Action Evidence

The result and produced artifacts of one validation action, bound to its declared inputs, implementation, toolchain, environment, and authority.

### Validation Report

The closed result obtained by joining a Validation Plan with all required Action Evidence. Full and Release reports must prove their complete action closure.

### Authority

The trust level established by verifying the origin and contents of evidence. A report cannot assign itself that trust level.

## Deferred Runtime interfaces

`GFRuntimeAgentEnvironment`, `GFAsyncKeyedGate`, `GFAsyncGateLease`, `GFAudioBackend`, and `GFHapticBackend` remain part of GF by explicit maintainer decision. This architecture campaign must not remove or redesign them without a new decision.
