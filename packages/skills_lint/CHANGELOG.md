## 0.5.6-wip

### Behavior changes

- `--format=sarif` lists configuration and ignore file errors in `runs[].invocations[].toolConfigurationNotifications`, with file and line/column when known. On a fatal configuration error, stdout holds a SARIF log with `executionSuccessful: false` and no results instead of being empty.

### Bug fixes

- Skills selected through both `individual_skills` and `directories` are validated once per run, with layered rule and ignore-file overrides. The first target supplies the default ignore location and write boundary. [#284](https://github.com/google/skills_lint.dart/issues/284)
- Failing to save an ignore or baseline file now fails the run (exits `1`, and `validateSkills` returns `false`) instead of exiting `0`, covering both `--generate-baseline` and ignore-file updates after a `--fix` directory rename. [#258](https://github.com/google/skills_lint.dart/issues/258)
- Malformed `rules`, `directories`, and `individual_skills` sections in `skills_lint.yaml` (empty values, wrong types, or entries that are not maps with `path`) now report configuration errors instead of being ignored. [#256](https://github.com/google/skills_lint.dart/issues/256)
- `--format=sarif` resolves symlinks before computing `%SRCROOT%`-relative URIs, so findings and configuration notifications under symlinked paths emit repository-relative URIs instead of absolute `file://` URIs. [#110](https://github.com/google/skills_lint.dart/issues/110)
- `check-relative-paths` with `within-skill: true` now reports relative links through symlinks whose targets resolve outside the skill directory, while still allowing symlinks that stay inside the skill. [#207](https://github.com/google/skills_lint.dart/issues/207)

## 0.5.5

### New rules

- Added the `frontmatter-inline-comment` rule, disabled by default. Reports inline `#` YAML comments on the same line as an unquoted frontmatter value.

### Behavior changes

- `--fast-fail` with `--generate-baseline` exits with usage error `64`, and `validateSkills` and `ValidationSession` throw `ArgumentError`, instead of exiting `1` or writing a partial baseline. [#242](https://github.com/google/skills_lint.dart/issues/242)
- Callers driving `ValidationSession` directly now call `reportStaleIgnores()` after processing targets to emit stale ignore entries; `processIndividualSkill` and `processSkillRoot` no longer emit them. After a `--fast-fail` stop, only unused entries of validated skills are reported.
- `--fix` and `--generate-baseline` write only inside the scanned directories. A write that would land elsewhere, such as through a symlinked skill directory, fails the run with an `Error:`. [#98](https://github.com/google/skills_lint.dart/issues/98)
- Only `--generate-baseline` creates a missing ignore file. A lint run treats a missing `ignore_file` or `--ignore-file` as empty and writes nothing, instead of creating an empty file.
- Configuration errors show the `<file>:<line>` of each problem and suggest a close name, and the CLI lists them in one block with a count, marking the problem under a copy of its line.
- `--format=sarif` (and `OutputFormat.sarif`) prints errors and warnings to standard error in addition to writing the SARIF document to standard output.
- With `--format=json`, configuration errors go to standard output as `invalid-configuration` results with the file and line of each problem, standard error stays empty, and the exit code stays `78`. They used to go only to standard error.

### New features

- Added `RuleConfig.keySeverity` and `RuleConfig.keyFix` for rule configuration map keys, and deprecated `ConfigParser.severityKey` and `ConfigParser.fixKey`.
- Added `ValidationError.skillFileInaccessible` for the inaccessible-file rule ID, and deprecated `Validator.skillFileInaccessible`.
- `write_allow:` on a `directories` or `individual_skills` entry, and `--allow-write`, add directories that `--fix` and `--generate-baseline` may write in beyond the default.
- `validateSkills` and `ValidationSession` take `allowWrite`, the API form of `--allow-write`.

### Bug fixes

- An invalid rule parameter value from a CLI flag or `--allow-misconfigured-keys` no longer crashes the CLI. [#252](https://github.com/google/skills_lint.dart/issues/252)
- A tagged YAML scalar that crashes `package:yaml` (such as `!!float 1`) now reports a YAML parse error instead of crashing the run. [#253](https://github.com/google/skills_lint.dart/issues/253)
- A shared ignore file no longer reports another target's entries as stale. Stale ignore lines now print once at the end of text output and name the ignore file path. [#243](https://github.com/google/skills_lint.dart/issues/243)
- `skill-naming` and `published-skill-name` read a `name` that YAML loads as a number or boolean as the text written, so `name: 007` and `name: 1e3` are reported and fixed as `007` and `1e3` instead of `7` and `1000.0`.
- `invalid-skill-name` reads a tagged `name` such as `name: !!int 7` or `name: !!int "7"` as `7` instead of keeping the tag or outer quotes.

## 0.5.4

### Breaking changes

- Removed `SkillContext.markdownLinkRegex`.

### New rules

- Added the `skill-naming` rule, disabled by default, for naming conventions a project chooses: a name `prefix`, which `--fix` adds, and a `max-length` for names. [#231](https://github.com/google/skills_lint.dart/issues/231)

### Behavior changes

- `check-relative-paths` accepts links to directories that exist. It used to report them as missing files.
- `--fix` rewrites `check-absolute-paths` links that have no ignore entry, even when an ignore entry for a different link exists in the ignore file.
- `check-absolute-paths`, `check-relative-paths`, and `pub-archive-includes-skill` also validate reference-style links (`[text][ref]`, `[ref][]`, and `[ref]`), and `check-absolute-paths --fix` rewrites `[ref]:` definitions in place.
- `valid-yaml-metadata` fails on YAML that previously would exhaust memory or overflow the stack and stop the run. See [valid-yaml-metadata](https://github.com/google/skills_lint.dart/blob/main/packages/skills_lint/RULES.md#valid-yaml-metadata) for the limits.
- YAML over 64 KiB is rejected before parsing: `valid-yaml-metadata` reports it in `SKILL.md`, and `skills_lint.yaml` or `pubspec.yaml` fails to load. See [valid-yaml-metadata](https://github.com/google/skills_lint.dart/blob/main/packages/skills_lint/RULES.md#valid-yaml-metadata).
- `valid-yaml-metadata` reports YAML anchors (`&name`) and aliases (`*name`) in `SKILL.md` frontmatter when previously they were allowed.
- `valid-yaml-metadata` reports explicit (`? key`), alias and collection mapping keys in `SKILL.md` frontmatter, and `skills_lint.yaml` fails to load when it uses one. Mapping keys must be plain or quoted scalars.
- The CLI exits with code `78` when the configuration has errors or the file given to `--config` does not exist, and `skills_lint` did not check any skill. It used to exit with `1`, the code for skills that have errors.
- `pub-archive-includes-skill` reports an unpublished `SKILL.md` with a region, so `--format=json` output now includes its location. Previously the region was dropped.
- `Validator.validate` returns an `unexpected-error` result when a rule throws, instead of throwing the rule's exception to the caller.

### New features

- Findings from `check-absolute-paths`, `check-relative-paths`, and `pub-archive-includes-skill` about a link cover the whole link, so JSON and SARIF output include `startColumn`, `endLine` and `endColumn`.
- `fix: true|false` in a rule entry, and `--[no-]<rule-name>-fix`, turn one rule's fix on or off, with the same precedence as severity.

### Bug fixes

- A rule that throws no longer stops the run. The skill gets an `unexpected-error` result and the other skills, JSON and SARIF output still continue. The exit code is non-zero when an unexpected-error is thrown, and `--generate-baseline` leaves `unexpected-error` out of the ignore file.
- `check-absolute-paths --fix` writes a link that stays inside the skill when the skill directory or the linked path goes through a symlink. [#142](https://github.com/google/skills_lint.dart/issues/142)
- The link rules (`check-absolute-paths`, `check-relative-paths`, `pub-archive-includes-skill`) no longer report link-like text in inline code or code blocks, including code blocks in lists and blockquotes. [#106](https://github.com/google/skills_lint.dart/issues/106)
- The link rules read `<...>` destinations and destinations with parentheses, such as `a(b).md`, in full. [#106](https://github.com/google/skills_lint.dart/issues/106)
- The link rules resolve backslash escapes and numeric character references in link destinations the way Markdown renderers do, so `[x](my\_file.md)` points to `my_file.md`.

## 0.5.3+1

- Fixed the README's download example, which named a version with no release assets.

## 0.5.3

### Breaking changes

- Requires Dart 3.12 or later.

### New rules

- Added the `pub-archive-includes-skill` rule, disabled by default. It reports a skill in a package's `skills/` directory, or a package file that `SKILL.md` links to, that `dart pub publish` would leave out, and links to files outside the package. It needs `dart` on `PATH`.

### Behavior changes

- `--fix` prints the diagnostics that remain after the fixes, instead of the ones from before, and the exit code reflects them.
- `--fix` fixes more in one run. It repeats fixes until they stop helping (up to 10 passes), drops any fix that doesn't reduce the skill's errors or warnings, and says which fixes it skipped and why. `--fix --dry-run` also shows the findings that would remain.
- When `--fix` can't rename a skill directory, for example because the name is taken, it skips only the fixes that need the new name. When it can't write `SKILL.md`, it prints an `Error:` with the cause, and the run fails.
- When `--fix` renames a skill directory, the skill's ignore entries follow it, and every skill is checked again to catch links the rename broke.
- A rule name in the configuration that matches no built-in rule is a configuration error. The message suggests the closest rule names.
- When a path listed under `directories` or `individual_skills` in your configuration file does not exist, the error shows the path as you wrote it, the file and line where you wrote it, and the directory it was resolved from.
- In `--format=sarif` and `--format=json` output, the error for a missing `directories` or `individual_skills` path points at the line of the configuration file that lists it, instead of at the missing directory.
- `check-relative-paths` no longer offers a "Did you mean" file when two files are equally close to a broken link.
- `invalid-skill-name` `--fix` writes only a directory name that is a valid skill name. For a directory such as `my_skill`, it leaves `name` unchanged and reports the mismatch.
- `check-trailing-whitespace` treats a lone carriage return (`\r`) as a line break. It reports trailing whitespace before one, and running `--fix` twice gives the same result as running it once.
- `check-relative-paths` decodes percent escapes before it looks for the file, so `[doc](my%20file.md)` resolves to `my file.md`. A file named literally `my%20file.md` no longer matches it.
- After a custom rule's fixer changes `name`, `--fix` renames the skill directory, and `--fix --dry-run` proposes the rename, only to a valid skill name that YAML reads as a string. It does not rename to `my_skill` or to an unquoted `123`.
- `invalid-skill-name` reads a `name` that YAML loads as a number or boolean as the text written, so `name: 1e3` matches a `1e3` directory, and `name: 0x1f` no longer matches a `31` directory, nor `name: True` a `true` one.
- `validateSkills` prints each `config.parsingErrors` entry to stderr as a `Configuration warning:` and still returns `true`, unlike the `skills_lint` command. To fail on them, check that `parsingErrors` is empty. [#152](https://github.com/google/skills_lint.dart/issues/152) tracks failing in 0.6.0.
- The `skills-lint-setup` example test fails when `skills_lint.yaml` has errors.

### New features

- Custom rules can read `SkillContext.activeDirectoryName` to check a skill against the directory name it will have after `--fix` renames it.
- Prebuilt `skills_lint` executables for macOS 14 or later (arm64, x64) and Linux (x64, arm64) ship on GitHub Releases, with an `install.sh` script, a `SHA256SUMS` file and a Homebrew tap. They don't need the Dart SDK.
- Added `ConfigSource.file` and `ConfigSource.directory` for `ConfigParser.parse()` and `ConfigParser.fromYaml()`. The `sourcePath` and `baseDirectory` arguments remain available but are deprecated.
- Added a `max-length` parameter to the `description-too-long` rule to configure the maximum description length. Set it in `skills_lint.yaml` (`description-too-long: { max-length: 500 }`) or with the `--description-too-long-max-length=500` CLI flag.
- Added a `within-skill` parameter to `check-relative-paths` that reports relative links leaving the skill directory, which break when the skill is copied somewhere else on its own. Off by default. Enable it with `within-skill: true` or `--check-relative-paths-within-skill=true`.
- Made `check-trailing-whitespace` about 20 times faster. Its diagnostics and `--fix` output are unchanged, except for the lone carriage return change under Behavior changes.
- The `skills-lint-setup` skill picks a setup path: a `dart test` that calls `validateSkills` in a Dart package, or the installed `skills_lint` command otherwise. It no longer links to files outside its own directory.
- Added a `--version` flag that prints the skills_lint version.
- The published package includes its agent skills, so `dart run skills@^1.0.0 get --agent generic --package skills_lint --all` installs them into `.agents/skills/`.
- Ignore file entries take an optional `subject` that limits an entry to the findings about one thing in the file. `check-relative-paths` and `check-absolute-paths` set it to the link destination, and `--generate-baseline` records it.
- Added `ValidationError.subject`, which a custom rule can set so that an ignore entry can name it. `--format=json` output includes it.

### Bug fixes

- Fixed a malformed ignore-file entry disabling every other entry in the file. [#108](https://github.com/google/skills_lint.dart/issues/108)
- `--generate-baseline` says which malformed ignore entries it does not carry over.
- Fixed `check-absolute-paths` `--fix` corrupting Markdown links whose titles contain parentheses.
- Baseline ignore entries for files below a skill directory use `/` on every platform, so a baseline written on Windows matches on macOS and Linux. Entries written with `\` still match. [#35](https://github.com/google/skills_lint.dart/issues/35)
- Fixed `invalid-skill-name` `--fix` writing a directory name that YAML misreads, and then renaming the directory to the misread name: `My Skill #1` became `My Skill`, and `0x1f` became `31`. A name such as `0x1f` is written in quotes.
- On Windows, `--format=sarif` no longer runs a `git.exe` from the current directory. It runs the first `git.exe` found in a `PATH` directory outside the current directory. [#97](https://github.com/google/skills_lint.dart/issues/97)
- The published package no longer includes the `benchmark/` directory, which 0.5.2 shipped by mistake.
- With `--fast-fail`, a run that stops early no longer reports unused ignore entries as stale, because they may belong to skills it did not validate. [#109](https://github.com/google/skills_lint.dart/issues/109)

## 0.5.2

- Added programmatic YAML serialization support across configuration models, allowing configurations to be generated and formatted back into YAML.
- Added `ConfigParser.parse()` to support parsing configuration YAML directly from in-memory strings.
- Added the `published-skill-name` lint rule to validate that published skills in a Dart package's `skills/` directory follow the package naming convention required by `package:skills`.
- **Behavior change:** `directories`, `individual_skills`, and `ignore_file` paths now resolve relative to the configuration file that declares them rather than the current working directory. Configurations read from a different directory than the linter runs in must be rewritten: a `tool/skills_lint.yaml` invoked from the repository root needs `"../.agents/skills"` where it previously had `".agents/skills"`.
- Added `sourcePath` and `baseDirectory` parameters to `ConfigParser.parse()` to select the directory that in-memory configuration paths resolve against.
- Recorded `--generate-baseline` ignore entries with file names relative to the skill directory, naming the skill directory itself `.`, so a committed baseline matches on any machine and from any working directory. Entries written by earlier versions keep matching.
- Recorded the `path` and `ignore_file` text that each parsed configuration target was declared with, and emitted that text when serializing, so a configuration read from a file and written back keeps the paths its author wrote.
- Added `--format=sarif` and `--format=json` CLI options to emit validation results as standard OASIS SARIF 2.1.0 JSON documents or raw JSON arrays for CI and GitHub Code Scanning integration (#10).
- Attached the `skills_lint internal error:` prefix to operational failure notices on standard error (such as I/O errors, rename collisions, or baseline format errors) to distinguish tool execution errors from skill validation diagnostics.
- Fixed CLI usage output to correctly print to standard error when triggered by an argument parsing error, while `--help` continues to print to standard output.
- Fixed `--fix` for `absolute-paths` rule to preserve optional markdown link titles when rewriting absolute paths to relative paths.
- Fixed `name-format` and `published-skill-name` auto-fixing to safely handle empty or null frontmatter name fields without corrupting YAML delimiters or scalar spans.
- Exported `MissingDefaultsException`, which `validateSkills` already threw when no skill directories, individual skill paths, or configuration targets were supplied and no default location existed. Callers can now catch it by name instead of inspecting `runtimeType`.

## 0.5.1

- Migrated developer setup, integration recipes, and documentation to use `dart install skills@^1.0.0` and `dart install skills_lint`.
- Removed legacy npm-based tooling artifacts (`.npmrc` and `skills-lock.json`).

