/**
 * ox-jeopardy.js --- Client-side logic for ox-jeopardy HTML boards           *
 *                                                                              *
 * Copyright (C) 2026 Musa Al-hassy <alhassy@gmail.com>                        *
 * URL: https://github.com/alhassy/ox-jeopardy                                 *
 * SPDX-License-Identifier: GPL-3.0-or-later                                   *
 *                                                                              *
 * This file is read by ox-jeopardy.el at byte-compile time and inlined        *
 * verbatim into every exported HTML board ---making each board completely      *
 * self-contained, with no CDN calls, no external scripts, no server.          *
 *                                                                              *
 * Before this body runs, the exporter prepends a small block of runtime       *
 * constants that parameterise the game:                                        *
 *                                                                              *
 *   GAME_ID       — stable hash of the board (used as a localStorage key)     *
 *   GAME_TITLE    — title string from the Org #+TITLE keyword                 *
 *   DEFAULT_TEAMS — initial team count shown in the start menu                *
 *   MAX_TEAMS     — upper bound on team count (drives the selector)           *
 *   THEMES        — object mapping theme names → CSS-variable palettes        *
 *   CYCLE_THEMES  — ordered array of theme names for the toggle button        *
 *   THEME_ICONS   — emoji icon per theme name                                 *
 *   current_theme — the theme active at page load (before localStorage)       *
 *                                                                              *
 * Architecture at a glance:                                                    *
 *                                                                              *
 *   Boot         DOMContentLoaded → showMenu()                                *
 *   Start/resume startGame()      → buildTeams(), restore answered-cards     *
 *   Cell click   showModal()      → revealAnswer() → saveState()              *
 *   Teams        activateTeam() + arrow keys → adjustPoints()                 *
 *   Persistence  saveState() / loadState() via localStorage                   *
 *   Themes       applyTheme() / cycleTheme() / loadTheme()                   *
 */

/** ── Utilities ─────────────────────────────────────────────────────────────── */

/**
 * @param {string}            sel   CSS selector
 * @param {Element|Document=} root  search root (defaults to document)
 * @returns {Element|null}
 */
function at(sel, root) {
  return (root || document).querySelector(sel);
}

/**
 * @param {string}            sel   CSS selector
 * @param {Element|Document=} root  search root (defaults to document)
 * @returns {NodeList}
 */
function atEvery(sel, root) {
  return (root || document).querySelectorAll(sel);
}

/**
 * Event-delegation shorthand.  Attaches one listener per event to the whole
 * document; when an event fires, checks whether e.target (or an ancestor)
 * matches `sel` and, if so, calls fn with `this` bound to that element.
 *
 * @param {string}   events  space-separated event names ("click keyup …")
 * @param {string}   sel     CSS selector to match against
 * @param {function(Event):void} fn  handler; `this` is the matched element
 */
function on(events, sel, fn) {
  events.split(" ").forEach((ev) => {
    document.addEventListener(ev, function (e) {
      // `function` required: fn.call(el, e) sets `this`
      const el = e.target && e.target.closest(sel);
      if (el) fn.call(el, e);
    });
  });
}

/**
 * ── State persistence ─────────────────────────────────────────────────────────
 *
 * The game state (team names, scores, which cells are already answered) is saved *
 * to the browser's localStorage under the key "jeopardy-<GAME_ID>".  Refreshing  *
 * the page or reopening the tab resumes exactly where you left off, no server.   *
 */

/**
 * Snapshot the current board into localStorage.
 * Reads every .team tile for its name/points, and every answered
 * (.answered-card) cell for its id, then serialises the lot as JSON.
 */
function saveState() {
  try {
    const teams = [];
    atEvery("#teams .team").forEach((t) => {
      teams.push({
        name: t.querySelector(".name").textContent,
        points: t.querySelector(".points").textContent,
      });
    });
    const answeredCards = {};
    atEvery(".grid-row-questions .answered-card").forEach((el) => {
      answeredCards[el.id] = true;
    });
    localStorage.setItem(
      "jeopardy-" + GAME_ID,
      JSON.stringify({ teams, answeredCards }),
    );
  } catch (e) {}
}

/**
 * @returns {{teams: Array<{name:string, points:string}>, answeredCards: Object<string,true>}|null}
 *   Saved state, or null if nothing is stored yet or the JSON is corrupt.
 */
