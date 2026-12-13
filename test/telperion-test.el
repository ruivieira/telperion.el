;;; telperion-test.el --- Tests for telperion  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Rui Vieira

;; Author: Rui Vieira <ruidevieira@googlemail.com>

;;; Commentary:

;; ERT tests for telperion.el.  Every test runs against an isolated
;; temporary Taskwarrior database (via the TASKRC environment
;; variable), so the suite never touches ~/.task.
;;
;; Run with:
;;
;;   emacs --batch -L . -l test/telperion-test.el \
;;     -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'telperion)

(defmacro telperion-test--with-taskwarrior (&rest body)
  "Run BODY with an isolated Taskwarrior database in a temp dir.
The directory and TASKRC are cleaned up afterwards.  BODY can
seed tasks with `telperion--call'."
  (declare (indent 0) (debug t))
  `(let* ((dir (make-temp-file "telperion-test" t))
          (taskrc (expand-file-name "taskrc" dir))
          (process-environment (copy-sequence process-environment)))
     (with-temp-file taskrc
       (insert (format "data.location=%s\nconfirmation=off\n" dir)))
     (setenv "TASKRC" taskrc)
     (unwind-protect
         (progn ,@body)
       (setenv "TASKRC" nil)
       (delete-directory dir t))))

(defun telperion-test--seed (&rest descriptions)
  "Add one task per string in DESCRIPTIONS to the current test DB."
  (dolist (description descriptions)
    (telperion--call "add" description)))

;;;; Dates

(ert-deftest telperion-test-format-date ()
  "Taskwarrior timestamps render as YYYY-MM-DD."
  (should (equal (telperion--format-date "20261210T000000Z") "2026-12-10"))
  (should-not (telperion--format-date nil))
  (should-not (telperion--format-date "not-a-date")))

(ert-deftest telperion-test-overdue-p ()
  "Past dates are overdue, future dates are not."
  (should (telperion--overdue-p "20200101T000000Z"))
  (should-not (telperion--overdue-p "29990101T000000Z"))
  (should-not (telperion--overdue-p nil)))

(ert-deftest telperion-test-due-soon-p ()
  "Dates within the soon window are due soon, later ones are not."
  (let ((soon (format-time-string "%Y%m%dT000000Z"
                                  (+ (float-time) (* 86400 2))))
        (later (format-time-string "%Y%m%dT000000Z"
                                   (+ (float-time) (* 86400 30)))))
    (should (telperion--due-soon-p soon))
    (should-not (telperion--due-soon-p later))
    (should-not (telperion--due-soon-p nil))))

;;;; Export parsing

