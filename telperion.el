;;; telperion.el --- Browse and manage Taskwarrior tasks  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Rui Vieira

;; Author: Rui Vieira <ruidevieira@googlemail.com>
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1"))
;; Keywords: convenience, tools
;; URL: https://github.com/ruivieira/telperion.el

;;; Commentary:

;; telperion.el lets you browse and manage Taskwarrior tasks from
;; inside Emacs.  It shells out to the `task' executable and parses
;; its JSON export, so it works with Taskwarrior 3.x storage without
;; touching the database directly.
;;
;; Usage:
;;
;;   (require 'telperion)
;;   (global-set-key (kbd "C-c t") #'telperion-list)
;;
;; `telperion-list' opens a tabulated list of pending tasks.  Keys in
;; that buffer: g refresh, a add, d done, x delete, A annotate,
;; s start, S stop and RET show task details.

;;; Code:

(require 'json)
(require 'seq)
(require 'subr-x)
(require 'tabulated-list)

(defgroup telperion nil
  "Browse and manage Taskwarrior tasks."
  :group 'convenience
  :prefix "telperion-")

(defcustom telperion-program "task"
  "Taskwarrior executable to run."
  :type 'string
  :group 'telperion)

(defcustom telperion-soon-days 3
  "Number of days before a due date counts as due soon."
  :type 'integer
  :group 'telperion)

(defface telperion-overdue
  '((t :foreground "red" :weight bold))
  "Face for tasks whose due date has passed."
  :group 'telperion)

(defface telperion-due-soon
  '((t :foreground "DarkOrange"))
  "Face for tasks due within `telperion-soon-days' days."
  :group 'telperion)

(defface telperion-detail-key
  '((t :inherit shadow))
  "Face for field names in the task detail view."
  :group 'telperion)

;;;; Running taskwarrior

(defun telperion--call (&rest args)
  "Run `telperion-program' with ARGS.
Return a list (EXIT-CODE STDOUT STDERR) where STDOUT and STDERR
are trimmed.  Standard output is kept separate from diagnostics
because Taskwarrior writes its JSON and messages to stdout but
notes such as \"TASKRC override\" to stderr."
  (let ((stderr-file (make-temp-file "telperion-stderr")))
    (unwind-protect
        (with-temp-buffer
          (let ((exit (condition-case err
                          (apply #'process-file telperion-program nil
                                 (list t stderr-file) nil args)
                        (file-error
                         (user-error "Cannot run `%s': %s"
                                     telperion-program
                                     (error-message-string err))))))
            (list exit
                  (string-trim (buffer-string))
                  (with-temp-buffer
                    (insert-file-contents stderr-file)
                    (string-trim (buffer-string))))))
      (delete-file stderr-file))))

(defun telperion--run (&rest args)
  "Run `telperion-program' with ARGS and return its standard output.
Signal `user-error' when the command exits with a non-zero
status, quoting both standard error and standard output in the
message."
  (pcase-let ((`(,exit ,stdout ,stderr) (apply #'telperion--call args)))
    (unless (zerop exit)
      (user-error "task %s failed: %s" (string-join args " ")
                  (string-join (seq-remove #'string-empty-p
                                           (list stderr stdout))
                               "\n")))
    stdout))

(defun telperion-tasks (&optional filters)
  "Return tasks matching FILTERS as a list of alists.
FILTERS is a list of Taskwarrior filter strings such as
\"project:work\"; when nil, return all pending tasks, and when it
is the symbol `all', return every task regardless of status.
Each task is an alist whose keys are symbols, for example
`description', `project' or `due'."
  (let ((output (apply #'telperion--run
                       (append (cond ((eq filters 'all) nil)
                                     (filters filters)
                                     (t '("+PENDING")))
                               (list "export")))))
    (unless (string-empty-p output)
      (json-parse-string output
                         :object-type 'alist
                         :array-type 'list
                         :null-object nil
                         :false-object :json-false))))

;;;; Dates

(defun telperion--parse-date (date)
  "Parse Taskwarrior DATE string into a time value, or nil."
  (when (stringp date)
    (ignore-errors (encode-time (parse-time-string date)))))

(defun telperion--format-date (date)
  "Format Taskwarrior DATE as \"YYYY-MM-DD\", or nil."
  (when-let* ((time (telperion--parse-date date)))
    (format-time-string "%Y-%m-%d" time)))

(defun telperion--overdue-p (date)
  "Return non-nil when Taskwarrior DATE lies in the past."
  (when-let* ((time (telperion--parse-date date)))
    (< (float-time time) (float-time))))

(defun telperion--due-soon-p (date)
  "Return non-nil when DATE falls within `telperion-soon-days'."
  (when-let* ((time (telperion--parse-date date)))
    (let ((seconds (- (float-time time) (float-time))))
      (and (<= 0 seconds)
           (< seconds (* 86400 telperion-soon-days))))))

;;;; Task list buffer

(defvar-local telperion--task-table nil
  "Hash table mapping task UUID to its alist in the list buffer.")

(defun telperion--due-face (date)
  "Return the face that emphasises Taskwarrior DATE, or nil."
  (cond ((telperion--overdue-p date) 'telperion-overdue)
        ((telperion--due-soon-p date) 'telperion-due-soon)))

(defun telperion--due-cell (task)
  "Return the formatted due-date cell for TASK."
  (let* ((due (alist-get 'due task))
         (face (and due (telperion--due-face due)))
         (text (and due (or (telperion--format-date due) due))))
    (cond ((not due) "")
          (face (propertize text 'face face))
          (t text))))

(defun telperion--entry (task)
  "Return the `tabulated-list' entry for TASK."
  (list (alist-get 'uuid task)
        (vector (format "%s" (alist-get 'id task))
                (or (alist-get 'description task) "")
                (or (alist-get 'project task) "")
                (or (alist-get 'priority task) "")
                (telperion--due-cell task)
                (string-join (or (alist-get 'tags task) '()) ", "))))

(defun telperion--entries ()
  "Fetch pending tasks and return them as `tabulated-list' entries.
Also fill `telperion--task-table' so commands can look up the
task at point by UUID."
  (let ((tasks (telperion-tasks))
        (table (make-hash-table :test #'equal)))
    (dolist (task tasks)
      (puthash (alist-get 'uuid task) task table))
    (setq telperion--task-table table)
    (mapcar #'telperion--entry tasks)))

(defvar telperion-list-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map tabulated-list-mode-map)
    (define-key map (kbd "g") #'telperion-refresh)
    (define-key map (kbd "a") #'telperion-add)
    (define-key map (kbd "d") #'telperion-done)
    (define-key map (kbd "x") #'telperion-delete)
    (define-key map (kbd "A") #'telperion-annotate)
    (define-key map (kbd "s") #'telperion-start)
    (define-key map (kbd "S") #'telperion-stop)
    (define-key map (kbd "RET") #'telperion-show)
    map)
  "Keymap for `telperion-list-mode'.")

;;;###autoload
(define-derived-mode telperion-list-mode tabulated-list-mode "Telperion"
  "Major mode for browsing pending Taskwarrior tasks."
  (setq tabulated-list-format
        [("#" 4 nil)
         ("Description" 44 t)
         ("Project" 12 t)
         ("Pri" 3 t)
         ("Due" 11 t)
         ("Tags" 16 t)])
  (setq tabulated-list-padding 2)
  (setq tabulated-list-entries #'telperion--entries)
  (tabulated-list-init-header))

;;;###autoload
(defun telperion-list ()
  "Display pending Taskwarrior tasks in a `telperion-list-mode' buffer."
  (interactive)
  (let ((buffer (get-buffer-create "*telperion*")))
    (with-current-buffer buffer
      (unless (derived-mode-p 'telperion-list-mode)
        (telperion-list-mode))
      (tabulated-list-print t))
    (pop-to-buffer buffer)))

(defun telperion-refresh ()
  "Reload tasks from Taskwarrior and redraw the current list."
  (interactive)
  (unless (derived-mode-p 'telperion-list-mode)
    (user-error "Not in a telperion list buffer"))
  (tabulated-list-print t))

(defun telperion--task-at-point ()
  "Return the task alist at point."
  (unless (derived-mode-p 'telperion-list-mode)
    (user-error "Not in a telperion list buffer"))
  (let ((id (tabulated-list-get-id)))
    (or (and id telperion--task-table (gethash id telperion--task-table))
        (user-error "No task at point"))))

;;;; Commands

;;;###autoload
(defun telperion-add (description &optional project)
  "Add a Taskwarrior task with DESCRIPTION.
With a prefix argument, prompt for PROJECT as well.  Refresh the
list buffer when the command runs inside one."
  (interactive
   (list (read-string "Task: ")
         (when current-prefix-arg (read-string "Project: "))))
  (when (string-empty-p description)
    (user-error "Empty task description"))
  (let ((output (apply #'telperion--run
                       (append (list "add" description)
                               (when (and project
                                          (not (string-empty-p project)))
                                 (list (format "project:%s" project)))))))
    (message "%s" (if (string-match "Created task \\([0-9]+\\)" output)
                      (format "Added task %s" (match-string 1 output))
                    "Task added"))
    (when (derived-mode-p 'telperion-list-mode)
      (tabulated-list-print t))))

(defun telperion-done ()
  "Mark the task at point as done."
  (interactive)
  (let ((task (telperion--task-at-point)))
    (telperion--run (alist-get 'uuid task) "done")
    (message "Completed task %s" (alist-get 'id task))
    (tabulated-list-print t)))

(defun telperion-delete ()
  "Delete the task at point after confirmation."
  (interactive)
  (let ((task (telperion--task-at-point)))
    (unless (y-or-n-p (format "Delete task %s? " (alist-get 'id task)))
      (user-error "Deletion cancelled"))
    (telperion--run "rc.confirmation=off" (alist-get 'uuid task) "delete")
    (message "Deleted task %s" (alist-get 'id task))
    (tabulated-list-print t)))

(defun telperion-start ()
  "Start working on the task at point."
  (interactive)
  (let ((task (telperion--task-at-point)))
    (telperion--run (alist-get 'uuid task) "start")
    (message "Started task %s" (alist-get 'id task))
    (tabulated-list-print t)))

(defun telperion-stop ()
  "Stop working on the task at point."
  (interactive)
  (let ((task (telperion--task-at-point)))
    (telperion--run (alist-get 'uuid task) "stop")
    (message "Stopped task %s" (alist-get 'id task))
    (tabulated-list-print t)))

(defun telperion-annotate (text)
  "Add TEXT as an annotation to the task at point."
  (interactive (list (read-string "Annotation: ")))
  (when (string-empty-p text)
    (user-error "Empty annotation"))
  (let ((task (telperion--task-at-point)))
    (telperion--run (alist-get 'uuid task) "annotate" text)
    (message "Annotated task %s" (alist-get 'id task))
    (tabulated-list-print t)))

;;;; Task details

(defconst telperion--detail-keys
  '(id uuid status description project priority due scheduled until wait
        recur entry modified start end urgency tags annotations)
  "Task keys shown by `telperion-show', in display order.")

(defun telperion--format-annotations (annotations)
  "Return ANNOTATIONS, a list of alists, as display lines."
  (mapcar (lambda (annotation)
            (format "%s  %s"
                    (or (telperion--format-date (alist-get 'entry annotation))
                        "")
                    (alist-get 'description annotation)))
          annotations))

(defun telperion--detail-string (key value)
  "Return a printable representation of task field KEY with VALUE.
Due dates carry the same faces as the list buffer's Due column."
  (cond ((null value) "-")
        ((eq key 'due)
         (let ((text (or (telperion--format-date value) value))
               (face (telperion--due-face value)))
           (if face (propertize text 'face face) text)))
        ((and (memq key '(entry modified scheduled until wait start end))
              (stringp value))
         (or (telperion--format-date value) value))
        ((eq key 'tags) (string-join value ", "))
        ((stringp value) value)
        (t (format "%s" value))))

(defun telperion--insert-detail (key value)
  "Insert one detail line for task field KEY and VALUE.
The field name is dimmed with `telperion-detail-key'."
  (let ((label (propertize (format "%-12s" key) 'face 'telperion-detail-key)))
    (if (eq key 'annotations)
        (progn
          (insert label "\n")
          (dolist (line (telperion--format-annotations value))
            (insert (format "  %s\n" line))))
      (insert label (telperion--detail-string key value) "\n"))))

(defun telperion--insert-details (task)
  "Insert a human-readable rendering of TASK into the current buffer."
  (let ((shown nil))
    (dolist (key telperion--detail-keys)
      (when (alist-get key task)
        (telperion--insert-detail key (alist-get key task))
        (push key shown)))
    (dolist (pair task)
      (unless (memq (car pair) shown)
        (telperion--insert-detail (car pair) (cdr pair))))))

(defun telperion-show (&optional task)
  "Display details of TASK, or of the task at point.
TASK is a task alist as returned by `telperion-tasks'; when
called interactively it is the task at point in a list buffer."
  (interactive (list (telperion--task-at-point)))
  (let* ((task (or task (telperion--task-at-point)))
         (buffer (get-buffer-create "*telperion task*")))
    (with-current-buffer buffer
      (special-mode)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (telperion--insert-details task)
        (goto-char (point-min))))
    (pop-to-buffer buffer)))

;;;; Task selection

(defun telperion--select-label (task)
  "Return the completion label for TASK; its id keeps labels unique."
  (let ((project (alist-get 'project task))
        (due (alist-get 'due task)))
    (string-join
     (delq nil
           (list (format "%s" (alist-get 'id task))
                 (alist-get 'description task)
                 (when project (format "[%s]" project))
                 (when due (format "@%s" (or (telperion--format-date due)
                                             due)))))
     " ")))

(defun telperion--select-annotation (task)
  "Return the completion annotation for TASK: status, priority, tags."
  (let ((priority (alist-get 'priority task))
        (tags (alist-get 'tags task)))
    (string-join
     (delq nil
           (list (alist-get 'status task)
                 (and priority (format "pri:%s" priority))
                 (and tags (string-join (mapcar (lambda (tag)
                                                   (format "#%s" tag))
                                                 tags)
                                        " "))))
     " ")))

(defun telperion--completion-styles ()
  "Return `completion-styles' with `flex' appended as a fuzzy fallback.
The styles already configured come first, so orderless, vertico
or any other setup keeps priority; `flex' only matches when they
do not.  On Emacsen without `flex' the list is returned as is."
  (if (fboundp 'completion-flex-all-completions)
      (delete-dups (append completion-styles (list 'flex)))
    completion-styles))

;;;###autoload
(defun telperion-select ()
  "Pick a task with completion and show its details.
Every task is offered, whatever its status.  Matching follows the
active completion styles — vertico, orderless, icomplete and
friends all work as configured — with `flex' appended so fuzzy
search works even with the default minibuffer."
  (interactive)
  (let ((tasks (telperion-tasks 'all)))
    (unless tasks
      (user-error "No tasks"))
    (let* ((table (mapcar (lambda (task)
                            (cons (telperion--select-label task) task))
                          tasks))
           (completion-styles (telperion--completion-styles))
           (completion-extra-properties
            (list :annotation-function
                  (lambda (label)
                    (let ((task (cdr (assoc label table))))
                      (and task (telperion--select-annotation task))))))
           (choice (completing-read "Task: " table nil t))
           (task (cdr (assoc choice table))))
      (unless task
        (user-error "No task selected"))
      (telperion-show task))))

(provide 'telperion)
;;; telperion.el ends here