function loadState() {
  try {
    const raw = localStorage.getItem("jeopardy-" + GAME_ID);
    return raw ? JSON.parse(raw) : null;
  } catch (e) {
    return null;
  }
}

/** Wipe the saved state so the next startGame() starts fresh. */
function clearState() {
  try {
    localStorage.removeItem("jeopardy-" + GAME_ID);
  } catch (e) {}
}

/**
 * ── Theme switching ───────────────────────────────────────────────────────────
 *
 * A "theme" is a named bag of colour values (the THEMES constant).  CSS custom   *
 * properties (--jeopardy-bg, --jeopardy-accent, …) are written to the root       *
 * <html> element; every rule in the CSS reads those variables, so the entire      *
 * page recolours in one DOM pass.                                                 *
 */

/**
 * Apply the named palette by writing each colour to a CSS custom property.
 * Also updates the toggle-button emoji and persists the choice to localStorage.
 *
 * @param {string} name  key into the THEMES constant; no-op if unknown
 */
function applyTheme(name) {
  const palette = THEMES[name];
  if (!palette) return;
  const root = document.documentElement;
  Object.keys(palette).forEach((k) =>
    root.style.setProperty("--jeopardy-" + k, palette[k]),
  );
  current_theme = name;
  const btn = document.getElementById("theme-toggle");
  if (btn) btn.textContent = THEME_ICONS[name] || "🎨";
  try {
    localStorage.setItem("jeopardy-theme-" + GAME_ID, name);
  } catch (e) {}
}

/** Advance to the next theme in CYCLE_THEMES, wrapping around at the end. */
function cycleTheme() {
  if (!CYCLE_THEMES.length) return;
  const idx = CYCLE_THEMES.indexOf(current_theme);
  applyTheme(CYCLE_THEMES[(idx + 1) % CYCLE_THEMES.length]);
}

/** On boot: restore whichever theme the user last chose, if any; else show the starting theme's icon. */
function loadTheme() {
  const btn = document.getElementById("theme-toggle");
  if (btn) btn.textContent = THEME_ICONS[current_theme] || "🎨";
  try {
    const saved = localStorage.getItem("jeopardy-theme-" + GAME_ID);
    if (saved && THEMES[saved]) {
      applyTheme(saved);
    }
  } catch (e) {}
}

/**
 * ── Team management ───────────────────────────────────────────────────────────
 *
 * Teams live in the #teams footer as .team tiles.  Each tile holds an editable   *
 * name, an editable score, and + / - buttons.  Clicking a tile (but not its      *
 * name or buttons) "activates" it: the + / - become ↑ / ↓, and arrow keys on    *
 * the board then add or subtract the current question's point value.             *
 */

/**
 * Rebuild the #teams-inner container with n fresh tiles.
 * If `restore` is a saved-state object, pre-fill names and scores from it;
 * otherwise default to "Team 1 … Team n" with 0 points each.
 *
 * @param {number}                                                    n        number of team tiles to create
 * @param {{teams: Array<{name:string, points:string}>}|null} restore saved state to restore from, or null
 */
function buildTeams(n, restore) {
  const container = at("#teams-inner");
  if (!container) return;
  container.innerHTML = "";
  for (let i = 0; i < n; i++) {
    const div = document.createElement("div");
    div.className = "team";
    const name =
      restore && restore.teams[i] ? restore.teams[i].name : "Team " + (i + 1);
    const points = restore && restore.teams[i] ? restore.teams[i].points : "0";
    div.innerHTML =
      '<div class="name" contenteditable="true" role="textbox">' +
      name +
      "</div>" +
      '<div class="points" contenteditable="true" role="textbox">' +
      points +
      "</div>" +
      '<div class="pointer">' +
      '<span class="plus" tabindex="0" role="button" aria-label="Add points">+</span>' +
      '<span class="minus" tabindex="0" role="button" aria-label="Subtract points">-</span>' +
      "</div>";
    container.appendChild(div);
  }
}

