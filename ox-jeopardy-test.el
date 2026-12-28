;;; ox-jeopardy-test.el --- ERT tests for ox-jeopardy  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Musa Al-hassy

;;; Commentary:
;;
;; Run the full suite with:
;;
;;   emacs --batch -Q \
;;     --eval "(add-to-list 'load-path \".\")" \
;;     --eval "(add-to-list 'load-path (expand-file-name \"~/snap\"))" \
;;     --eval "(add-to-list 'load-path (expand-file-name \"~/js.el\"))" \
;;     --eval "(add-to-list 'load-path \
;;               (car (file-expand-wildcards \"~/.emacs.d/elpa/s-*/\")))" \
;;     --eval "(require 'ox-jeopardy)" \
;;     --load "ox-jeopardy-test.el" \
;;     --eval "(ert-run-tests-batch-and-exit)" 2>&1
;;
;; Test colour throughout: "firebrick" → #b22222
;; (confirmed present in color-name-rgb-alist in batch mode)

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'ox-jeopardy)
(require 's)
(require 'snap)

(snap-define-fixture deftest)

;;; ── upsert-color snapshot relation ──────────────────────────────────────────
;;
;; Each test is self-contained: ⟶ (U+27F6) marks the cursor position inside
;; :given and :expect.  The macro strips ⟶ from the string before inserting it
;; into the temp buffer; its byte-offset in the original string equals the
;; 0-based column at which the cursor is placed.
;;
;; `C-u C-x C-e' auto-fills :expect from the actual buffer-string after the
;; call — no hand-crafted expected strings needed.
;;
;; `(declare (indent defun))' is inherited from snap-define-relation, so the
;; generated `define-upsert-color-test' macro indents like a defun — the TODO
;; about making upsert-color-test indent correctly is satisfied here.

(snap-define-relation upsert-color (given colour expect)
  "After calling `upsert-color' with COLOUR mocked, the buffer equals EXPECT.

GIVEN and EXPECT are line strings with ⟶ (U+27F6) marking the cursor
position.  The marker is stripped before the line is inserted; its index
in the original string is the 0-based column offset.

`C-u C-x C-e' auto-fills :expect from the actual result."
  (let* ((cursor-char "⟶")
         (col  (or (string-search cursor-char given) 0))
         (line (replace-regexp-in-string cursor-char "" given)))
    (with-temp-buffer
      (insert line)
      (goto-char (+ (point-min) col))
      (cl-letf (((symbol-function 'read-color) (lambda (_) colour)))
        (upsert-color))
      (let ((actual (buffer-string)))
        (should (equal expect actual))
        (list :expect actual)))))

;;; ── Group A: cursor on the hex digits (inside the quoted token) ──────────────

(define-upsert-color-test "cursor on the first hex digit replaces the full phrase"
  :given   "              :modal-btn-hover  \"⟶#0044bb\"  ; medium blue"
  :colour  "firebrick"
  :expect  "              :modal-btn-hover  \"#b22222\"  ; firebrick")

(define-upsert-color-test "cursor on the last hex digit replaces the full phrase"
  :given   "              :modal-btn-hover  \"#0044b⟶b\"  ; medium blue"
  :colour  "firebrick"
  :expect  "              :modal-btn-hover  \"#b22222\"  ; firebrick")

;;; ── Group B: cursor in the comment tail (the originally reported bug) ────────

(define-upsert-color-test "THE BUG: cursor on first word of comment still replaces phrase"
  :given   "              :modal-btn-hover  \"#0044bb\"  ; ⟶medium blue"
  :colour  "firebrick"
  :expect  "              :modal-btn-hover  \"#b22222\"  ; firebrick")

(define-upsert-color-test "cursor on the final char of the comment still replaces phrase"
  :given   "              :modal-btn-hover  \"#0044bb\"  ; medium blu⟶e"
  :colour  "firebrick"
  :expect  "              :modal-btn-hover  \"#b22222\"  ; firebrick")

(define-upsert-color-test "cursor on the semicolon still replaces phrase"
  :given   "              :modal-btn-hover  \"#0044bb\"  ⟶; medium blue"
  :colour  "firebrick"
  :expect  "              :modal-btn-hover  \"#b22222\"  ; firebrick")

(define-upsert-color-test "cursor on the space before semicolon still replaces phrase"
  :given   "              :modal-btn-hover  \"#0044bb\" ⟶ ; medium blue"
  :colour  "firebrick"
  :expect  "              :modal-btn-hover  \"#b22222\"  ; firebrick")

;;; ── Group C: quoted X11 colour name (single-word) ────────────────────────────

(define-upsert-color-test "quoted X11 name 'gold' replaced; cursor on opening quote"
  :given   "                  :accent           ⟶\"gold\"     ; pure gold"
  :colour  "firebrick"
  :expect  "                  :accent           \"#b22222\"  ; firebrick")

(define-upsert-color-test "quoted X11 name 'white' replaced; cursor on 'w'"
  :given   "                  :text             \"⟶white\"   ; white"
  :colour  "firebrick"
  :expect  "                  :text             \"#b22222\"  ; firebrick")

;;; ── Group D: bare hex literal (no enclosing quotes) ─────────────────────────

(define-upsert-color-test "bare hex token replaced when cursor is on the #"
  :given   "                  :bg               ⟶#060CE9  ; saturated royal blue"
  :colour  "firebrick"
  :expect  "                  :bg               #b22222  ; firebrick")

(define-upsert-color-test "bare hex token replaced when cursor is in the comment"
  :given   "                  :bg               #060CE9  ; ⟶saturated royal blue"
  :colour  "firebrick"
  :expect  "                  :bg               #b22222  ; firebrick")

;;; ── Group E: fresh insert (no colour token at point) ─────────────────────────

(define-upsert-color-test "fresh insert at plain text inserts a quoted colour pair at point"
  :given   "hello ⟶world"
  :colour  "firebrick"
  :expect  "hello \"#b22222\"  ; firebrickworld")

;;; ── Group F: quoting-style preservation ──────────────────────────────────────

(define-upsert-color-test "replacing a quoted token preserves quoting style"
  :given   "  :border \"⟶#003087\"  ; deep navy blue"
  :colour  "firebrick"
  :expect  "  :border \"#b22222\"  ; firebrick")

(define-upsert-color-test "replacing a bare hex token preserves bare style"
  :given   "  :border ⟶#003087  ; deep navy blue"
  :colour  "firebrick"
  :expect  "  :border #b22222  ; firebrick")

(define-upsert-color-test "fresh insert with no existing token defaults to quoted style"
  :given   "hello ⟶world"
  :colour  "firebrick"
  :expect  "hello \"#b22222\"  ; firebrickworld")

;;; ── Group G: edge cases ──────────────────────────────────────────────────────

(define-upsert-color-test "two colours on one line: cursor on second replaces only second"
  :given   "  :k1 \"#ff0000\"  :k2 \"⟶#0000ff\"  ; blue"
  :colour  "firebrick"
  :expect  "  :k1 \"#ff0000\"  :k2 \"#b22222\"  ; firebrick")

(define-upsert-color-test "multi-word trailing comment is fully consumed"
  :given   "  :bg \"#111⟶111\"  ; slightly lighter near-black"
  :colour  "firebrick"
  :expect  "  :bg \"#b22222\"  ; firebrick")

(define-upsert-color-test "colour at end-of-line with no comment: nothing extra eaten"
  :given   "  :bg \"⟶#ffffff\""
  :colour  "firebrick"
  :expect  "  :bg \"#b22222\"  ; firebrick")

;;; ── Group H: multi-word X11 colour name in the quoted position ───────────────
;;
;; `color-name-rgb-alist' stores compact names only — "palegoldenrod" not
;; "pale goldenrod".  The valid-p check in `upsert-color--scan' calls
;; `assoc-string inner color-name-rgb-alist', which returns nil for spaced
;; names.  Compact spellings are recognised; spaced ones fall through to
;; fresh-insert (cursor position) rather than replacement.
;;
;; Group H pins both behaviours.  A forthcoming fix for the spaced-name case
;; will show up here as a deliberate :expect update.

(define-upsert-color-test "quoted compact name 'palegoldenrod' is recognised and replaced"
  :given   "  :modal-btn-hover  \"⟶palegoldenrod\"  ; warm yellow"
  :colour  "firebrick"
  :expect  "  :modal-btn-hover  \"#b22222\"  ; firebrick")

(define-upsert-color-test "quoted spaced name 'pale goldenrod' is not yet recognised — fresh-insert at cursor"
  :given   "  :modal-btn-hover  \"⟶pale goldenrod\"  ; warm yellow"
  :colour  "firebrick"
  :expect  "  :modal-btn-hover  \"\"#b22222\"  ; firebrickpale goldenrod\"  ; warm yellow")

(define-upsert-color-test "quoted compact name 'paleturquoise' is recognised and replaced"
  :given   "  :accent  \"⟶paleturquoise\"  ; cool light blue"
  :colour  "firebrick"
  :expect  "  :accent  \"#b22222\"  ; firebrick")

(define-upsert-color-test "quoted spaced name 'pale turquoise' is not yet recognised — fresh-insert at cursor"
  :given   "  :accent  \"⟶pale turquoise\"  ; cool light blue"
  :colour  "firebrick"
  :expect  "  :accent  \"\"#b22222\"  ; firebrickpale turquoise\"  ; cool light blue")

;;; ── Board snapshot infrastructure ─────────────────────────────────────────
;;
;; Why board-snapshot tests are worth it:
;;
;;   1. Regression safety: every structural change to `org-jeopardy--collect-data',
;;      the point-step logic, or preamble/footer detection shows immediately as a
;;      diff against the golden ASCII snapshot.
;;
;;   2. Cheap to write: `C-u C-x C-e' fills in :expect automatically from the
;;      actual computed value — we never hand-craft expected strings.
;;
;;   3. Readable failures: snap.el's [Show Diff] button in the ERT buffer shows a
;;      unified diff of expected vs actual ASCII boards.
;;
;;   4. Living documentation: each test's :given string is a self-contained,
;;      runnable org fixture that doubles as a spec for the input format.
;;
;;   5. No divergence risk: the ASCII renderer calls `org-jeopardy--board-data' —
;;      the same function `org-jeopardy--template' uses — so tests validate
;;      exactly the data the HTML page is built from.  The pipeline coverage:
;;        - #+title: parsing                                         ✓
;;        - Preamble prose detected before first headline            ✓
;;        - Category names extracted in order                        ✓
;;        - Point values auto-assigned at the configured step        ✓
;;        - Explicit :100: tags respected and sorted ascending       ✓
;;        - * footer excluded from grid, its prose in the bar        ✓
;;        - Correct column/row count                                 ✓
;;        - #+JEOPARDY_FOOTER_LAYOUT: controlling footer presence    ✓
;;        - :JEOPARDY_COLOR: silently ignored in structural output   ✓

(defvar jeopardy--board-data--captured nil
  "Temporary storage for the `info' plist captured during board-data extraction.
Used by `jeopardy--build-board-data' to intercept the export pipeline without
writing a file or running user hooks.")

(defun jeopardy--build-board-data (org-string)
  "Run the jeopardy export pipeline on ORG-STRING and return `org-jeopardy--board-data'.
Uses `cl-letf' to intercept `org-jeopardy--template', capturing the fully-wired
`info' plist before the HTML is generated.  No file is written; no hooks
that modify the current buffer are run."
  (with-temp-buffer
    (org-mode)
    (insert org-string)
    (setq jeopardy--board-data--captured nil)
    (cl-letf (((symbol-function 'org-jeopardy--template)
               (lambda (_contents info)
                 (setq jeopardy--board-data--captured
                       (org-jeopardy--board-data info))
                 "")))
      (org-export-as 'jeopardy nil nil nil))
    (or jeopardy--board-data--captured
        (error "jeopardy--build-board-data: template was never called"))))

(defun jeopardy--strip-html (html-string)
  "Strip all tags from HTML-STRING and decode the four entities ox-jeopardy emits.
Returns nil when HTML-STRING is nil, empty, or reduces to whitespace."
  (when (and html-string (not (string-empty-p html-string)))
    (let* ((s (replace-regexp-in-string "<[^>]*>" "" html-string))
           (s (replace-regexp-in-string "&amp;" "&" s))
           (s (replace-regexp-in-string "&lt;"  "<" s))
           (s (replace-regexp-in-string "&gt;"  ">" s))
           (trimmed (string-trim s)))
      (unless (string-empty-p trimmed) trimmed))))

(defun jeopardy--col-width (category)
  "Display width for CATEGORY's column.
= max(title character count, widest point-value digit count)."
  (let* ((title-w (length (or (jeopardy--strip-html (plist-get category :title)) "")))
         (cells   (plist-get category :cells))
         (pt-w    (if cells
                      (apply #'max
                             (mapcar (lambda (c)
                                       (length (number-to-string (plist-get c :points))))
                                     cells))
                    0)))
    (max title-w pt-w)))

(defun jeopardy--grid-total-width (categories)
  "Total character width of the ASCII grid for CATEGORIES.
Formula: 1 (leading |) + Σ over columns of (col-width + 3)
where the +3 accounts for the two padding spaces and the trailing |."
  (+ 1 (apply #'+ (mapcar (lambda (cat) (+ (jeopardy--col-width cat) 3))
                           categories))))

(defun jeopardy--ascii-box (text)
  "Render TEXT in an ASCII box:
  |------|
  | TEXT |
  |------|"
  (let* ((w   (length text))
         (bar (concat "|-" (make-string w ?-) "-|\n")))
    (concat bar (format "| %s |\n" text) bar)))

(defun jeopardy--ascii-grid (categories)
  "Render CATEGORIES as an org-table-style ASCII grid.
Category titles are left-aligned; point values are right-aligned."
  (let* ((col-widths (mapcar #'jeopardy--col-width categories))
         (sep-row
          (concat "|-"
                  (mapconcat (lambda (w) (make-string w ?-)) col-widths "-+-")
                  "-|\n"))
         (header-row
          (concat "| "
                  (mapconcat
                   (lambda (cat-w)
                     (format (format "%%-%ds" (cdr cat-w))
                             (or (jeopardy--strip-html (plist-get (car cat-w) :title)) "")))
                   (cl-mapcar #'cons categories col-widths)
                   " | ")
                  " |\n"))
         (max-rows (apply #'max (mapcar (lambda (c) (length (plist-get c :cells)))
                                        categories)))
         (point-rows
          (cl-loop for row from 1 to max-rows collect
                   (concat "| "
                           (mapconcat
                            (lambda (cat-w)
                              (let* ((cell (nth (1- row) (plist-get (car cat-w) :cells)))
                                     (w    (cdr cat-w)))
                                (if cell
                                    (format (format "%%%dd" w) (plist-get cell :points))
                                  (make-string w ? ))))
                            (cl-mapcar #'cons categories col-widths)
                            " | ")
                           " |\n"))))
    (concat sep-row header-row sep-row (apply #'concat point-rows) sep-row)))

(defun jeopardy--ascii-footer (layout n-teams footer-str)
  "Render the footer bar as a single bracketed line.
LAYOUT is the list of slot symbols.  N-TEAMS determines team entries.
FOOTER-STR is already-stripped plain text (or nil)."
  (let ((parts
         (delq nil
               (mapcar (lambda (slot)
                         (pcase slot
                           ('menu-button "Menu")
                           ('teams
                            (when (> n-teams 0)
                              (mapconcat (lambda (i) (format "Team ♯%d" i))
                                         (number-sequence 1 n-teams) ", ")))
                           ('footer-note
                            (when (and footer-str (not (string-empty-p footer-str)))
                              footer-str))
                           ('hide-button "Hide ▿")
                           ('theme-toggle "Theme ★")
                           (_ nil)))
                       layout))))
    (when parts
      (concat "[" (mapconcat #'identity parts " | ") "]\n"))))

(defun jeopardy--board-summary (org-string)
  "Return an ASCII rendition of the Jeopardy board described by ORG-STRING.

Calls `org-jeopardy--board-data' — the same data source `org-jeopardy--template'
uses — so there is no parallel parse-tree read and no divergence risk.

Layout (sections present only when the corresponding content is non-empty):

  |-----------------------|
  | Title                 |
  |-----------------------|
  | Preamble prose        |      ← omitted when no prose precedes first headline
  |-----------------------|
  #########################
  |---------+------------|
  | Cat A   | Cat B      |
  |---------+------------|
  |     100 |        100 |
  |     200 |        200 |
  |---------+------------|
  #########################      ← omitted when footer-layout is nil
  [Menu | Team ♯1, Team ♯2 | Footer prose | Hide ▿]

`:color' on categories is ignored — this is a structural, not visual, summary."
  (let* ((data       (jeopardy--build-board-data org-string))
         (title-str  (plist-get data :title))
         (preamble   (jeopardy--strip-html (plist-get data :preamble)))
         (footer-str (jeopardy--strip-html (plist-get data :footer)))
         (categories (plist-get data :categories))
         (layout     (plist-get data :layout))
         (n-teams    (plist-get data :n-teams)))
    (concat
     (jeopardy--ascii-box title-str)
     (when preamble (jeopardy--ascii-box preamble))
     (when categories
       (concat (make-string (jeopardy--grid-total-width categories) ?#) "\n"
               (jeopardy--ascii-grid categories)))
     (when (and categories layout)
       (concat (make-string (jeopardy--grid-total-width categories) ?#) "\n"))
     (when layout
       (jeopardy--ascii-footer layout n-teams footer-str)))))

;;; ── Relation declaration ───────────────────────────────────────────────────

(snap-define-relation jeopardy-board (given expect)
  "The ASCII board summary of the org document GIVEN equals EXPECT.

GIVEN is a raw org string (suitable for `insert' in a temp buffer).
EXPECT is the multi-line ASCII rendition produced by `jeopardy--board-summary'.
A leading newline in EXPECT is stripped before comparison, so snapshots may
open with a bare newline for readability:

  :expect \"
|---------|
| Step 50 |
\"

`C-u C-x C-e' auto-fills :expect from the actual computed value."
  (let* ((actual  (jeopardy--board-summary given))
         (expect* (string-remove-prefix "\n" (or expect ""))))
    (should (equal expect* actual))
    (list :expect (concat "\n" actual))))

;;; ── Board snapshot tests ───────────────────────────────────────────────────
;;
;; The `jeopardy-board' relation runs the full export pipeline and renders an
;; ASCII summary —structural and data-level, not visual.  For board-data plist
;; keys that are invisible in ASCII (`:theme', `:home-label', etc.) we use the
;; companion `jeopardy-data' relation defined below the board tests.

(define-jeopardy-board-test "basic 2×2 board with preamble and footer"
    [jeopardy-board basic]
  :given "#+title: My Awesome Jeopardy
#+JEOPARDY_DEFAULT_TEAMS: 2

Learn & Grow!

* Topic A

** Question A-1

Answer A-1.

** Question A-2

Answer A-2.

* Topic B

** Question B-1

Answer B-1.

** Question B-2

Answer B-2.

* Footer

Bye!
"
  :expect "
|---------------------|
| My Awesome Jeopardy |
|---------------------|
|---------------|
| Learn & Grow! |
|---------------|
#####################
|---------+---------|
| Topic A | Topic B |
|---------+---------|
|     100 |     100 |
|     200 |     200 |
|---------+---------|
#####################
[Menu | Team ♯1, Team ♯2 | Bye! | Hide ▿]
")

(define-jeopardy-board-test "no preamble box when prose is absent"
    [jeopardy-board no-preamble]
  :given "#+title: Bare Board
#+JEOPARDY_DEFAULT_TEAMS: 2

* Science

** What is H2O?

Water.

** What force pulls objects down?

Gravity.

* Math

** What is 2+2?

Four.

** What is 3x3?

Nine.

* footer

The end.
"
  :expect "
|------------|
| Bare Board |
|------------|
##################
|---------+------|
| Science | Math |
|---------+------|
|     100 |  100 |
|     200 |  200 |
|---------+------|
##################
[Menu | Team ♯1, Team ♯2 | The end. | Hide ▿]
")

(define-jeopardy-board-test "no footer bar when JEOPARDY_FOOTER_LAYOUT is empty"
    [jeopardy-board no-footer]
  :given "#+title: No Footer Game
#+JEOPARDY_FOOTER_LAYOUT:

* Animals

** What says moo?

Cow.

** What has a trunk?

Elephant.

* Plants

** What is green?

Leaf.

** What do trees produce?

Oxygen.
"
  :expect "
|----------------|
| No Footer Game |
|----------------|
####################
|---------+--------|
| Animals | Plants |
|---------+--------|
|     100 |    100 |
|     200 |    200 |
|---------+--------|
")

(define-jeopardy-board-test "explicit point tags are sorted ascending"
    [jeopardy-board explicit-points]
  :given "#+title: Tagged Points
#+JEOPARDY_DEFAULT_TEAMS: 2

* History

** Hard question :500:

Answer H.

** Easy question :100:

Answer E.

** Medium question :250:

Answer M.

* footer

Done.
"
  :expect "
|---------------|
| Tagged Points |
|---------------|
###########
|---------|
| History |
|---------|
|     100 |
|     250 |
|     500 |
|---------|
###########
[Menu | Team ♯1, Team ♯2 | Done. | Hide ▿]
")

(define-jeopardy-board-test "custom point step 50 applies to auto-assigned values"
  [jeopardy-board point-step]
  :given "#+title: Step 50
#+JEOPARDY_POINT_STEP: 50
#+JEOPARDY_DEFAULT_TEAMS: 2

* Trivia

** Clue one

Answer 1.

** Clue two

Answer 2.

** Clue three

Answer 3.

* footer

Step game.
"
  :expect "
|---------|
| Step 50 |
|---------|
##########
|--------|
| Trivia |
|--------|
|     50 |
|    100 |
|    150 |
|--------|
##########
[Menu | Team ♯1, Team ♯2 | Step game. | Hide ▿]
")


(define-jeopardy-board-test "three-category board renders correct column widths"
  [jeopardy-board three-categories]
  :given "#+title: Triple Board
#+JEOPARDY_DEFAULT_TEAMS: 2

Warmup round.

* Science

** Clue S1 :100:

A.

** Clue S2 :200:

B.

* History

** Clue H1 :100:

C.

** Clue H2 :200:

D.

* Geography

** Clue G1 :100:

E.

** Clue G2 :200:

F.

* footer

Three columns!
"
  :expect "
|--------------|
| Triple Board |
|--------------|
|---------------|
| Warmup round. |
|---------------|
#################################
|---------+---------+-----------|
| Science | History | Geography |
|---------+---------+-----------|
|     100 |     100 |       100 |
|     200 |     200 |       200 |
|---------+---------+-----------|
#################################
[Menu | Team ♯1, Team ♯2 | Three columns! | Hide ▿]
")

;;; ── Group I: #+JEOPARDY_DEFAULT_TEAMS ───────────────────────────────────────

(define-jeopardy-board-test "JEOPARDY_DEFAULT_TEAMS: 1 → footer shows one team tile"
  :given "#+title: Solo
#+JEOPARDY_DEFAULT_TEAMS: 1

* Science

** Q1

A1.

** Q2

A2.
"
  :expect "
|------|
| Solo |
|------|
###########
|---------|
| Science |
|---------|
|     100 |
|     200 |
|---------|
###########
[Menu | Team ♯1 | Hide ▿]
")

(define-jeopardy-board-test "JEOPARDY_DEFAULT_TEAMS: 4 → footer shows four team tiles"
  :given "#+title: Quad
#+JEOPARDY_DEFAULT_TEAMS: 4

* History

** Q1

A1.

** Q2

A2.
"
  :expect "
|------|
| Quad |
|------|
###########
|---------|
| History |
|---------|
|     100 |
|     200 |
|---------|
###########
[Menu | Team ♯1, Team ♯2, Team ♯3, Team ♯4 | Hide ▿]
")

;;; ── Group J: #+JEOPARDY_FOOTER_LAYOUT slot ordering ─────────────────────────

(define-jeopardy-board-test "JEOPARDY_FOOTER_LAYOUT: hide-button menu-button → reversed order"
  :given "#+title: Reversed Footer
#+JEOPARDY_DEFAULT_TEAMS: 2
#+JEOPARDY_FOOTER_LAYOUT: hide-button menu-button

* Science

** Q1

A1.
"
  :expect "
|-----------------|
| Reversed Footer |
|-----------------|
###########
|---------|
| Science |
|---------|
|     100 |
|---------|
###########
[Hide ▿ | Menu]
")

(define-jeopardy-board-test "JEOPARDY_FOOTER_LAYOUT: theme-toggle teams → theme button before tiles"
  :given "#+title: Themed
#+JEOPARDY_DEFAULT_TEAMS: 2
#+JEOPARDY_FOOTER_LAYOUT: theme-toggle teams

* Math

** Q1

A1.
"
  :expect "
|--------|
| Themed |
|--------|
########
|------|
| Math |
|------|
|  100 |
|------|
########
[Theme ★ | Team ♯1, Team ♯2]
")

(define-jeopardy-board-test "JEOPARDY_FOOTER_LAYOUT: footer-note only → prose without team tiles"
  :given "#+title: Note Only
#+JEOPARDY_DEFAULT_TEAMS: 2
#+JEOPARDY_FOOTER_LAYOUT: footer-note

* Science

** Q1

A1.

* footer

Good luck!
"
  :expect "
|-----------|
| Note Only |
|-----------|
###########
|---------|
| Science |
|---------|
|     100 |
|---------|
###########
[Good luck!]
")

;;; ── Group K: #+JEOPARDY_HEADER and #+JEOPARDY_FOOTER keyword overrides ───────

(define-jeopardy-board-test "JEOPARDY_HEADER overrides in-file preamble prose"
  :given "#+title: Override Test
#+JEOPARDY_DEFAULT_TEAMS: 2
#+JEOPARDY_HEADER: Keyword header

In-file prose that should be ignored.

* Math

** Q1

A1.
"
  :expect "
|---------------|
| Override Test |
|---------------|
|----------------|
| Keyword header |
|----------------|
########
|------|
| Math |
|------|
|  100 |
|------|
########
[Menu | Team ♯1, Team ♯2 | Hide ▿]
")

(define-jeopardy-board-test "JEOPARDY_FOOTER overrides footer-headline prose"
  :given "#+title: Footer Override
#+JEOPARDY_DEFAULT_TEAMS: 2
#+JEOPARDY_FOOTER: Keyword note

* Math

** Q1

A1.

* footer

Ignored headline body.
"
  :expect "
|-----------------|
| Footer Override |
|-----------------|
########
|------|
| Math |
|------|
|  100 |
|------|
########
[Menu | Team ♯1, Team ♯2 | Keyword note | Hide ▿]
")

;;; ── Group L: per-headline :JEOPARDY_POINTS: property drawer ─────────────────

(define-jeopardy-board-test "JEOPARDY_POINTS property drawer overrides positional default"
  :given "#+title: Property Points

* Science

** Easy question
:PROPERTIES:
:JEOPARDY_POINTS: 400
:END:

The answer.

** Hard question
:PROPERTIES:
:JEOPARDY_POINTS: 800
:END:

The answer.
"
  :expect "
|-----------------|
| Property Points |
|-----------------|
###########
|---------|
| Science |
|---------|
|     400 |
|     800 |
|---------|
###########
[Menu | Team ♯1, Team ♯2, Team ♯3 | Hide ▿]
")

(define-jeopardy-board-test "mix of tag, JEOPARDY_POINTS, and auto-assigned clues sorts ascending"
  :given "#+title: Mixed Points

* Mixed

** Tagged clue                                                         :200:

A.

** Property clue
:PROPERTIES:
:JEOPARDY_POINTS: 350
:END:

B.

** Auto clue

C.
"
  :expect "
|--------------|
| Mixed Points |
|--------------|
#########
|-------|
| Mixed |
|-------|
|   200 |
|   300 |
|   350 |
|-------|
#########
[Menu | Team ♯1, Team ♯2, Team ♯3 | Hide ▿]
")

;;; ── Group M: use_body tag ────────────────────────────────────────────────────

(define-jeopardy-board-test "use_body tag: body split on --- gives correct point value"
  :given "#+title: Use Body Board

* Trivia

** What colour is the sky?                                        :use_body:

Blue.

---

The sky is blue.

** What is 2+2?                                                   :use_body:

Four.

---

The answer is four.
"
  :expect "
|----------------|
| Use Body Board |
|----------------|
##########
|--------|
| Trivia |
|--------|
|    100 |
|    200 |
|--------|
##########
[Menu | Team ♯1, Team ♯2, Team ♯3 | Hide ▿]
")

;;; ── Group N: degenerate / edge boards ───────────────────────────────────────

(define-jeopardy-board-test "single category, single clue renders without error"
  :given "#+title: Minimal

* Only

** Solo clue

Solo answer.
"
  :expect "
|---------|
| Minimal |
|---------|
########
|------|
| Only |
|------|
|  100 |
|------|
########
[Menu | Team ♯1, Team ♯2, Team ♯3 | Hide ▿]
")

(define-jeopardy-board-test "no #+title: defaults to \"Jeopardy\""
  :given "* Science

** Q1

A1.
"
  :expect "
|----------|
| Jeopardy |
|----------|
###########
|---------|
| Science |
|---------|
|     100 |
|---------|
###########
[Menu | Team ♯1, Team ♯2, Team ♯3 | Hide ▿]
")

(define-jeopardy-board-test "category named \"Footer\" (case-insensitive) is excluded from grid"
  :given "#+title: Footer Exclusion
#+JEOPARDY_DEFAULT_TEAMS: 2

* Science

** Q1

A1.

* Footer

This is the reserved footer headline.
"
  :expect "
|------------------|
| Footer Exclusion |
|------------------|
###########
|---------|
| Science |
|---------|
|     100 |
|---------|
###########
[Menu | Team ♯1, Team ♯2 | This is the reserved footer headline. | Hide ▿]
")

(define-jeopardy-board-test "category named \"jeopardy-footer\" is excluded; body appears in footer bar"
  :given "#+title: Named Footer
#+JEOPARDY_DEFAULT_TEAMS: 2

* Science

** Q1

A1.

* jeopardy-footer

Official footer note.
"
  :expect "
|--------------|
| Named Footer |
|--------------|
###########
|---------|
| Science |
|---------|
|     100 |
|---------|
###########
[Menu | Team ♯1, Team ♯2 | Official footer note. | Hide ▿]
")

;;; ── jeopardy-data relation ───────────────────────────────────────────────────
;;
;; For board-data plist keys that the ASCII summary does not render
;; (`:theme', `:font-family', `:home-label', `:reveal-label', `:max-teams',
;; `:cycle-themes', `:focus-style'), we compare the raw plist value directly.
;;
;; Run with: M-x ert RET (tag jeopardy-data) RET

(snap-define-relation jeopardy-data (given key expect)
  "The value of KEY in `org-jeopardy--board-data' for the org document GIVEN
equals EXPECT.

GIVEN is a raw org string.  KEY is a plist keyword (e.g. `:theme').
EXPECT is the Lisp value stored under that key.

`C-u C-x C-e' auto-fills :expect from the actual value."
  (let* ((data   (jeopardy--build-board-data given))
         (actual (plist-get data key)))
    (should (equal expect actual))
    (list :expect actual)))

;;; ── Group O: #+JEOPARDY_... keyword → board-data plist passthrough ───────────

(define-jeopardy-data-test "JEOPARDY_THEME: dark → :theme is \"dark\""
  :given "#+title: T
#+JEOPARDY_THEME: dark

* Science

** Q1

A1.
"
  :key    :theme
  :expect "dark")

(define-jeopardy-data-test "JEOPARDY_FONT_FAMILY: monospace → :font-family is \"monospace\""
  :given "#+title: T
#+JEOPARDY_FONT_FAMILY: monospace

* Science

** Q1

A1.
"
  :key    :font-family
  :expect "monospace")

(define-jeopardy-data-test "JEOPARDY_HOME_LABEL: Dismiss → :home-label is \"Dismiss\""
  :given "#+title: T
#+JEOPARDY_HOME_LABEL: Dismiss

* Science

** Q1

A1.
"
  :key    :home-label
  :expect "Dismiss")

(define-jeopardy-data-test "JEOPARDY_REVEAL_LABEL: Show Answer → :reveal-label is \"Show Answer\""
  :given "#+title: T
#+JEOPARDY_REVEAL_LABEL: Show Answer

* Science

** Q1

A1.
"
  :key    :reveal-label
  :expect "Show Answer")

(define-jeopardy-data-test "JEOPARDY_MAX_TEAMS: 2 → :max-teams is 2"
  :given "#+title: T
#+JEOPARDY_MAX_TEAMS: 2

* Science

** Q1

A1.
"
  :key    :max-teams
  :expect 2)

(define-jeopardy-data-test "JEOPARDY_CYCLE_THEMES: dark light → :cycle-themes is (\"dark\" \"light\")"
  :given "#+title: T
#+JEOPARDY_THEME: dark
#+JEOPARDY_CYCLE_THEMES: dark light

* Science

** Q1

A1.
"
  :key    :cycle-themes
  :expect ("dark" "light"))

(define-jeopardy-data-test "JEOPARDY_FOCUS_STYLE: outline: none → :focus-style is \"outline: none\""
  :given "#+title: T
#+JEOPARDY_FOCUS_STYLE: outline: none

* Science

** Q1

A1.
"
  :key    :focus-style
  :expect "outline: none")

;;; ── Group P: aria-labels track the customizable button labels ────────────────
;;
;; The `jeopardy-data' tests (Group O) only verify that the board-data plist
;; carries the right values.  These tests go one level deeper: they run the
;; full export pipeline and confirm the aria-label attributes in the generated
;; HTML actually contain the customised text.  Plain `ert-deftest' forms are
;; appropriate here ---we are asserting substring presence in a large string,
;; not comparing structured values, so snap's diff/fill machinery adds nothing.

(defun jeopardy--export-to-string (org-string)
  "Run the jeopardy exporter on ORG-STRING; return the full HTML string."
  (with-temp-buffer
    (org-mode)
    (insert org-string)
    (org-export-as 'jeopardy nil nil nil)))

(ert-deftest jeopardy-aria-label-default-home ()
  "Default home-label \"Home\" appears verbatim in continue-button aria-label."
  (let ((html (jeopardy--export-to-string "#+title: T\n\n* S\n\n** Q\n\nA.\n")))
    (should (string-match-p "aria-label=\"Home (Escape)\"" html))))

(ert-deftest jeopardy-aria-label-custom-home ()
  "Custom #+JEOPARDY_HOME_LABEL appears in continue-button aria-label."
  (let ((html (jeopardy--export-to-string
               "#+title: T\n#+JEOPARDY_HOME_LABEL: Dismiss\n\n* S\n\n** Q\n\nA.\n")))
    (should (string-match-p "aria-label=\"Dismiss (Escape)\"" html))))

(ert-deftest jeopardy-aria-label-default-reveal ()
  "Default reveal-label \"Reveal Response\" appears in answer-button aria-label."
  (let ((html (jeopardy--export-to-string "#+title: T\n\n* S\n\n** Q\n\nA.\n")))
    (should (string-match-p "aria-label=\"Reveal Response (Spacebar)\"" html))))

(ert-deftest jeopardy-aria-label-custom-reveal ()
  "Custom #+JEOPARDY_REVEAL_LABEL appears in answer-button aria-label."
  (let ((html (jeopardy--export-to-string
               "#+title: T\n#+JEOPARDY_REVEAL_LABEL: Show Answer\n\n* S\n\n** Q\n\nA.\n")))
    (should (string-match-p "aria-label=\"Show Answer (Spacebar)\"" html))))

;;; ── Group Q: print view ──────────────────────────────────────────────────
;;
;; The print button, #print-view div, supporting CSS, and JS entry-point are
;; all baked into the generated HTML by the template.  We verify their
;; presence with plain ert-deftest forms ---substring search against the full
;; export output, matching Group P's approach.

(ert-deftest jeopardy-print-btn-element-present ()
  "Generated HTML contains the #print-btn button element."
  (let ((html (jeopardy--export-to-string "#+title: T\n\n* S\n\n** Q\n\nA.\n")))
    (should (string-search "id=\"print-btn\"" html))))

(ert-deftest jeopardy-print-view-container-present ()
  "Generated HTML contains the empty #print-view container div."
  (let ((html (jeopardy--export-to-string "#+title: T\n\n* S\n\n** Q\n\nA.\n")))
    (should (string-search "id=\"print-view\"" html))))

(ert-deftest jeopardy-print-css-media-query-present ()
  "The @media print CSS block is inlined into the generated HTML."
  (let ((html (jeopardy--export-to-string "#+title: T\n\n* S\n\n** Q\n\nA.\n")))
    (should (string-search "@media print" html))))

(ert-deftest jeopardy-print-with-answers-checkbox-present ()
  "Generated HTML contains the #print-with-answers checkbox."
  (let ((html (jeopardy--export-to-string "#+title: T\n\n* S\n\n** Q\n\nA.\n")))
    (should (string-search "id=\"print-with-answers\"" html))))

(ert-deftest jeopardy-print-with-answers-label-present ()
  "Generated HTML contains the visible \"With answers\" label text."
  (let ((html (jeopardy--export-to-string "#+title: T\n\n* S\n\n** Q\n\nA.\n")))
    (should (string-search "With answers" html))))

(ert-deftest jeopardy-dash-before-markup ()
  "A `---' directly before markup is an em-dash, as it is before plain text."
  (let ((html (jeopardy--export-to-string "#+title: T\n\n* S\n\n** Q\n\nOne ---/two/ and three ---four.\n")))
    (should (string-match-p "One &#x2014;<i>two</i> and three \\(?:&mdash;\\|&#x2014;\\)four\\." html))))

;;; ── Group R: JavaScript runtime tests ───────────────────────────────────────
;;
;; Shells out to `node ox-jeopardy-tests.js' and fails the ERT test if any JS test fails.
;; The TAP output from `node:test' exits with code 0 on all pass, code 1 on
;; any failure ---so the integer exit code is the primary signal.  We also scan
;; for `not ok' lines as a belt-and-suspenders check.
;;
;; Run just this group:
;;   M-x ert RET ox-jeopardy-js-tests RET
;;
;; Or include it in the full batch invocation at the top of this file.

(ert-deftest ox-jeopardy-js-tests ()
  "Run ox-jeopardy-tests.js under Node; fail if exit code ≠ 0 or output has `not ok'."
  (let* ((dir (file-name-directory
                (or load-file-name buffer-file-name default-directory)))
         (tests-file (expand-file-name "ox-jeopardy-tests.js" dir))
         (buf  (generate-new-buffer " *ox-jeopardy-js-output*"))
         (code (call-process "node" nil buf nil tests-file))
         (out  (with-current-buffer buf (buffer-string))))
    (kill-buffer buf)
    (should (= code 0))
    (should-not (string-match-p "^not ok" out))))
