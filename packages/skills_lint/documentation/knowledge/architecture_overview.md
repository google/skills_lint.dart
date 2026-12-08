# Architecture Overview: Agent Skills Linter (`skills_lint`)

This document provides a high-level architectural overview of the `skills_lint` codebase. It outlines the core architectural boundaries, execution lifecycle, durable design patterns, and rejected architectural anti-patterns.

For code style, Effective Dart conventions, and documentation standards, see the [Style Guide](style_guide.md).

## 🧱 Architectural Boundaries

The system is organized into decoupled layers, separating command-line orchestration, configuration management, pure validation logic, suppression persistence, and output reporting.

### 1. [CLI & Orchestration Layer](../../lib/src/entry_point.dart)
The orchestration layer manages the execution session from invocation to termination.
- **Invocation & Environment Discovery:** Parses command-line inputs in [`cli_options.dart`](../../lib/src/cli_options.dart), discovers target skill directories (resolving workspace defaults when no explicit targets are provided), and manages process exit codes.
- **Session Coordination:** Coordinates validation across multiple targets, manages execution flags (such as fast-fail and output verbosity), and oversees the lifecycle of automated fixes and baseline generation.
- **Reporter Delegation:** Delegates diagnostic formatting and emission to the [Reporter hierarchy](../../lib/src/reporters/) based on the configured output format.

### 2. [Configuration & Resolution Engine](../../lib/src/config_parser.dart)
Responsible for loading, validating, resolving, and serializing user settings across different scopes.
- **Schema & Target Parsing:** Ingests repository configuration from disk or in-memory sources, parsing global rule definitions along with directory-level and skill-level overrides.
- **Configuration Validation:** Reports invalid settings during configuration loading rather than as skill rule findings.
- **Hierarchical Precedence:** [`RuleConfigResolver`](../../lib/src/rule_config_resolver.dart) resolves effective rule sets, parameter values, and ignore-file paths deterministically by layering scopes: CLI overrides take highest precedence, followed by path-specific target configurations, global repository configurations, and built-in defaults.
- **Bidirectional Serialization:** Supports programmatic serialization and deserialization, enabling automated tooling, test harnesses, and migration workflows to generate and transform configuration definitions with round-trip fidelity for every setting the parser accepts. Settings it rejects, such as unknown or custom rule names, are reported as configuration errors and left out.

### 3. [Stateless Validation Engine](../../lib/src/validator.dart)
The core analysis engine responsible for inspecting individual skills.
- **Context Extraction:** Ingests skill directories, parses metadata frontmatter and Markdown content into structured representations, and captures low-level parsing or syntax errors.
- **Rule Dispatch:** Iterates over the active rules for a given skill context and aggregates emitted diagnostic results.
- **Purity & Isolation:** Operates as a pure analysis unit without side effects, remaining entirely decoupled from CLI arguments, terminal I/O, or session orchestration.

### 4. [Rule Subsystem & Extensibility](../../lib/src/rules/)
The extensible framework for authoring and running skill checks.
- **Diagnostic Rules:** Independent rule checkers that validate specific constraints (such as metadata schemas, directory layout, path portability, and naming conventions).
- **Auto-Fix Interface:** Rules that support automated remediation define pure transformation operations. Each takes a `SkillContext` and returns the modified `SKILL.md` content without touching the filesystem.
- **Fix Planning and Writing:** [`SkillFixer`](../../lib/src/skill_fixer.dart) plans the fixes for one skill in memory, keeping a fix only if it lowers the errors, then warnings. [`SkillWriter`](../../lib/src/write/skill_writer.dart) does all `--fix` file I/O: it renames the skill directory, then writes `SKILL.md`, and returns every failure as an `ApplyResult`.
- **Markdown Links:** [`feature/markdown/`](../../lib/src/feature/markdown/) finds the links in Markdown with their source spans. It also writes the new destinations for fixes such as `check-absolute-paths --fix`, escaped so that they read back as the intended path. Rules use it rather than parsing Markdown themselves.
- **Link Classification:** The Markdown layer keeps each destination both as written and as decoded. [`skill_links.dart`](../../lib/src/skill_links.dart) classifies each link once as absolute, relative or external, and rules switch on that type without reading escapes or Windows path forms.