/**
 * ── Runtime state ─────────────────────────────────────────────────────────────
 *
 * Three variables gate keyboard behaviour:
 *
 *   active_team ≠ null        ↑ / ↓ score the selected team; ESC clears it.
 *   modal_open = true         Space reveals / closes the clue overlay;
 *   + current_cell ≠ null     ESC also closes.
 *   + answer_revealed         (Space closes on second press, after reveal.)
 *
 *   (neither above)           Arrow keys navigate the grid; Enter / Space
 *                             opens the focused cell.
 *
 * Modal transitions: GRID → MODAL via showModal() (cell click or Enter/Space);
 *                    MODAL → GRID via hideModal() (ESC or second Space).
 *
 * NOTE: all four vars are intentionally `var`, not `let`.  The Node test
 * suite runs this file via vm.runInNewContext(), which exposes only
 * `var`-declared top-level names as sandbox properties.  `let` / `const`
 * are block-scoped to the script and invisible from outside ---changing
 * them would silently break the entire test suite without any syntax error.
 */

/** @type {boolean}      True while the clue modal is visible. */
var modal_open = false;

/** @type {Element|null} The grid cell whose clue is currently shown. */
var current_cell = null;

/** @type {Element|null} The team tile currently selected for scoring. */
var active_team = null;

/** @type {boolean}      True after the response has been revealed; Space
 *  then closes the modal instead of re-triggering reveal. */
var answer_revealed = false;

/**
 * Original #answer-button innerHTML and aria-label, captured at boot.
 * showModal() restores these each time a fresh clue opens, so the button
 * always reads "Reveal Response ⬜ Space" on first show.
 *
 * @type {string}
 */
var _answerBtnOriginalHTML = "";
var _answerBtnOriginalAriaLabel = "";

/**
 * Mark team tile t as active: highlight it and swap + / - to ↑ / ↓.
 * If another team was already active, deactivates it first.
 *
 * @param {Element} t  a .team tile element
 */
function activateTeam(t) {
  if (active_team) deactivateTeam();
  active_team = t;
  t.classList.add("active-team");
  t.querySelector(".plus").textContent = "↑";
  t.querySelector(".minus").textContent = "↓";
}

/** Restore the previously active team tile to its resting state. */
function deactivateTeam() {
  if (!active_team) return;
  active_team.classList.remove("active-team");
  active_team.querySelector(".plus").textContent = "+";
  active_team.querySelector(".minus").textContent = "-";
  active_team = null;
}

/**
 * Add delta (positive or negative) to team's displayed score.
 * Alerts and bails if the score field isn't a valid integer.
 * Persists state after every change so a refresh doesn't lose scores.
 *
 * @param {Element} team   a .team tile element
 * @param {number}  delta  points to add (negative to subtract)
 */
function adjustPoints(team, delta) {
  const el = team.querySelector(".points");
  const v = parseInt(el.textContent, 10);
  if (isNaN(v)) {
    alert("Score is not a number - please fix it first.");
    return;
  }
  el.textContent = v + delta;
  saveState();
}

/**
 * @returns {number}  point value of the clue currently open in the modal,
 *   falling back to the first clue on the board, or 0 if the board is empty.
 *   Used by adjustPoints so ↑ / ↓ always award the right amount.
 */
function currentPointValue() {
  const el =
    at(".active-question .cell-inner") || at(".grid-row-questions .cell-inner");
  return el ? parseInt(el.textContent, 10) : 0;
}

/**
 * ── Modal ─────────────────────────────────────────────────────────────────────
 *
 * When the player selects a clue, the question modal slides over the board.  It   *
 * shows the "answer" (the clue read aloud in Jeopardy) first; pressing Space      *
 * reveals the "question" (what contestants must phrase their reply as).  The       *
 * modal is a full-screen overlay ---#question-modal--- with display:none while    *
 * closed.                                                                         *
 */

/** Smallest font size, in pixels, to which fitModal() shrinks a clue; beyond that, the modal scrolls. */
const MIN_CLUE_FONT = 16;

/** Shrink the open clue's font until its text fits the screen, if need be. */
function fitModal() {
  const inner = at("#question-modal .modal-inner");
  const body = inner && inner.parentElement;
  if (!body) return;
  inner.style.fontSize = ""; // back to the stylesheet's size
  let size = parseFloat(getComputedStyle(inner).fontSize);
  while (body.scrollHeight > body.clientHeight && size > MIN_CLUE_FONT) {
    size -= 1;
    inner.style.fontSize = size + "px";
  }
  body.scrollTop = 0;
}

window.addEventListener("resize", () => modal_open && fitModal());

