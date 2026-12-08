# write

Encapsulates all file writes, baseline persistence, and write-confinement checks
for `--fix` and `--generate-baseline`:

- `WriteBoundary`: checks, after symlinks are resolved, that every written or renamed path stays inside the scanned
  directory or an explicitly allowed directory (`write_allow` / `--allow-write`).
- `SkillWriter`: executes `--fix` directory renames and `SKILL.md` writes behind
  preflight and boundary checks, undoing a rename if writing `SKILL.md` fails.
- `SkillsIgnoresStorage`: parses and saves baseline/ignore files.
  `SessionIgnores` (`lib/src/session_ignores.dart`) saves through it only
  inside the `WriteBoundary` of every target that shares the file.