### 5. [Baseline & Write Confinement Subsystem](../../lib/src/write/)
The persistent suppression and confined file-writing subsystem.
- **Structured Suppressions:** [`SkillsIgnoresStorage`](../../lib/src/write/skills_ignores_storage.dart) stores and matches ignored diagnostics using structured identifiers and file paths rather than brittle free-form string matching.
- **Lifecycle Tracking:** Records generated baseline entries when requested and tracks active suppression usage during lint runs to report stale or obsolete entries.
- **Write Confinement:** [`WriteBoundary`](../../lib/src/write/write_boundary.dart) gates every file mutation in [`SkillWriter`](../../lib/src/write/skill_writer.dart), and every ignore-file save in [`SessionIgnores`](../../lib/src/session_ignores.dart).

### 6. [Reporter Subsystem](../../lib/src/reporters/)
The multi-format output streaming subsystem.
- **Polymorphic Reporting:** Dispatches the session lifecycle events defined in [`Reporter`](../../lib/src/reporters/reporter.dart) across output formats (`TextReporter`, `JsonReporter`, `SarifReporter`). Before changing SARIF output (`SarifReporter` or the models and serializer in `lib/src/models/sarif/`), read the [SARIF Primer](sarif_primer.md).
- **Standardized Output Channels:** Ensures clean channel separation—structured documents (JSON, SARIF) stream to stdout while operational diagnostics and errors stream to stderr.

---

## ⏳ Execution Lifecycle

The high-level lifecycle follows a staged pipeline:

```mermaid
sequenceDiagram
    autonumber
    participant CLI as CLI & Orchestrator
    participant Config as Config Engine
    participant Engine as Validation Engine
    participant Rules as Rule Subsystem
    participant Baseline as Baseline Subsystem
    participant Reporter as Reporter Subsystem

    CLI->>Config: Load and resolve configuration
    Config-->>CLI: Effective configuration & target definitions
    
    loop For each Skill Target
        CLI->>Reporter: onDirectoryEvaluating / onSkillEvaluating
        CLI->>Baseline: Load baseline suppressions
        CLI->>Engine: Run validation for skill target
        Engine->>Rules: Execute active rules against skill context
        Rules-->>Engine: Raw diagnostic violations
        Engine-->>CLI: Validation results
        CLI->>Baseline: Apply suppressions & track rule usage
        CLI->>Reporter: onSkillValidationComplete
        
        alt Fix Mode Enabled
            CLI->>Rules: Plan fixes in memory (SkillFixer)
            Rules-->>CLI: Fixed content and wanted directory name
            CLI->>CLI: SkillWriter preflight, and plan again without the rename if it is blocked
            alt Dry Run
                CLI->>Reporter: onDryRunProposed
            else Apply
                CLI->>CLI: SkillWriter renames, then writes SKILL.md
                CLI->>Reporter: onFixesWritten
                CLI->>Engine: Re-validate to verify fix correctness
            end
        end
    end

    opt A fix renamed a skill directory
        CLI->>Reporter: onRecheckAfterRenames
        CLI->>Engine: Re-validate every skill, since a rename can break a sibling's link
    end

    alt Baseline Generation Mode
        CLI->>Baseline: Persist unsuppressed violations to baseline file
    end

    CLI->>Reporter: onSessionComplete
    CLI->>CLI: Determine process exit code
```

---

## 🧠 Durable Design Patterns