/**
 * Open the modal for the given grid cell.
 *
 * Copies the clue and response HTML into the modal (clones, so the originals
 * stay in the DOM), sets the title to "Category for NNN", marks the cell
 * .active-question, and focuses the continue button.
 * If the cell was already answered (.answered-card), prepends a small
 * "already answered" banner.
 *
 * @param {Element} cell  a .grid-cell element from .grid-row-questions
 */
function showModal(cell) {
  atEvery(".active-question").forEach((el) =>
    el.classList.remove("active-question"),
  );
  cell.classList.add("active-question");
  const already = cell.classList.contains("answered-card");

  const col = parseInt(cell.getAttribute("data-col"), 10);
  const points = cell.querySelector(".cell-inner")?.textContent ?? "";
  const cats = atEvery(".grid-row-cats .cat-cell");
  const category = cats[col] ? cats[col].textContent : "";
  const titleEl = at("#question-title");
  if (titleEl) titleEl.textContent = category + " for " + points;

  const answer = cell.querySelector(".answer")?.cloneNode(true);
  const question = cell.querySelector(".question")?.cloneNode(true);
  if (answer) answer.style.display = "block";
  if (question) question.style.display = "none"; // hidden until Space is pressed
  const inner = at("#question-modal .modal-inner");
  if (!inner) return;
  inner.innerHTML = "";
  if (already) {
    const banner = document.createElement("p");
    banner.className = "already-answered-banner";
    banner.textContent = "(Already answered)";
    inner.appendChild(banner);
  }
  if (answer) inner.appendChild(answer);
  if (question) inner.appendChild(question);

  const modal = at("#question-modal");
  if (!modal) return;
  modal.style.display = "flex";
  modal_open = true;
  answer_revealed = false;
  current_cell = cell;

  // Reset the answer-button to its original reveal-label in case a previous
  // clue left it showing the home-label.
  const ansBtn = at("#answer-button");
  if (ansBtn && _answerBtnOriginalHTML) {
    ansBtn.innerHTML = _answerBtnOriginalHTML;
    ansBtn.setAttribute("aria-label", _answerBtnOriginalAriaLabel);
  }

  fitModal();
  at("#continue-button")?.focus();
}

/**
 * Show the hidden response (.question) and mark the cell answered (.answered-card).
 * Idempotent: calling it twice does nothing the second time.
 * Also swaps the "Reveal Response" button to mirror "Home / ESC" so the
 * modal footer makes sense after the reveal.
 */
function revealAnswer() {
  const q = at("#question-modal .question");
  if (!q || q.style.display === "block") return;
  q.style.display = "block";
  fitModal();
  answer_revealed = true;
  if (current_cell) {
    current_cell.classList.add("answered-card");
    current_cell.setAttribute("aria-label", "Answered");
    saveState();
  }
  // Swap #answer-button to mirror #continue-button: Space now closes the
  // modal (same as ESC), and the label makes that clear to the user.
  const contBtn = at("#continue-button");
  const ansBtn = at("#answer-button");
  if (contBtn && ansBtn) {
    ansBtn.innerHTML = contBtn.innerHTML;
    ansBtn.setAttribute("aria-label", contBtn.getAttribute("aria-label") || "");
  }
}

/** Close the modal and return focus to the cell that opened it. */
function hideModal() {
  const modal = at("#question-modal");
  if (modal) modal.style.display = "none";
  modal_open = false;
  if (current_cell) {
    current_cell.focus();
  }
}

/**
 * ── Keyboard handler ─────────────────────────────────────────────────────────
 * Dispatches by mode ---see the "Runtime state" block above for the full spec.  *
 */