(ert-deftest telperion-test-tasks-parsed-as-alists ()
  "Export yields alists with symbol keys and the expected fields."
  (telperion-test--with-taskwarrior
    (telperion-test--seed "write tests")
    (let ((tasks (telperion-tasks)))
      (should (= (length tasks) 1))
      (let ((task (car tasks)))
        (should (symbolp (caar task)))
        (should (equal (alist-get 'description task) "write tests"))
        (should (stringp (alist-get 'uuid task)))
        (should (equal (alist-get 'status task) "pending"))))))

(ert-deftest telperion-test-tasks-empty-db ()
  "An empty database yields nil, not an error."
  (telperion-test--with-taskwarrior
    (should-not (telperion-tasks))))

(ert-deftest telperion-test-tasks-filter ()
  "Filters narrow the exported set."
  (telperion-test--with-taskwarrior
    (telperion--call "add" "alpha" "project:one")
    (telperion--call "add" "beta" "project:two")
    (let ((tasks (telperion-tasks '("project:one"))))
      (should (= (length tasks) 1))
      (should (equal (alist-get 'description (car tasks)) "alpha")))))

;;;; Commands

(ert-deftest telperion-test-add-command ()
  "`telperion-add' creates a task visible to `telperion-tasks'."
  (telperion-test--with-taskwarrior
    (telperion-add "buy milk")
    (let ((task (car (telperion-tasks))))
      (should (equal (alist-get 'description task) "buy milk")))))

(ert-deftest telperion-test-add-with-project ()
  "`telperion-add' with a PROJECT files the task accordingly."
  (telperion-test--with-taskwarrior
    (telperion-add "ship it" "release")
    (should (equal (alist-get 'project (car (telperion-tasks))) "release"))))

(ert-deftest telperion-test-add-rejects-empty-description ()
  "An empty description signals `user-error'."
  (telperion-test--with-taskwarrior
    (should-error (telperion-add "") :type 'user-error)))

(ert-deftest telperion-test-done-removes-task ()
  "`telperion-done' moves the task out of the pending list."
  (telperion-test--with-taskwarrior
    (telperion-test--seed "finish me")
    (with-current-buffer (get-buffer-create "*telperion-test*")
      (unwind-protect
          (progn
            (telperion-list-mode)
            (tabulated-list-print)
            (goto-char (point-min))
            (should (string-match-p "finish me" (buffer-string)))
            (telperion-done)
            (should-not (string-match-p "finish me" (buffer-string)))
            (should-not (telperion-tasks)))
        (kill-buffer (current-buffer))))))

(ert-deftest telperion-test-annotate-adds-note ()
  "`telperion-annotate' attaches an annotation to the task."
  (telperion-test--with-taskwarrior
    (telperion-test--seed "note target")
    (with-current-buffer (get-buffer-create "*telperion-test*")
      (unwind-protect
          (progn
            (telperion-list-mode)
            (tabulated-list-print)
            (goto-char (point-min))
            (telperion-annotate "hello context")
            (let ((annotations
                   (alist-get 'annotations (car (telperion-tasks)))))
              (should (= (length annotations) 1))
              (should (equal (alist-get 'description (car annotations))
                             "hello context"))))
        (kill-buffer (current-buffer))))))

(ert-deftest telperion-test-start-stop ()
  "`telperion-start' and `telperion-stop' toggle the start field."
  (telperion-test--with-taskwarrior
    (telperion-test--seed "track me")
    (with-current-buffer (get-buffer-create "*telperion-test*")
      (unwind-protect
          (progn
            (telperion-list-mode)
            (tabulated-list-print)
            (goto-char (point-min))
            (telperion-start)
            (should (alist-get 'start (car (telperion-tasks))))
            (telperion-stop)
            (should-not (alist-get 'start (car (telperion-tasks)))))
        (kill-buffer (current-buffer))))))

;;;; List buffer

(ert-deftest telperion-test-list-buffer-renders-tasks ()
  "The list buffer shows id, description, project and tags."
  (telperion-test--with-taskwarrior
    (telperion--call "add" "rendered task" "project:demo" "+tagged")
    (with-current-buffer (get-buffer-create "*telperion-test*")
      (unwind-protect
          (progn
            (telperion-list-mode)
            (tabulated-list-print)
            (let ((text (buffer-string)))
              (should (string-match-p "rendered task" text))
              (should (string-match-p "demo" text))
              (should (string-match-p "tagged" text))))
        (kill-buffer (current-buffer))))))

(ert-deftest telperion-test-show-inserts-details ()
  "`telperion-show' renders description, uuid and status."
  (telperion-test--with-taskwarrior
    (telperion-test--seed "detail target")
    (with-current-buffer (get-buffer-create "*telperion-test*")
      (unwind-protect
          (progn
            (telperion-list-mode)
            (tabulated-list-print)
            (goto-char (point-min))
            (telperion-show)
            (with-current-buffer "*telperion task*"
              (let ((text (buffer-string)))
                (should (string-match-p "detail target" text))
                (should (string-match-p "uuid" text))
                (should (string-match-p "pending" text)))
              (kill-buffer)))
        (kill-buffer "*telperion-test*")))))

(ert-deftest telperion-test-operations-outside-buffer-error ()
  "Point commands outside the list buffer signal `user-error'."
  (with-temp-buffer
    (should-error (telperion-done) :type 'user-error)
    (should-error (telperion-refresh) :type 'user-error)))

;;;; Error handling

(ert-deftest telperion-test-missing-program-errors ()
  "A missing taskwarrior binary signals `user-error'."
  (let ((telperion-program "telperion-no-such-binary"))
    (should-error (telperion-tasks) :type 'user-error)))

(provide 'telperion-test)
;;; telperion-test.el ends here