The codebase applies the [SOLID principles](https://en.wikipedia.org/wiki/SOLID). The patterns below are specific to this tool. Where a convention test under [`packages/skills_lint/repo_test/`](../../repo_test/) enforces a pattern below, that test is the single source of truth for its allowlist, exemptions, and the reason for each entry.

1. **Separation of Validation from Orchestration**  
   The validation engine and individual rules are pure, deterministic functions of a skill's filesystem state. They never interact with terminal streams, environment variables, or process lifecycles. All output formatting, fix persistence, diff rendering, and exit code determination belong exclusively to the orchestrator and reporter subsystems.

2. **Deterministic Layered Inheritance**  
   Configuration settings and rule parameters merge cleanly across scopes. Narrower scopes (e.g., target-specific settings or CLI flags) override broader defaults without unintentionally resetting unrelated sibling parameters.

3. **Two-Phase Fix & Verification Lifecycle**  
   Remediation is always split into two distinct phases: in-memory transformation and subsequent re-validation. Rules produce candidate fixes as data rather than performing disk writes. Fixes are planned against the directory name a skill will have after a rename. If the rename can't happen, only the fixes that don't need it are applied (see [`FixWorkflow`](../../lib/src/fix_workflow.dart)). When fixes are applied, the orchestrator immediately re-validates the target to ensure the fix resolved the error without introducing regressions. When a fix renames a skill directory, the session moves that skill's ignore entries to the new name and re-validates every skill once all skills are done. [`repo_test/import_direction_convention_test.dart`](../../repo_test/import_direction_convention_test.dart) defines the boundary files under `lib/` permitted to mutate the file system and the reason for each.

4. **Structured Baseline Auditing**  
   Suppression baselines rely on stable rule identifiers and relative file paths rather than fragile log message matching. Baselines are actively audited during execution to identify stale suppressions when violations are fixed.

5. **Typesafe Bidirectional Configuration Lifecycle**  
   Configuration state supports deterministic round-trip serialization between structured in-memory representations and valid YAML documents. Serialized definitions conform strictly to standard schema keys and preserve type semantics (including booleans, numerics, and explicit null resets) across parse and emission cycles.

6. **Class Constants for Serialization and Schema Keys**  
   Schema, serialization, YAML, and configuration keys are declared as static class constants co-located on their owning data models rather than inline string literals. Centralizing property keys ensures a single source of truth for wire representations and causes downstream key renames to fail at compile time.

7. **Single-Anchor Path Canonicalization at the Boundary**  
   A relative path is resolved exactly once, at the point where it enters the tool, and the anchor is determined by how the path arrived rather than by who consumes it. Paths written inside a configuration file anchor to the directory holding that configuration file; paths supplied as CLI arguments or public API arguments anchor to the current working directory. A configuration file therefore means the same thing whether it was auto-discovered or named explicitly with `--config`, and reading the file is sufficient to know what it selects. Layers beneath the ingest boundaries receive absolute paths. Because the resolved path of a configuration target appears nowhere in the file, diagnostics about a configuration target report the declared text, the declaring file and line, and the anchor directory alongside the resolved path. [`repo_test/path_boundary_convention_test.dart`](../../repo_test/path_boundary_convention_test.dart) lists the allowed ingest boundaries, documented internal anchors, and expected call counts.

8. **Parse at the Boundary; Trust Typed Models Inside**  
   The component where external input enters the tool owns parsing and validating it. It does this once and hands typed objects to the layers beneath it. Those layers accept the typed values and never re-parse or re-check them. When a parser library already produced a typed value, code trusts that type and does not parse its string form again. A check made in one place cannot drift between callers, and an internal API whose types admit only valid states needs no defensive code. [`repo_test/import_direction_convention_test.dart`](../../repo_test/import_direction_convention_test.dart) and [`repo_test/yaml_load_convention_test.dart`](../../repo_test/yaml_load_convention_test.dart) enforce that rules and shared helpers read parsed frontmatter models instead of re-parsing frontmatter or calling raw YAML loaders.

9. **Single Source of Truth**  
   Each decision has one owner. The component that owns a default value, schema key or set of allowed values defines it once, and every other component references that definition instead of repeating the literal. A value defined in two places drifts silently when only one of them changes.

10. **Bounded YAML Ingestion at the Boundary**  
    Every YAML document the tool reads goes through [`YamlLimits`](../../lib/src/feature/yaml/yaml_limits.dart), which rejects input that is too large, too deeply nested, expands too far through aliases or uses complex mapping keys, before code beneath it walks the value. [`repo_test/yaml_load_convention_test.dart`](../../repo_test/yaml_load_convention_test.dart) enforces that shipped files under `bin/` and `lib/` load YAML only through the allowlisted boundary.

11. **Public API Listed by Name**  
    [`lib/skills_lint.dart`](../../lib/skills_lint.dart) is the package's public API, and every `export` in it has a `show` list. A top-level declaration is public only when that file names it, so a declaration added to an exported file stays internal, and each change to the public API is a line a reviewer sees. [`repo_test/public_api_export_convention_test.dart`](../../repo_test/public_api_export_convention_test.dart) fails when an `export` in that file has no `show` list or has a `hide` list.

12. **Acyclic, One-Way Subsystem Imports**  
    Libraries under `lib/` and `bin/` form an acyclic, one-way dependency graph: data models and shared helpers do not depend upward on higher layers (validation, rules, reporters, or orchestration); the validation engine, fixer, and rules stay pure and isolated from CLI orchestration, configuration loading, reporters, file-system writes, and process or terminal APIs; and only designated boundary files touch process or terminal state. Enforcing these boundaries prevents circular dependencies and keeps analysis layers isolated from side effects. [`repo_test/import_direction_convention_test.dart`](../../repo_test/import_direction_convention_test.dart) defines the exact dependency rules, boundary allowlists, and per-entry rationales.

13. **Writes Stay Inside the Scanned Directories**  
    The files being scanned choose the paths that `--fix` and `--generate-baseline` write: directory names, frontmatter `name` values, symlinks and `skills_lint.yaml`. So every write and rename is checked against the scan target's [`WriteBoundary`](../../lib/src/write/write_boundary.dart) after symlinks are resolved, and a name that becomes a directory cannot contain path separators or `.` / `..` segments. A path typed on the command line is its own boundary. A path from `skills_lint.yaml` must also stay inside the directory that holds `skills_lint.yaml`, because it comes from the repository being scanned, not from the user running `skills_lint`. Canonicalization (pattern 7) doesn't resolve symlinks, so it can't do this check.

---

## 🚫 Rejected Architectural Anti-Patterns

The following patterns have been explicitly rejected in this codebase:

- **Leaking CLI or Process State into Rules:** Rules must never inspect command-line arguments, environment variables, or global process state. All required context and configuration must be passed via structured context and parameter objects.
- **In-Place File Mutations Inside Rules:** Rules must never perform raw disk writes, delete files, or execute subprocesses during validation. Auto-fixing rules must return proposed modifications to the orchestrator. [`repo_test/import_direction_convention_test.dart`](../../repo_test/import_direction_convention_test.dart) fails when any file under `lib/` outside the boundary allowlist calls a file-system mutating `dart:io` API.
- **Brittle Message Matching for Suppressions:** Never match error messages or log text to filter suppressions. Suppressions must always use structured rule IDs and file boundaries.
- **Platform-Dependent Path Handling:** Hardcoded path separators (such as `/` or `\`) or assumptions about POSIX shell behavior break Windows compatibility. All path operations must use platform-agnostic path utilities (`package:path`).
- **Non-Dart Tooling & Scripts:** Introducing Python, shell, or JavaScript scripts for test harnesses, evaluation fixtures, or developer automation violates the repository-wide Dart-only policy. All automation and tooling must be authored in Dart. [`repo_test/dart_only_tooling_convention_test.dart`](../../repo_test/dart_only_tooling_convention_test.dart) defines the approved exceptions, their reasons, and excluded content directories, and fails when any other script file appears.
- **Inventing Spec URLs for Non-Spec Rules:** Rules must never invent, assume, or attach URLs referencing the Agent Skills specification unless the rule directly enforces a requirement explicitly specified in the official specification document. Opt-in rules, internal invariants, and repository-specific conventions must not cite the spec.