document.addEventListener("keydown", (e) => {
  const ESC = 27,
    SPACE = 32,
    ENTER = 13;
  const LEFT = 37,
    UP = 38,
    RIGHT = 39,
    DOWN = 40;
  // Use activeElement as the canonical source of truth — e.target on a
  // document-level listener is the focused element, but activeElement is
  // unambiguous even when the event bubbles up from a child.
  const focused = document.activeElement;
  const on_cell =
    focused && focused.closest(".grid-row-questions .grid-cell") != null;
  const the_cell = on_cell && focused.closest(".grid-cell");
  const clickable = the_cell && !the_cell.classList.contains("empty");

  if (active_team) {
    if (e.keyCode === UP) {
      e.preventDefault();
      adjustPoints(active_team, currentPointValue());
      deactivateTeam();
    }
    if (e.keyCode === DOWN) {
      e.preventDefault();
      adjustPoints(active_team, -currentPointValue());
      deactivateTeam();
    }
    if (e.keyCode === ESC) {
      e.preventDefault();
      deactivateTeam();
    }
  } else if (modal_open) {
    if (e.keyCode === ESC) {
      e.preventDefault();
      hideModal();
    }
    if (e.keyCode === SPACE) {
      e.preventDefault();
      answer_revealed ? hideModal() : revealAnswer();
    }
  } else if (on_cell) {
    if ((e.keyCode === ENTER || e.keyCode === SPACE) && clickable) {
      e.preventDefault();
      showModal(the_cell);
    }
    if (e.keyCode === LEFT && focused.previousElementSibling) {
      e.preventDefault();
      focused.previousElementSibling.focus();
    }
    if (e.keyCode === RIGHT && focused.nextElementSibling) {
      e.preventDefault();
      focused.nextElementSibling.focus();
    }
    if (e.keyCode === UP) {
      e.preventDefault();
      const col = Array.from(focused.parentElement.children).indexOf(focused);
      const prev = focused.parentElement.previousElementSibling;
      // Skip the category-header row (its cells have no tabindex and cannot
      // receive focus — calling .focus() on them silently drops focus to body,
      // breaking subsequent Enter/Space presses).
      if (
        prev &&
        prev.classList.contains("grid-row-questions") &&
        prev.children[col]
      ) {
        prev.children[col].focus();
      }
    }
    if (e.keyCode === DOWN) {
      e.preventDefault();
      const col = Array.from(focused.parentElement.children).indexOf(focused);
      const next = focused.parentElement.nextElementSibling;
      if (
        next &&
        next.classList.contains("grid-row-questions") &&
        next.children[col]
      ) {
        next.children[col].focus();
      }
    }
  }
});

/**
 * ── Click handlers ────────────────────────────────────────────────────────────
 *
 * All clicks are wired with the `on()` delegation helper above, so we never need  *
 * to locate individual elements: the right handler fires whenever anything         *
 * matching the selector is clicked anywhere in the page.                          *
 */

/** Open the modal when a non-empty clue cell is clicked. */
on("click", ".grid-row-questions .grid-cell:not(.empty)", function (e) {
  showModal(this);
});

/** Continue button (top-left of modal) closes the modal. */
on("click", "#continue-button", () => hideModal());
on("keyup", "#continue-button", (e) => {
  if (e.keyCode === 13) hideModal();
});

/**
 * Answer button (top-right of modal) reveals the response (first press)
 * or closes the modal (second press, after the label has been swapped).
 */
on("click", "#answer-button", () => {
  answer_revealed ? hideModal() : revealAnswer();
});
on("keyup", "#answer-button", (e) => {
  if (e.keyCode === 13) {
    answer_revealed ? hideModal() : revealAnswer();
  }
});

/**
 * Clicking a team tile (but not on its name or +/- buttons) toggles it
 * active/inactive for point adjustment.
 */
on("click", ".team", function (e) {
  if (e.target.closest(".name")) return;
  if (!e.target.closest(".plus") && !e.target.closest(".minus")) {
    if (active_team === this) {
      deactivateTeam();
    } else {
      activateTeam(this);
    }
  }
});

/** Double-clicking a team's name selects all the text so it can be retyped. */
on("dblclick", ".team .name", function (e) {
  e.stopPropagation();
  this.focus();
  const range = document.createRange();
  range.selectNodeContents(this);
  const sel = window.getSelection();
  sel.removeAllRanges();
  sel.addRange(range);
});

/** Enter inside a team-name field commits the edit (removes focus). */
on("keydown", ".team .name", function (e) {
  if (e.keyCode === 13) {
    e.preventDefault();
    this.blur();
  }
});

/** Prevent mousedown on +/- from stealing focus from the board. */
on("mousedown", ".plus, .minus", function (e) {
  e.preventDefault();
});

/** + / - award or deduct the current question's point value. */
on("click", ".plus", function (e) {
  e.stopPropagation();
  adjustPoints(this.closest(".team"), currentPointValue());
});
on("click", ".minus", function (e) {
  e.stopPropagation();
  adjustPoints(this.closest(".team"), -currentPointValue());
});

