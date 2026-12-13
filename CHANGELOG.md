# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `telperion-select`: fuzzy-search every task (any status) via
  `completing-read` and show the picked task. Matching follows the active
  completion styles — vertico, orderless, icomplete and friends keep working
  as configured — with `flex` appended as a fallback, so fuzzy search also
  works with the default minibuffer. Candidates are annotated with status,
  priority and tags.
- `telperion-tasks` accepts the symbol `all` to export every task regardless
  of status (previously only pending tasks or explicit filters).
- Detail view styling: field names are dimmed with the new
  `telperion-detail-key` face, and the due date is colour coded with the same
  overdue/due-soon faces the list uses.

## [0.1.0] - 2026-12-13

First release.

### Added

- `telperion-list`: tabulated-list buffer of pending Taskwarrior tasks, with
  id, description, project, priority, due date and tags columns (sortable
  except for the id column, which keeps Taskwarrior's own order).
- Due-date faces: `telperion-overdue` (red, bold) and `telperion-due-soon`
  (orange), controlled by `telperion-soon-days`.
- Task commands: `telperion-add` (optional project via prefix argument),
  `telperion-done`, `telperion-delete` (with confirmation), `telperion-annotate`,
  `telperion-start`, `telperion-stop`, and `telperion-show` for a full detail
  view.
- List-buffer keys: `g` refresh, `a` add, `d` done, `x` delete, `A` annotate,
  `s` start, `S` stop, `RET` show details.
- `telperion-tasks` for programmatic access: returns parsed task alists from
  `task ... export`, with optional Taskwarrior filters.
- `telperion-program` custom variable for a non-default `task` binary.
- ERT test suite covering date handling, export parsing, commands and the
  list buffer, each against an isolated temporary Taskwarrior database.

[0.1.0]: https://github.com/ruivieira/telperion.el/releases/tag/v0.1.0
