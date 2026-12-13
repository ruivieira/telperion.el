# telperion.el

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://www.gnu.org/licenses/gpl-3.0.html)
[![Emacs 27.1+](https://img.shields.io/badge/Emacs-27.1%2B-blue.svg)](https://www.gnu.org/software/emacs/)

Browse and manage [Taskwarrior](https://taskwarrior.org/) tasks from Emacs.

telperion shells out to the `task` executable and parses its JSON export, so it
works with Taskwarrior 3.x storage without touching the database directly.

## Requirements

- Emacs 27.1+
- Taskwarrior 3.x (`task` on `PATH`, or set `telperion-program`)

## Installation

Once it is on MELPA:

```elisp
(use-package telperion
  :ensure t)
```

Or with [straight.el](https://github.com/radian-software/straight.el):

```elisp
(package! telperion :recipe (:host github :repo "ruivieira/telperion.el"))
```

Or install `telperion.el` itself somewhere on your `load-path` and:

```elisp
(require 'telperion)
```

## Usage

Bind the entry point and open the list:

```elisp
(global-set-key (kbd "C-c t") #'telperion-list)
```

`M-x telperion-list` opens a tabulated list of pending tasks:

```
  1    Fix login bug on checkout page       work    H   2026-12-10  urgent
  2    Write quarterly report               work    M   2026-12-20  writing
  3    Buy groceries                                L   2026-12-14  errand
```

Due dates are coloured: red and bold once overdue, orange within
`telperion-soon-days` of today.

### Keys in the list buffer

| Key   | Command                    |
|-------|----------------------------|
| `g`   | refresh                    |
| `a`   | add task (prefix: project) |
| `d`   | mark done                  |
| `x`   | delete (with confirmation) |
| `A`   | annotate                   |
| `s`   | start                      |
| `S`   | stop                       |
| `RET` | show task details          |

### Commands

`telperion-list` and `telperion-add` work anywhere; the commands that operate
on a task (`telperion-done`, `telperion-delete`, `telperion-annotate`,
`telperion-start`, `telperion-stop`, `telperion-show`) take the task at point
and must be run from the list buffer:

- `telperion-list` — show pending tasks
- `telperion-add` — add a task (with a prefix argument, also prompt for a project)
- `telperion-done` — mark a task done
- `telperion-delete` — delete a task, after confirmation
- `telperion-annotate` — append an annotation
- `telperion-start` / `telperion-stop` — time tracking
- `telperion-show` — full task details in a separate buffer

## Customization

- `telperion-program` — taskwarrior executable (default `"task"`)
- `telperion-soon-days` — days before a due date counts as due soon (default `3`)
- faces `telperion-overdue`, `telperion-due-soon`

## Tests

Tests run against isolated temporary Taskwarrior databases (via `TASKRC`),
so they never touch `~/.task`:

```sh
emacs --batch -L . -l test/telperion-test.el -f ert-run-tests-batch-and-exit
```

## License

GNU General Public License v3.0. See [LICENSE](LICENSE).