/** Auto-save whenever a team name or score is edited by hand. */
on("input blur", "#teams .name, #teams .points", () => saveState());

/** Menu / theme / footer-hide / share / reset / print buttons. */
on("click", ".menu-picker", (e) => {
  e.preventDefault();
  showMenu();
});
on("click", "#theme-toggle", (e) => {
  e.preventDefault();
  cycleTheme();
});

/**
 * Share button: use the Web Share API when available (mobile / modern
 * desktop), otherwise fall back to copying the page URL to the clipboard.
 * The button label is updated briefly to confirm the action.
 */
on("click", "#share-btn", function (e) {
  e.preventDefault();
  const btn = this;
  const url = location.href;
  const confirm = (label) => {
    const old = btn.innerHTML;
    btn.innerHTML = label;
    setTimeout(() => {
      btn.innerHTML = old;
    }, 2000);
  };
  if (navigator.share) {
    navigator.share({ title: GAME_TITLE, url }).catch(() => {});
  } else if (navigator.clipboard) {
    navigator.clipboard.writeText(url).then(
      () => confirm("&#x2714; Copied!"),
      () => confirm("&#x2716; Failed"),
    );
  } else {
    confirm("&#x2716; Not supported");
  }
});

/** Toggle the teams footer between full and collapsed (slim tab only). */
on("click", "#hide-footer", function (e) {
  e.preventDefault();
  const teams = at("#teams");
  if (!teams) return;
  const collapsed = teams.classList.toggle("collapsed");
  this.textContent = collapsed ? "Show ▴" : "Hide ▾";
  this.setAttribute("aria-label", collapsed ? "Show footer" : "Hide footer");
});

/** Confirm before wiping scores and restarting. */
on("click", "#re-init", (e) => {
  e.preventDefault();
  if (confirm("Reset all scores and start a new game?")) {
    clearState();
    startGame(true);
  }
});
on("click", "#submit", () => startGame(false));
on("click", "#print-btn", (e) => {
  e.preventDefault();
  printGame();
});

/**
 * ── Print view ────────────────────────────────────────────────────────────────
 *
 * Builds a printer-friendly table layout (hidden on screen) and then calls        *
 * window.print().  The @media print CSS block in ox-jeopardy.css hides the        *
 * interactive board and reveals #print-view only during printing.                 *
 */

/**
 * Populate #print-view with one table per category.
 * Each table row is [points | clue | response?].  When withAnswers is false,
 * the response column is omitted, giving contestants a blank-answer sheet.
 *
 * @param {boolean} withAnswers  include the response column when true
 */
function buildPrintView(withAnswers) {
  const container = at("#print-view");
  if (!container) return;
  container.innerHTML = "";

  // Title
  const h1 = document.createElement("h1");
  h1.textContent = GAME_TITLE;
  container.appendChild(h1);

  // Preamble prose (if present on the board)
  const preamble = at("#game-preamble");
  if (preamble) {
    const p = document.createElement("p");
    p.className = "print-preamble";
    p.innerHTML = preamble.innerHTML;
    container.appendChild(p);
  }

  // One section per category: heading + table of [pts | clue | response?]
  const cats = atEvery(".grid-row-cats .cat-cell");
  const rows = atEvery(".grid-row-questions");
  for (let c = 0; c < cats.length; c++) {
    const section = document.createElement("div");
    section.className = "print-category";

    const h2 = document.createElement("h2");
    h2.textContent = cats[c].textContent;
    section.appendChild(h2);

    const table = document.createElement("table");
    table.className = "print-table";

    for (let r = 0; r < rows.length; r++) {
      const cell = rows[r].children[c];
      if (!cell || cell.classList.contains("empty")) continue;

      const pts = cell.querySelector(".cell-inner");
      const answer = cell.querySelector(".answer");
      const question = cell.querySelector(".question");
      const tr = document.createElement("tr");

      const thPts = document.createElement("th");
      thPts.textContent = pts ? pts.textContent : "";
      tr.appendChild(thPts);

      const tdClue = document.createElement("td");
      tdClue.className = "print-clue";
      tdClue.innerHTML = answer ? answer.innerHTML : "";
      tr.appendChild(tdClue);

      if (withAnswers) {
        const tdResp = document.createElement("td");
        tdResp.className = "print-response";
        tdResp.innerHTML = question ? question.innerHTML : "";
        tr.appendChild(tdResp);
      }

      table.appendChild(tr);
    }

    section.appendChild(table);
    container.appendChild(section);
  }
}

