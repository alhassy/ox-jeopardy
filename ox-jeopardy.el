;;; ox-jeopardy.el --- Org-mode exporter → playable Jeopardy HTML  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Musa Al-hassy
;; Author: Musa Al-hassy <alhassy@gmail.com>
;; Version: 0.2.0
;; Package-Requires: ((emacs "28.1") (org "9.4"))
;; Keywords: outlines, hypermedia, games
;; URL: https://github.com/alhassy/ox-jeopardy

;;; Commentary:
;;
;; An Org-mode export backend that turns a structured Org file into a
;; self-contained, playable Jeopardy HTML page — no server, no CDN, no
;; external dependencies.
;;
;; Input format:
;;
;;   * Category Title
;;
;;   ** Clue text shown to players :100:
;;
;;   Correct response text revealed after pressing Spacebar
;;
;;   ** Another clue :200:
;;
;;   Another response
;;
;; Level-1 headlines  →  column headers (categories).
;; Level-2 headlines  →  individual clue cells:
;;   - headline title = the "answer" (read aloud by the host)
;;   - headline body  = the "question" (revealed on demand)
;;   - headline tag   = point value (:100:, :200:, …)
;;
;; Customization — three tiers:
;;   1. Global defcustoms  (M-x customize-group RET org-export-jeopardy)
;;   2. Per-file keywords  (#+JEOPARDY_THEME: dark)
;;   3. Per-headline props (:JEOPARDY_COLOR: #1a5c1a on a category headline)
;;
;; Usage:
;;   M-x org-jeopardy-export-to-html     (write .html file)
;;   M-x org-jeopardy-export-and-open    (write and open in browser)
;;   C-c C-e j j                         (via the export dispatcher)
;;
;;; Code:

(require 'ox)
(require 'ox-html)
(require 'cl-lib)
(require 'color)

;;; -----------------------------------------------------------------------
;;; Type aliases (pseudo-notation used throughout docstrings)
;;; -----------------------------------------------------------------------
;;
;; The types below are informal names used in signatures.  Emacs Lisp has
;; no enforced type system, but naming them here makes every function
;; signature self-documenting.
;;
;;   Theme-Name   ≡  string          e.g. "classic", "dark", "light"
;;   Hex-Color    ≡  string          "#rrggbb" (lowercase, 7 chars)
;;   Color        ≡  string          Hex-Color | Emacs/X11 color name
;;   Theme-Plist  ≡  plist           (:icon … :bg … :text … …)
;;   Cell-Plist   ≡  plist           (:points integer :answer string :question string)
;;   Category-Plist ≡ plist          (:title string :color Color|nil :cells (list Cell-Plist))
;;   Board-Data   ≡  plist           (see `org-jeopardy--board-data')
;;   Info         ≡  plist           org-export communication plist
;;   Bounds-Plist ≡  plist           (:start integer :end integer :quoted bool)

;;; -----------------------------------------------------------------------
;;; Customization group & defcustoms
;;; -----------------------------------------------------------------------

(defgroup org-export-jeopardy nil
  "Options for exporting Org files to playable Jeopardy HTML pages."
  :tag "Org Export Jeopardy"
  :group 'org-export)

(defcustom org-jeopardy-theme "classic"
  "Colour palette for the exported Jeopardy board.
Built-in values: \"classic\" (Jeopardy blue + gold), \"dark\" (near-black +
amber), \"light\" (off-white + navy).  Any other string is looked up via
`org-jeopardy--css-palette'; add entries there to define custom themes.
Override per-file with #+JEOPARDY_THEME:."
  :group 'org-export-jeopardy
  :type '(choice (const "classic")
                 (const "dark")
                 (const "light")
                 (string :tag "Custom theme name")))

(defcustom org-jeopardy-font-family "'Arial Black', 'Impact', sans-serif"
  "CSS font-family stack for the exported page.
Override per-file with #+JEOPARDY_FONT_FAMILY:."
  :group 'org-export-jeopardy
  :type 'string)

(defcustom org-jeopardy-default-teams 3
  "Number of teams pre-selected in the start-menu dropdown.
Override per-file with #+JEOPARDY_DEFAULT_TEAMS:."
  :group 'org-export-jeopardy
  :type 'integer)

(defcustom org-jeopardy-max-teams 6
  "Highest team count offered in the start-menu dropdown.
Override per-file with #+JEOPARDY_MAX_TEAMS:."
  :group 'org-export-jeopardy
  :type 'integer)

(defcustom org-jeopardy-point-step 100
  "Point increment used when a clue has no numeric tag and no JEOPARDY_POINTS property.
The first clue in a category gets 1×step, the second 2×step, etc.
Override per-file with #+JEOPARDY_POINT_STEP:."
  :group 'org-export-jeopardy
  :type 'integer)

(defcustom org-jeopardy-home-label "Home"
  "Label on the \"close modal\" button shown during a clue.
Override per-file with #+JEOPARDY_HOME_LABEL:."
  :group 'org-export-jeopardy
  :type 'string)

(defcustom org-jeopardy-reveal-label "Reveal Response"
  "Label on the \"reveal answer\" button shown during a clue.
Override per-file with #+JEOPARDY_REVEAL_LABEL:."
  :group 'org-export-jeopardy
  :type 'string)

(defcustom org-jeopardy-focus-style
  "outline: 4px solid #ffffff; outline-offset: -4px; box-shadow: inset 0 0 0 4px #ffffff, 0 0 12px 4px rgba(255,255,255,0.6);"
  "CSS declaration(s) applied to `.grid-cell:focus'.
The default is a bright white inset outline with a soft outer glow — clearly
visible against any of the built-in themes and easy to follow during keyboard
navigation.  Set to any valid CSS property string, or to an empty string to
revert to the browser's native focus ring.
Override per-file with #+JEOPARDY_FOCUS_STYLE:."
  :group 'org-export-jeopardy
  :type 'string)

(defcustom org-jeopardy-header ""
  "HTML fragment inserted just below the title bar, above the grid.
An empty string means no extra header content is shown.
Automatically populated from free-form prose that appears after #+title:
but before the first category headline, unless overridden here or via
#+JEOPARDY_HEADER:."
  :group 'org-export-jeopardy
  :type 'string)

(defcustom org-jeopardy-footer ""
  "HTML fragment surfaced in the teams footer bar.
An empty string means no extra footer content is shown.
Automatically populated from a top-level `* footer' headline's body,
unless overridden here or via #+JEOPARDY_FOOTER:."
  :group 'org-export-jeopardy
  :type 'string)

(defcustom org-jeopardy-footer-layout '(menu-button teams footer-note hide-button)
  "Order of elements in the teams footer bar.
A list of symbols drawn from:
  `menu-button'   — the Menu button that re-opens the start dialog
  `teams'         — the team score tiles
  `footer-note'   — the prose injected via `org-jeopardy-footer' / #+JEOPARDY_FOOTER:
  `hide-button'   — the Hide/Show toggle button
  `share-button'  — a button that shares (or copies) the page URL
  `theme-toggle'  — a button that cycles through `org-jeopardy-cycle-themes' at runtime

Set to nil (or the empty list) to suppress the footer entirely.
Override per-file with #+JEOPARDY_FOOTER_LAYOUT: (space-separated symbol names,
e.g. `menu-button teams share-button theme-toggle hide-button').
Override globally via \\[customize-group] org-export-jeopardy."
  :group 'org-export-jeopardy
  :type '(repeat (choice (const menu-button)
                         (const teams)
                         (const footer-note)
                         (const hide-button)
                         (const share-button)
                         (const theme-toggle))))

(defcustom org-jeopardy-cycle-themes '("classic" "dark" "light")
  "Ordered list of theme names cycled by the theme-toggle footer button.
Clicking the button advances to the next theme in the list; the choice is
persisted in localStorage so it survives a page refresh.
Override per-file with #+JEOPARDY_CYCLE_THEMES: (space-separated theme names)."
  :group 'org-export-jeopardy
  :type '(repeat string))

;;; -----------------------------------------------------------------------
;;; Backend definition
;;; -----------------------------------------------------------------------

;;;###autoload
(defun org-jeopardy--dash-before-markup (text _backend info)
  "Return TEXT with a final `---' as an em-dash.
Org only converts one that more plain text follows; so not, say, that of `---/italics/'."
  (if (plist-get info :with-special-strings)
      (replace-regexp-in-string "\\(\\`\\|[^-]\\)---\\'" "\\1&#x2014;" text)
    text))

(org-export-define-derived-backend 'jeopardy 'html
  :menu-entry
  '(?j "Export to Jeopardy HTML"
       ((?j "To file"        org-jeopardy-export-to-html)
        (?o "To file & open" org-jeopardy-export-and-open)))
  :translate-alist
  '((template . org-jeopardy--template))
  :filters-alist '((:filter-plain-text . org-jeopardy--dash-before-markup))
  :options-alist
  '((:jeopardy-theme         "JEOPARDY_THEME"           nil org-jeopardy-theme            t)
    (:jeopardy-font-family   "JEOPARDY_FONT_FAMILY"     nil org-jeopardy-font-family      t)
    (:jeopardy-default-teams "JEOPARDY_DEFAULT_TEAMS"   nil org-jeopardy-default-teams    t)
    (:jeopardy-max-teams     "JEOPARDY_MAX_TEAMS"       nil org-jeopardy-max-teams        t)
    (:jeopardy-point-step    "JEOPARDY_POINT_STEP"      nil org-jeopardy-point-step       t)
    (:jeopardy-home-label    "JEOPARDY_HOME_LABEL"      nil org-jeopardy-home-label       t)
    (:jeopardy-reveal-label  "JEOPARDY_REVEAL_LABEL"    nil org-jeopardy-reveal-label     t)
    (:jeopardy-header         "JEOPARDY_HEADER"         nil org-jeopardy-header           t)
    (:jeopardy-footer         "JEOPARDY_FOOTER"         nil org-jeopardy-footer           t)
    (:jeopardy-footer-layout  "JEOPARDY_FOOTER_LAYOUT"  nil org-jeopardy-footer-layout    t)
    (:jeopardy-focus-style    "JEOPARDY_FOCUS_STYLE"    nil org-jeopardy-focus-style      t)
    (:jeopardy-cycle-themes   "JEOPARDY_CYCLE_THEMES"   nil org-jeopardy-cycle-themes     t)))

;;; -----------------------------------------------------------------------
;;; Public entry points
;;; -----------------------------------------------------------------------

;;;###autoload
(defun org-jeopardy-export-to-html (&optional async subtreep visible-only body-only ext-plist)
  "Export the current Org buffer to a self-contained Jeopardy HTML file.
Return the output filename."
  (interactive)
  (org-export-to-file 'jeopardy
      (org-export-output-file-name ".html" subtreep)
    async subtreep visible-only body-only ext-plist))

;;;###autoload
(defun org-jeopardy-export-and-open (&optional async subtreep visible-only body-only ext-plist)
  "Export to Jeopardy HTML and open the result in the default browser."
  (interactive)
  (org-open-file
   (org-jeopardy-export-to-html async subtreep visible-only body-only ext-plist)))

;;; -----------------------------------------------------------------------
;;; Customization helpers
;;; -----------------------------------------------------------------------

;; org-jeopardy--resolve-str : Info → keyword → string
;; org-jeopardy--resolve-int : Info → keyword → integer
;;
;; The Info plist mixes string values (from #+KEYWORD: lines) with native
;; Lisp values (from defcustom defaults).  These two helpers each handle
;; one coercion direction, keeping call sites self-documenting.

(defun org-jeopardy--resolve-str (info key)
  "Return KEY from INFO as a string.
When the stored value is already a string, returns it unchanged.
Returns \"\" for nil; `prin1-to-string' for any other type."
  (let ((val (plist-get info key)))
    (if (stringp val) val (or val ""))))

(defun org-jeopardy--resolve-int (info key)
  "Return KEY from INFO as an integer.
Coerces strings via `string-to-number', numbers via `floor', anything else → 0."
  (let ((val (plist-get info key)))
    (cond ((stringp val) (string-to-number val))
          ((numberp val) (floor val))
          (t             0))))

(defvar org-jeopardy-themes
  '(("classic" . (:icon "⭐"
                  :bg               "#060CE9"  ; saturated royal blue
                  :bg-dark          "#040880"  ; deep navy
                  :bg-answered      "#0a0a7a"  ; dark indigo
                  :bg-empty         "#040a9a"  ; deep cobalt
                  :accent           "gold"     ; pure gold
                  :text             "white"    ; white
                  :modal-btn-bg     "#1a1aff"  ; bright blue
                  :modal-btn-hover  "#3333ff"  ; lighter bright blue
                  :start-bg         "gold"     ; pure gold
                  :border           "white"))  ; white
    ("dark"    . (:icon "🌙"
                  :bg               "gray5"    ; near-black
                  :bg-dark          "gray10"   ; slightly lighter near-black
                  :bg-answered      "#2a2a2a"  ; dark charcoal
                  :bg-empty         "#111111"  ; almost black
                  :accent           "orange"   ; amber orange
                  :text             "white"    ; white
                  :modal-btn-bg     "gray20"   ; dark grey
                  :modal-btn-hover  "#555555"  ; medium grey
                  :start-bg         "orange"   ; amber orange
                  :border           "#888888")) ; mid grey
    ("light"   . (:icon "☀️"
                  :bg               "gray94"   ; off-white
                  :bg-dark          "#d0d8e8"  ; light steel blue-grey
                  :bg-answered      "#c8c8c8"  ; silver
                  :bg-empty         "gray88"   ; light grey
                  :accent           "#003087"  ; deep navy blue
                  :text             "#111111"  ; near-black
                  :modal-btn-bg     "gray82"   ; neutral grey, since its text is near-black
                  :modal-btn-hover  "gray72"   ; darker neutral grey
                  :start-bg         "gray20"   ; charcoal
                  :border           "#003087"))) ; deep navy blue
  "Alist mapping theme name strings to flat plists of colour values and an icon.
Type: (alist Theme-Name Theme-Plist).

Each entry has the form (NAME . PLIST) where PLIST contains:
  :icon             — emoji shown in the theme-toggle footer button
  :bg               — main board / cell background
  :bg-dark          — darker shade (header bar, footer bar, modal header)
  :bg-answered      — background for answered clue cells
  :bg-empty         — background for empty placeholder cells
  :accent           — point-value text and decorative highlights
  :text             — primary foreground colour
  :modal-btn-bg     — modal button background
  :modal-btn-hover  — modal button hover background
  :start-bg         — Start button background; its text is in the :bg colour
  :border           — grid and widget border colour

To add a custom theme, push a new entry before loading a board:

  (push \\='(\"forest\" . (:icon \"🌿\"
                         :bg               \"#1b3a1b\"  ; dark forest green
                         :bg-dark          \"#0f240f\"  ; very dark green
                         :bg-answered      \"#243824\"  ; dark olive green
                         :bg-empty         \"#162a16\"  ; darkest green
                         :accent           \"#7ec850\"  ; lime green
                         :text             \"#e8ffe8\"  ; near-white mint
                         :modal-btn-bg     \"#2a5c2a\"  ; mid forest green
                         :modal-btn-hover  \"#3a7c3a\"  ; lighter forest green
                         :border           \"#7ec850\")) ; lime green
        org-jeopardy-themes)

Colour values may also be Emacs/X11 colour names (e.g. \"gold\", \"white\",
\"forest green\") — `org-jeopardy--color-to-hex' normalises them to #rrggbb
before embedding in the generated HTML.

Tip: enable `rainbow-mode' (M-x package-install RET rainbow-mode) while
editing this variable to see each hex literal rendered as a colour swatch inline —
so \"#060CE9\" visibly appears royal-blue and \"#ffd700\" appears gold.

Use `upsert-color' (defined just below) to pick or swap any colour value
interactively: with point anywhere on a colour string it overwrites it in
place; with point elsewhere it inserts a fresh  #rrggbb  ; name  pair.

Then reference it in your board with #+JEOPARDY_THEME: forest.")

;;;###autoload
(defun upsert-color--scan (re valid-p extend-end quoted)
  "Scan the current line for a colour token matching RE that covers point.
Type: Regexp → (string|nil → integer → bool) → (integer → integer) → bool
      → Bounds-Plist | nil

RE is the token regex.  VALID-P is called as (VALID-P INNER TOK-START)
where INNER is `match-string' 1 (nil for regexes without a capture group)
and TOK-START is the token's buffer position.  EXTEND-END widens a token's
end past its `; comment' tail.  QUOTED is stored as :quoted in the result.

Returns a (:start S :end E :quoted BOOL) plist, or nil when nothing matches."
  (let ((p (point)) found)
    (save-excursion
      (goto-char (line-beginning-position))
      (while (and (not found)
                  (re-search-forward re (line-end-position) t))
        ;; Save match-string 1 NOW — funcall extend-end calls looking-at,
        ;; which clobbers the global match data.
        (let* ((tok-start (match-beginning 0))
               (inner     (match-string 1))
               (ext-end   (funcall extend-end (match-end 0))))
          (when (and (<= tok-start p) (>= ext-end p)
                     (funcall valid-p inner tok-start))
            (setq found (list :start tok-start :end ext-end :quoted quoted))))))
    found))

;;;###autoload
(defun upsert-color ()
  "Pick a colour and insert (or overwrite) a  #rrggbb  ; name  pair at point.

If point is on an existing colour string — a hex literal (#rrggbb, #rgb, …)
or a quoted X11 name (\"gold\", \"forest green\") — that string and its
trailing  ; comment  are replaced in place.  Otherwise the pair is inserted.
Quoting style mirrors the replaced token; a fresh insert defaults to quoted.

Pairs naturally with `rainbow-mode', which renders hex literals as inline
colour swatches."
  (interactive)
  (require 'color)
  (let* ((hex-re     "#[0-9a-fA-F]\\{3,8\\}")
         (quote-re   "\"\\([^\"]+\\)\"")
         ;; Extend a token's end rightward over its  ; comment  tail.
         ;; Uses [ \t]* (not [[:space:]]*) to never cross a newline.
         (extend-end (lambda (end)
                       (save-excursion
                         (goto-char end)
                         (if (looking-at "[ \t]*;[ \t]*\\([^\n]*\\)")
                             (progn (goto-char (match-end 0))
                                    (skip-chars-backward " \t")
                                    (point))
                           end))))
         (bounds
          (or (upsert-color--scan             ; quoted arm: "gold", "#1a1aff"
               quote-re
               (lambda (inner _)
                 (or (assoc-string inner color-name-rgb-alist t)
                     (string-match-p (concat "\\`" hex-re "\\'") inner)))
               extend-end t)
              (upsert-color--scan             ; bare-hex arm: #1a1aff
               hex-re
               (lambda (_ start)
                 (not (memq (char-before start) '(?\" ?\' ?\`))))
               extend-end nil)))
         (name   (read-color "Colour: "))
         (hex    (org-jeopardy--color-to-hex name))
         (quoted (if bounds (plist-get bounds :quoted) t))
         (text   (if quoted (format "\"%s\"  ; %s" hex name)
                   (format "%s  ; %s" hex name))))
    (if bounds
        (let ((s (plist-get bounds :start)) (e (plist-get bounds :end)))
          (goto-char s) (delete-region s e) (insert text))
      (insert text))))

;; org-jeopardy--css-palette : Theme-Name → Theme-Plist
(defun org-jeopardy--css-palette (theme)
  "Return the Theme-Plist for THEME from `org-jeopardy-themes'.
Falls back to the \"classic\" entry when THEME is not found.
The plist contains :icon plus the nine CSS colour keys (:bg, :bg-dark, …)."
  (or (cdr (assoc theme org-jeopardy-themes))
      (cdr (assoc "classic" org-jeopardy-themes))))

;;; -----------------------------------------------------------------------
;;; Parse-tree helpers
;;; -----------------------------------------------------------------------

;; org-jeopardy--headline-body : org-element → Info → string
(defun org-jeopardy--headline-body (headline info)
  "Return the transcoded HTML body of HEADLINE's section child.
INFO is the export communication plist (type: Info).
Returns \"\" when there is no section (headline has no prose body)."
  (let ((section (car (org-element-contents headline))))
    (if (and section (eq (org-element-type section) 'section))
        (org-export-data section info)
      "")))

;; org-jeopardy--title-html : string → string
(defun org-jeopardy--title-html (title)
  "Replace `\\\\' in TITLE with `<br>' for multi-line display in the grid.
Mimics the LaTeX line-break convention.  Surrounding whitespace is consumed
so `foo \\\\ bar', `foo\\\\bar', and `foo \\\\ bar' all yield a clean break."
  (replace-regexp-in-string "[[:space:]]*\\\\\\\\[[:space:]]*" "<br>" title))

;; org-jeopardy--use-body-p : org-element → bool
(defun org-jeopardy--use-body-p (headline)
  "Return non-nil when HEADLINE carries the `use_body' tag."
  (member "use_body" (org-element-property :tags headline)))

;; org-jeopardy--split-body : org-element → Info → (string . string) | error
(defun org-jeopardy--split-body (headline info)
  "Split HEADLINE's body on the first `---+' rule into (CLUE . ANSWER) HTML.
The portion before the rule becomes the clue (answer div); the portion after
becomes the response (question div).  Org comment lines (starting with `# ')
are stripped from the plain-text before transcoding so they never appear in
the output.

Returns a cons cell (clue-html . answer-html), or signals an error when no
rule is found or the headline has no body."
  (let ((section (car (org-element-contents headline))))
    (unless (and section (eq (org-element-type section) 'section))
      (error "ox-jeopardy: use_body headline has no body: %s"
             (org-element-property :raw-value headline)))
    (let* ((raw   (org-element-interpret-data section))
           ;; Strip Org comment lines: lines that are exactly `#' or start
           ;; with `# ' (hash-space).  Avoids clobbering `#+' directives or
           ;; shebang lines like `#!/usr/bin/env'.
           (clean (replace-regexp-in-string "^# .*\n?\\|^#$\n?" "" raw))
           ;; First line that is purely dashes (3 or more).
           (split (string-match "^-\\{3,\\}[[:space:]]*$" clean)))
      (unless split
        (error "ox-jeopardy: use_body headline missing `---' divider: %s"
               (org-element-property :raw-value headline)))
      (let ((transcode (lambda (text)
                         (with-temp-buffer
                           (org-mode)
                           (insert text)
                           (org-export-as 'html nil nil t
                                          (list :with-toc nil
                                                :section-numbers nil))))))
        (cons (funcall transcode (substring clean 0 split))
              (funcall transcode (substring clean (match-end 0))))))))

;; org-jeopardy--preamble-html : Info → string
(defun org-jeopardy--preamble-html (info)
  "Return the HTML of any free-form content before the first level-1 headline.
This is the top-level `org-data' section child — the document preamble.
Returns \"\" when there is no such content."
  (let ((section (car (org-element-contents (plist-get info :parse-tree)))))
    (if (and section (eq (org-element-type section) 'section))
        (org-export-data section info)
      "")))

;; org-jeopardy--footer-headline-html : Info → string
(defun org-jeopardy--footer-headline-html (info)
  "Return the transcoded HTML body of the reserved footer headline, if any.
Recognises two reserved names (case-insensitive):
  * jeopardy-footer   (preferred — avoids colliding with a legit category)
  * footer            (legacy shorthand)
The headline and its subtree are excluded from the game grid.
Returns \"\" when no such headline exists."
  (let ((footer-h
         (org-element-map (plist-get info :parse-tree) 'headline
           (lambda (h)
             (when (= (org-element-property :level h) 1)
               (let ((title (downcase
                             (substring-no-properties
                              (org-export-data
                               (org-element-property :title h) info)))))
                 (when (or (string= title "jeopardy-footer")
                           (string= title "footer"))
                   h))))
           info t 'headline)))     ; FIRST-MATCH, NO-RECURSION
    (if footer-h
        (org-jeopardy--headline-body footer-h info)
      "")))

;; org-jeopardy--point-value : org-element → Info → integer | nil
(defun org-jeopardy--point-value (headline info)
  "Return the explicit numeric point value for HEADLINE, or nil.
Priority: numeric tag (:100:) → :JEOPARDY_POINTS: property → nil.
Returns nil (not 0) so the caller can apply the positional default.
INFO is unused but present for symmetry with other headline accessors."
  (ignore info)
  ;; 1. Numeric tag
  (or (cl-loop for tag in (org-element-property :tags headline)
               for n = (string-to-number tag)
               when (and (> n 0) (string-match-p "\\`[0-9]+\\'" tag))
               return n)
      ;; 2. :JEOPARDY_POINTS: property drawer
      (when-let ((prop (org-element-property :JEOPARDY_POINTS headline)))
        (let ((n (string-to-number prop)))
          (when (> n 0) n)))))

;; org-jeopardy--collect-data : Info → (list Category-Plist)
(defun org-jeopardy--collect-data (info)
  "Walk INFO's parse tree and return the Jeopardy board data.

Returns a list of Category-Plists, each of the form:
  (:title  string
   :color  Color | nil    — per-category accent colour
   :cells  (list Cell-Plist))

Each Cell-Plist has the shape:
  (:points  integer
   :answer  string        — the clue (shown first)
   :question string)      — the response (revealed on spacebar)"
  (let* ((tree (plist-get info :parse-tree))
         (step (org-jeopardy--resolve-int info :jeopardy-point-step))
         ;; Collect only top-level (level-1) headlines — no recursion.
         ;; Exclude the two reserved footer names (case-insensitive).
         (categories
          (org-element-map tree 'headline
            (lambda (h)
              (when (= (org-element-property :level h) 1)
                (let ((title (downcase
                              (substring-no-properties
                               (org-export-data
                                (org-element-property :title h) info)))))
                  (unless (or (string= title "jeopardy-footer")
                              (string= title "footer"))
                    h))))
            info nil 'headline)))   ; NO-RECURSION for level-1 headlines
    (mapcar
     (lambda (cat)
       (let* ((cat-title  (org-jeopardy--title-html
                           (org-export-data
                            (org-element-property :title cat) info)))
              (cat-color  (org-element-property :JEOPARDY_COLOR cat))
              ;; Direct level-2 children only.
              (clue-headlines
               (org-element-map (org-element-contents cat) 'headline
                 (lambda (h)
                   (when (= (org-element-property :level h) 2) h))
                 info nil 'headline))
              (cells
               (cl-loop for h in clue-headlines
                        for idx from 1
                        for pts = (or (org-jeopardy--point-value h info)
                                      (* idx step))
                        collect
                        (if (org-jeopardy--use-body-p h)
                            ;; use_body mode: body split on `---' → clue/answer.
                            (let ((parts (org-jeopardy--split-body h info)))
                              (list :points pts
                                    :answer   (car parts)
                                    :question (cdr parts)))
                          ;; Normal mode: title = clue, body = answer.
                          (list :points pts
                                :answer   (org-jeopardy--title-html
                                           (org-export-data
                                            (org-element-property :title h) info))
                                :question (org-jeopardy--headline-body h info))))))
         (list :title cat-title
               :color cat-color
               :cells (cl-sort cells #'< :key (lambda (c) (plist-get c :points))))))
     categories)))

;;; -----------------------------------------------------------------------
;;; HTML emission helpers
;;; -----------------------------------------------------------------------

;; org-jeopardy--color-to-hex : Color → Hex-Color
(defun org-jeopardy--color-to-hex (color)
  "Normalise COLOR to a lowercase \"#rrggbb\" hex string for use in HTML/CSS.
Accepts two forms:
  - A hex string starting with \"#\" — the first six hex digits are
    lowercased and returned as \"#rrggbb\".  Any alpha channel or extra
    digits beyond six are silently dropped.  E.g. \"#FFD700\" → \"#ffd700\".
  - An Emacs/X11 colour name — looked up in `color-name-rgb-alist'.
    E.g. \"forest green\", \"navy\", \"gold\", \"gray5\".
Uses `color-name-rgb-alist' directly (not `color-name-to-rgb') so the
conversion is correct in batch mode, where the terminal's 8-colour table
would otherwise corrupt names like \"gold\" or \"gray5\"."
  (if (string-prefix-p "#" color)
      (format "#%s" (downcase (substring color 1 (min 7 (length color)))))
    (let ((entry (assoc-string color color-name-rgb-alist t)))
      (apply #'color-rgb-to-hex
             (append (mapcar (lambda (c) (/ c 65535.0))
                             (if entry (cdr entry) (color-name-to-rgb color)))
                     (list 2))))))

;; org-jeopardy--lighten-hex : Color → float → Hex-Color
(defun org-jeopardy--lighten-hex (color factor)
  "Lighten COLOR by blending FACTOR (0.0–1.0) toward white.
COLOR may be any value accepted by `org-jeopardy--color-to-hex'.
FACTOR = 0.0 returns the original colour; FACTOR = 1.0 returns pure white.
Returns a new Hex-Color string."
  (let ((hex (org-jeopardy--color-to-hex color)))
    (when (string-match
           "\\`#\\([0-9a-fA-F]\\{2\\}\\)\\([0-9a-fA-F]\\{2\\}\\)\\([0-9a-fA-F]\\{2\\}\\)\\'"
           hex)
      (cl-flet ((blend (c) (min 255 (round (+ c (* factor (- 255 c)))))))
        (format "#%02x%02x%02x"
                (blend (string-to-number (match-string 1 hex) 16))
                (blend (string-to-number (match-string 2 hex) 16))
                (blend (string-to-number (match-string 3 hex) 16)))))))

;; org-jeopardy--cell-html : integer → integer → Cell-Plist → Color|nil → string
(defun org-jeopardy--cell-html (row col cell &optional cat-color)
  "Emit the HTML for one Jeopardy grid cell.
ROW is 1-based; COL is 0-based (matching JavaScript NodeList indexing).
CELL is a Cell-Plist as returned by `org-jeopardy--collect-data'.
When CAT-COLOR is a Color string, the cell background is set to a lightened
tint of that colour (20% toward white) so the whole column reads as visually
distinct regardless of the active theme."
  (let* ((points   (plist-get cell :points))
         (answer   (plist-get cell :answer))
         (question (plist-get cell :question))
         (style    (when cat-color
                     (format " style=\"background:%s\""
                             (org-jeopardy--lighten-hex cat-color 0.20)))))
    (format "
          <div class=\"cell-group grid-cell\"%s
               role=\"cell\" id=\"cell-%d-%d\" tabindex=\"0\"
               aria-label=\"%d\" data-row=\"%d\" data-col=\"%d\">
            <div class=\"cell points\">
              <div class=\"cell-inner\" data-category=\"\">%d</div>
              <div class=\"front answer\" tabindex=\"0\">%s</div>
              <div class=\"back question\" tabindex=\"0\">%s</div>
            </div>
          </div>"
            (or style "") row col points row col points answer question)))

;; org-jeopardy--emit-cell : integer → integer → Cell-Plist|nil → Color|nil → string
(defun org-jeopardy--emit-cell (row col cell cat-color)
  "Emit HTML for the grid cell at ROW (1-based), COL (0-based).
CELL is a Cell-Plist or nil; nil produces an empty placeholder.
CAT-COLOR, when non-nil, tints a live cell's background 20% toward white."
  (if cell
      (org-jeopardy--cell-html row col cell cat-color)
    (format "
          <div class=\"cell-group grid-cell empty\"
               role=\"cell\" id=\"cell-%d-%d\" tabindex=\"-1\"
               aria-label=\"No clue\" data-row=\"%d\" data-col=\"%d\">
            <div class=\"cell empty\"></div>
          </div>"
            row col row col)))

;; org-jeopardy--tint-style : Hex-Color → string
(defun org-jeopardy--tint-style (hex)
  "Return the style attribute of a category heading with background HEX.
On a dark HEX the text is gold, lest a light theme's dark accent be unreadable."
  (let ((rgb (mapcar (lambda (i) (string-to-number (substring hex i (+ i 2)) 16)) '(1 3 5))))
    (format " style=\"background:%s%s\"" hex
            (if (< (apply #'+ (cl-mapcar #'* '(0.299 0.587 0.114) rgb)) 128) ";--jeopardy-accent:gold" ""))))

;; org-jeopardy--cat-header-cell-html : Category-Plist → string
(defun org-jeopardy--cat-header-cell-html (cat)
  "Emit the header cell HTML for one category CAT (a Category-Plist).
Applies the category's :color as a background when present."
  (let ((color (plist-get cat :color)))
    (format
     "      <div class=\"grid-cell\" data-row=\"0\"%s>\n\
        <div class=\"cell\">\
<div class=\"cell-inner cat-cell\" role=\"columnheader\">%s</div>\
</div>\n      </div>"
     (if color
         (org-jeopardy--tint-style (org-jeopardy--color-to-hex color))
       "")
     (plist-get cat :title))))

;; org-jeopardy--grid-html : (list Category-Plist) → string
(defun org-jeopardy--grid-html (categories)
  "Emit the full Jeopardy `.grid' HTML from CATEGORIES data.
Signals an error when CATEGORIES is empty."
  (when (null categories)
    (error "ox-jeopardy: no category headlines found — add at least one level-1 headline"))
  (let* ((max-rows (apply #'max
                          (mapcar (lambda (c) (length (plist-get c :cells)))
                                  categories)))
         (header-row
          (concat
           "\n    <div class=\"grid-row grid-row-cats\" role=\"row\">\n"
           (mapconcat #'org-jeopardy--cat-header-cell-html categories "\n")
           "\n    </div>"))
         (question-rows
          (cl-loop
           for row-idx from 1 to max-rows
           collect
           (concat
            (format "\n    <div class=\"grid-row grid-row-questions%s%s\" role=\"row\">"
                    (if (= row-idx 1)        " grid-first-row" "")
                    (if (= row-idx max-rows) " grid-last-row"  ""))
            (cl-loop
             for cat       in categories
             for col-idx   from 0
             for cat-color = (plist-get cat :color)
             for cell      = (nth (1- row-idx) (plist-get cat :cells))
             concat (org-jeopardy--emit-cell row-idx col-idx cell cat-color))
            "\n    </div>"))))
    (concat
     "\n  <div class=\"grid grid-play\" style=\"height:100vh;\" role=\"table\" aria-label=\"Game Board\">"
     header-row
     (mapconcat #'identity question-rows "")
     "\n  </div>\n")))

;;; -----------------------------------------------------------------------
;;; Inline CSS
;;; -----------------------------------------------------------------------

;; org-jeopardy--css-vars-block : Theme-Plist → string → string
(defun org-jeopardy--css-vars-block (theme-plist font-family)
  "Return a CSS `:root' block from THEME-PLIST (a Theme-Plist).
Every key except :icon becomes `--jeopardy-KEY: VALUE;'.  FONT-FAMILY is
emitted as `--jeopardy-font-family'.  The block is prepended to the
stylesheet so every CSS rule can reference `var(--jeopardy-*)' and JS can
swap values at runtime via `document.documentElement.style.setProperty'."
  (let ((pairs (list (format "  --jeopardy-font-family: %s;" font-family)))
        (rest  theme-plist))
    (while rest
      (let ((key (car rest))
            (val (cadr rest)))
        (unless (eq key :icon)
          (push (format "  --jeopardy-%s: %s;"
                        (substring (symbol-name key) 1) ; :bg-dark → "bg-dark"
                        (org-jeopardy--color-to-hex val))
                pairs))
        (setq rest (cddr rest))))
    (concat ":root {\n"
            (mapconcat #'identity (nreverse pairs) "\n")
            "\n}\n")))

(defconst org-jeopardy--css-body
  (eval-when-compile
    (let ((f (expand-file-name "ox-jeopardy.css"
                               (file-name-directory (or (macroexp-file-name)
                                                        buffer-file-name)))))
      (with-temp-buffer (insert-file-contents f) (buffer-string))))
  "Static CSS body for the Jeopardy board.
Read from ox-jeopardy.css at byte-compile time and baked into the .elc.
The exported HTML is still fully self-contained — no runtime file I/O.")

;; org-jeopardy--inline-css : Theme-Name → string → string → string
(defun org-jeopardy--inline-css (theme font-family focus-style)
  "Return the full CSS string for the Jeopardy board.
THEME (type: Theme-Name) selects the colour palette.
FONT-FAMILY (type: string) is the CSS font-family value.
FOCUS-STYLE (type: string) is a raw CSS declaration block for `.grid-cell:focus'.

All colours live in `var(--jeopardy-*)' custom properties; the initial values
come from `org-jeopardy--css-vars-block'.  FOCUS-STYLE is emitted as a
standalone rule (it is a raw declaration block, not a single value).  The
static body comes from `org-jeopardy--css-body'."
  (concat
   (org-jeopardy--css-vars-block (org-jeopardy--css-palette theme) font-family)
   ".grid-cell:focus { " focus-style " }\n"
   org-jeopardy--css-body))

;;; -----------------------------------------------------------------------
;;; Inline JS
;;; -----------------------------------------------------------------------

;; org-jeopardy--themes-js-objects : (list Theme-Name) → (string . string)
(defun org-jeopardy--themes-js-objects (theme-names)
  "Return (THEMES-JS . ICONS-JS) for THEME-NAMES (a list of Theme-Names).
THEMES-JS is a JS object literal mapping each theme name to its palette
object (used to swap CSS custom properties at runtime).  ICONS-JS is a JS
object literal mapping each name to its icon emoji string (shown in the
theme-toggle button).  Both are ready to splice into the generated `<script>'."
  (let (themes-entries icons-entries)
    (dolist (name theme-names)
      (let* ((plist          (org-jeopardy--css-palette name))
             (icon           (plist-get plist :icon))
             (palette-pairs  nil)
             (rest           plist))
        (while rest
          (let ((key (car rest)) (val (cadr rest)))
            (unless (eq key :icon)
              (push (format "    %S: %S"
                            (substring (symbol-name key) 1)
                            (org-jeopardy--color-to-hex val))
                    palette-pairs))
            (setq rest (cddr rest))))
        (push (concat (format "  %S: {\n" name)
                      (mapconcat #'identity (nreverse palette-pairs) ",\n")
                      "\n  }")
              themes-entries)
        (push (format "  %S: %S" name icon) icons-entries)))
    (cons (concat "{\n"
                  (mapconcat #'identity (nreverse themes-entries) ",\n")
                  "\n}")
          (concat "{\n"
                  (mapconcat #'identity (nreverse icons-entries) ",\n")
                  "\n}"))))

(defconst org-jeopardy--js-body
  (eval-when-compile
    (let ((f (expand-file-name "ox-jeopardy.js"
                               (file-name-directory (or (macroexp-file-name)
                                                        buffer-file-name)))))
      (with-temp-buffer (insert-file-contents f) (buffer-string))))
  "Static JavaScript body for the Jeopardy board.
Read from ox-jeopardy.js at byte-compile time and baked into the .elc.
The exported HTML is still fully self-contained — no runtime file I/O.")

;; org-jeopardy--inline-js : string → string → integer → integer
;;                          → (list Theme-Name) → Theme-Name → string
(defun org-jeopardy--inline-js (game-id title default-teams max-teams
                                         cycle-themes initial-theme)
  "Return the JavaScript string for board interaction.
GAME-ID (string) is a unique key for localStorage.
TITLE (string) is the game title.
DEFAULT-TEAMS and MAX-TEAMS (integers) drive the team-count selector.
CYCLE-THEMES (list Theme-Name) is the ordered list of themes for the toggle.
INITIAL-THEME (Theme-Name) is the theme active at export time.

THEMES, CYCLE_THEMES, and THEME_ICONS JS variables are derived here from
CYCLE-THEMES via `org-jeopardy--themes-js-objects'.
The static body lives in `org-jeopardy--js-body'."
  (let* ((objs          (org-jeopardy--themes-js-objects cycle-themes))
         (themes-js     (car objs))
         (icons-js      (cdr objs))
         (cycle-arr     (concat "[" (mapconcat (lambda (n) (format "%S" n))
                                               cycle-themes ",") "]")))
    (concat
     (format "
// ox-jeopardy — generated by ox-jeopardy.el
var GAME_ID = %S;
var GAME_TITLE = %S;
var DEFAULT_TEAMS = %d;
var MAX_TEAMS = %d;
var THEMES = %s;
var CYCLE_THEMES = %s;
var THEME_ICONS = %s;
var current_theme = %S;
var current_cell = null;
var modal_open = false;
" game-id title default-teams max-teams
themes-js cycle-arr icons-js initial-theme)
     org-jeopardy--js-body)))

;;; -----------------------------------------------------------------------
;;; Template (the page shell)
;;; -----------------------------------------------------------------------
;;; Footer bar assembly
;;; -----------------------------------------------------------------------

;; org-jeopardy--resolve-footer-layout : Info → (list symbol)
(defun org-jeopardy--resolve-footer-layout (info)
  "Return the footer layout as a list of symbols from INFO.
Reads `:jeopardy-footer-layout' from INFO.  When the value is a string
\(set via #+JEOPARDY_FOOTER_LAYOUT:) it is split on whitespace and each
token interned as a symbol.  A nil or empty list means no footer."
  (let ((raw (plist-get info :jeopardy-footer-layout)))
    (cond
     ((null raw)    nil)
     ((listp raw)   raw)
     ((stringp raw) (mapcar #'intern
                            (split-string (string-trim raw) "[[:space:]]+" t)))
     (t             nil))))

;; org-jeopardy--footer-bar-html : (list symbol) → string → string
(defun org-jeopardy--footer-bar-html (layout footer-html)
  "Emit the `#teams' div according to LAYOUT (a list of footer-slot symbols).
FOOTER-HTML is the resolved prose for the `footer-note' slot.
Returns \"\" when LAYOUT is nil — no footer rendered at all."
  (when layout
    (let ((parts
           (mapcar
            (lambda (slot)
              (pcase slot
                ('menu-button
                 "    <a class=\"menu-picker\" href=\"#\" role=\"button\" aria-label=\"Menu\">Menu</a>\n")
                ('teams
                 "    <div id=\"teams-inner\" style=\"display:flex;gap:8px;flex-wrap:wrap;\"></div>\n")
                ('footer-note
                 (unless (or (null footer-html) (string-empty-p footer-html))
                   (format "    <div id=\"game-footer-note\">%s</div>\n" footer-html)))
                ('hide-button
                 "    <button class=\"hide-footer-btn\" id=\"hide-footer\" aria-label=\"Hide footer\">Hide &#x25be;</button>\n")
                ('share-button
                 "    <button class=\"share-btn\" id=\"share-btn\" aria-label=\"Share this game\">&#x1F517; Share</button>\n")
                ('theme-toggle
                 ;; ⭐ is a placeholder; loadTheme() swaps in the starting theme's icon on boot.
                 "    <button class=\"theme-toggle-btn\" id=\"theme-toggle\" aria-label=\"Cycle colour theme\" title=\"Cycle colour theme\">&#x2B50;</button>\n")
                (_ nil)))
            layout)))
      (concat
       "\n  <!-- Teams bar -->\n"
       "  <div id=\"teams\" style=\"display:none\">\n"
       (mapconcat (lambda (p) (or p "")) parts "")
       "  </div>\n"))))

;;; -----------------------------------------------------------------------

;; org-jeopardy--board-data : Info → Board-Data
(defun org-jeopardy--board-data (info)
  "Return a plist of all board data resolved from INFO (type: Info).
Both `org-jeopardy--template' and test renderers call this function,
ensuring tests exercise exactly the data the HTML page is built from —
no parallel parse-tree reads, no divergence risk.

Keys returned (type Board-Data):
  :title          string           — plain-text document title
  :preamble       string           — HTML of prose before first headline (or \"\")
  :footer         string           — HTML of the footer-headline body (or \"\")
  :categories     (list Category-Plist)   — as from `org-jeopardy--collect-data'
  :layout         (list symbol) | nil     — footer-layout (nil = no footer bar)
  :n-teams        integer          — resolved default-teams value
  :max-teams      integer          — resolved max-teams value
  :theme          Theme-Name       — resolved theme name
  :font-family    string           — CSS font-family value
  :home-label     string
  :reveal-label   string
  :focus-style    string
  :cycle-themes   (list Theme-Name) — theme names for the runtime toggle"
  (let* ((title-raw        (plist-get info :title))
         (header-kw        (org-jeopardy--resolve-str info :jeopardy-header))
         (footer-kw        (org-jeopardy--resolve-str info :jeopardy-footer))
         (cycle-themes-raw (plist-get info :jeopardy-cycle-themes))
         (theme            (org-jeopardy--resolve-str info :jeopardy-theme))
         (cycle-themes
          (let ((raw (cond ((listp cycle-themes-raw)   cycle-themes-raw)
                           ((stringp cycle-themes-raw)
                            (split-string (string-trim cycle-themes-raw)
                                          "[[:space:]]+" t))
                           (t org-jeopardy-cycle-themes))))
            ;; Guarantee the active theme is in the cycle list.
            (if (member theme raw) raw (cons theme raw))))
         ;; Collect icons once; used in the duplicate-icon warning below.
         (cycle-icons (mapcar (lambda (n)
                                (plist-get (org-jeopardy--css-palette n) :icon))
                              cycle-themes)))
    ;; Warn (but don't abort) when two themes share the same toggle icon.
    (cl-loop for icon in cycle-icons
             for idx  from 0
             when (member icon (nthcdr (1+ idx) cycle-icons))
             do (message "ox-jeopardy: duplicate theme icon %S in cycle list %S \
---the toggle button may be ambiguous" icon cycle-themes))
    (list
     :title        (substring-no-properties
                    (if title-raw (org-export-data title-raw info) "Jeopardy"))
     :preamble     (if (and header-kw (not (string-empty-p header-kw)))
                       header-kw
                     (org-jeopardy--preamble-html info))
     :footer       (if (and footer-kw (not (string-empty-p footer-kw)))
                       footer-kw
                     (org-jeopardy--footer-headline-html info))
     :categories   (org-jeopardy--collect-data info)
     :layout       (org-jeopardy--resolve-footer-layout info)
     :n-teams      (org-jeopardy--resolve-int info :jeopardy-default-teams)
     :max-teams    (org-jeopardy--resolve-int info :jeopardy-max-teams)
     :theme        theme
     :font-family  (org-jeopardy--resolve-str info :jeopardy-font-family)
     :home-label   (org-jeopardy--resolve-str info :jeopardy-home-label)
     :reveal-label (org-jeopardy--resolve-str info :jeopardy-reveal-label)
     :focus-style  (org-jeopardy--resolve-str info :jeopardy-focus-style)
     :cycle-themes cycle-themes)))

;;; -----------------------------------------------------------------------

;; org-jeopardy--template : string → Info → string
(defun org-jeopardy--template (_contents info)
  "Emit the full Jeopardy HTML page.
CONTENTS is ignored — we walk the parse tree ourselves to build the grid.
INFO (type: Info) is the export communication plist."
  (let* ((data        (org-jeopardy--board-data info))
         (d           (lambda (k) (plist-get data k)))  ; terse accessor
         (title-str   (funcall d :title))
         (header-html (funcall d :preamble))
         (game-id     (format "%s-%d"
                              (replace-regexp-in-string "[^a-z0-9]" "-"
                                                        (downcase title-str))
                              (abs (random 999999))))
         (grid-html   (org-jeopardy--grid-html (funcall d :categories))))
    (concat
     "<!DOCTYPE html>\n"
     "<html lang=\"en\">\n"
     "<head>\n"
     "<meta charset=\"utf-8\">\n"
     "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
     (format "<title>%s</title>\n" (org-html-encode-plain-text title-str))
     "<style>\n"
     (org-jeopardy--inline-css (funcall d :theme)
                                (funcall d :font-family)
                                (funcall d :focus-style))
     "\n</style>\n"
     "</head>\n"
     "<body>\n"
     "<div id=\"gameplay\">\n"
     "  <div id=\"game-header\"><h1 id=\"game-title\"></h1></div>\n"
     (unless (string-empty-p header-html)
       (format "  <div id=\"game-preamble\">%s</div>\n" header-html))
     grid-html
     (let ((hl (funcall d :home-label))
           (rl (funcall d :reveal-label)))
       (format "
  <!-- Modal overlay -->
  <div id=\"question-modal\" class=\"modal-wrapper\" role=\"dialog\" aria-modal=\"true\" aria-label=\"Clue\">
    <div id=\"modal-header\">
      <div id=\"continue-button\" role=\"button\" tabindex=\"0\" aria-label=\"%s (Escape)\">%s <kbd>ESC</kbd></div>
      <div id=\"question-title\"></div>
      <div id=\"answer-button\" role=\"button\" tabindex=\"0\" aria-label=\"%s (Spacebar)\">%s <kbd>Space</kbd></div>
    </div>
    <div class=\"modal-body\">
      <div class=\"modal-inner\"></div>
    </div>
  </div>
" hl hl rl rl))
     (or (org-jeopardy--footer-bar-html (funcall d :layout)
                                         (funcall d :footer))
         "")
     "
</div><!-- #gameplay -->

<!-- Start / options menu -->
<div id=\"options\">
  <div class=\"modal\">
    <h1 id=\"menu-title\"></h1>
    <div id=\"team-chooser-wrapper\">
      <select id=\"team-chooser\"></select>
      <input type=\"button\" id=\"submit\" value=\"Start\">
      <span id=\"reset-all\"><input type=\"button\" id=\"re-init\" value=\"Reset\"></span>
    </div>
    <div id=\"print-btn-wrapper\">
      <button id=\"print-btn\" title=\"Print a reference sheet with all clues and responses\">&#x1F5A8; Print</button>
      <label id=\"print-with-answers-label\"><input type=\"checkbox\" id=\"print-with-answers\"> With answers</label>
    </div>
  </div>
</div>

<!-- Print-view: hidden on screen, revealed by window.print() -->
<div id=\"print-view\"></div>
"
     (format "<script>\n%s\n</script>\n"
             (org-jeopardy--inline-js game-id title-str
                                      (funcall d :n-teams)
                                      (funcall d :max-teams)
                                      (funcall d :cycle-themes)
                                      (funcall d :theme)))
     "</body>\n</html>\n")))

;;; -----------------------------------------------------------------------

(provide 'ox-jeopardy)

;; `rainbow-mode' highlights each hex colour string with its actual colour as a
;; background swatch — so #060CE9 visibly appears royal-blue in the source,
;; #FFD700 appears gold, and so on.  Install via: M-x package-install RET rainbow-mode.
;; Local Variables:
;; eval: (rainbow-mode t)
;; End:
;;; ox-jeopardy.el ends here