/**
 * Read the "with answers?" checkbox, rebuild #print-view, then open the
 * browser's print dialog.
 */
function printGame() {
  const cb = at("#print-with-answers");
  buildPrintView(cb ? cb.checked : true);
  window.print();
}

/**
 * ── Menu / start ─────────────────────────────────────────────────────────────
 *
 * The start/resume menu (#options) is a full-screen overlay that appears on load  *
 * and whenever the "Menu" button is clicked.  It lets the host pick a team count, *
 * continue a saved game, or reset.                                                *
 */

/**
 * Show the menu overlay and update its buttons to reflect saved state.
 * If a saved game exists: label = "Continue" + show the Reset button.
 * If not: label = "Start" + hide the Reset button.
 */
function showMenu() {
  at("#options").classList.add("visible");
  at("#team-chooser").focus();
  const old = loadState();
  if (old) {
    at("#submit").value = "Continue";
    at("#re-init").style.display = "";
    at("#team-chooser").value = Math.min(old.teams.length, MAX_TEAMS);
  } else {
    at("#submit").value = "Start";
    at("#re-init").style.display = "none";
  }
}

/**
 * Hide the menu and launch or resume a game.
 *
 * @param {boolean} clear
 *   true  → ignore saved state, wipe .answered-card marks, fresh start.
 *   false → restore team names/scores and re-mark answered cells.
 */
function startGame(clear) {
  at("#options").classList.remove("visible");
  const n = parseInt(at("#team-chooser").value, 10) || 0;
  const old = clear ? null : loadState();
  buildTeams(n, old);
  const teamsBar = at("#teams");
  if (teamsBar) teamsBar.style.display = "flex";

  if (old && !clear) {
    // Re-apply .answered-card to every cell id recorded in the saved state.
    for (const id in old.answeredCards) {
      const el = document.getElementById(id);
      if (el) {
        el.classList.add("answered-card");
        el.setAttribute("aria-label", "Answered");
      }
    }
  } else if (clear) {
    // Wipe all .answered-card marks and restore point-value aria-labels.
    atEvery(".answered-card").forEach((el) => {
      el.classList.remove("answered-card");
      const pts = el.querySelector(".cell-inner");
      el.setAttribute("aria-label", pts ? pts.textContent : "");
    });
  }

  // Put keyboard focus on the first selectable cell so the host can navigate
  // immediately without reaching for the mouse.
  const first = at(".grid-first-row .grid-cell:not(.empty)");
  if (first) first.focus();
}

/**
 * ── Boot ─────────────────────────────────────────────────────────────────────
 *
 * Everything runs after the DOM is ready (DOMContentLoaded).  We set the page     *
 * title, restore the last-used theme, populate the team-count dropdown, and open  *
 * the start menu.                                                                  *
 */

document.addEventListener("DOMContentLoaded", () => {
  document.title = GAME_TITLE;
  loadTheme();
  at("#game-title") && (at("#game-title").textContent = GAME_TITLE);
  at("#menu-title") && (at("#menu-title").textContent = GAME_TITLE);

  // Stash the answer-button's initial HTML and aria-label so showModal() can
  // restore them each time a fresh clue opens.
  const ansBtn = at("#answer-button");
  if (ansBtn) {
    _answerBtnOriginalHTML = ansBtn.innerHTML;
    _answerBtnOriginalAriaLabel = ansBtn.getAttribute("aria-label") || "";
  }

  // Populate the team-count selector: "No teams", "1 team", "2 teams", …
  const chooser = at("#team-chooser");
  chooser.innerHTML = '<option value="0">No teams</option>';
  for (let i = 1; i <= MAX_TEAMS; i++) {
    const opt = document.createElement("option");
    opt.value = i;
    opt.textContent = i + (i === 1 ? " team" : " teams");
    if (i === DEFAULT_TEAMS) opt.selected = true;
    chooser.appendChild(opt);
  }

  showMenu();
});

// Local Variables:
// format-all-formatters: (("JavaScript" prettier))
// eval: (add-hook 'before-save-hook #'format-all-buffer nil t)
// End:
