// ox-jeopardy-tests.js --- JavaScript test suite for ox-jeopardy.js
//
// How to run:
//
//   node ox-jeopardy-tests.js             ← TAP output; exit 0 = all pass
//   node --test ox-jeopardy-tests.js      ← identical; explicit test-runner form
//
// Requires Node ≥ 18 (uses node:test, node:vm, node:assert, node:fs).
// No npm install needed ---zero external dependencies.
//
// These tests are also wired into the Emacs ERT suite via Group P in
// ox-jeopardy-test.el.  Run that group with:
//   M-x ert RET ox-jeopardy-js-tests RET
// or include it in the full batch run described at the top of that file.

'use strict';

// ── Imports ───────────────────────────────────────────────────────────────────

const { describe, test, before } = require('node:test');
const assert = require('node:assert/strict');
const vm     = require('node:vm');
const fs     = require('node:fs');
const path   = require('node:path');

// ── Load source ───────────────────────────────────────────────────────────────

const SRC = fs.readFileSync(
  path.join(__dirname, 'ox-jeopardy.js'), 'utf8');

// ── Runtime globals injected by the Elisp exporter ───────────────────────────
//
// In a real exported HTML file, these are prepended before ox-jeopardy.js.
// We replicate a minimal but complete version here.

const DEFAULT_GLOBALS = {
  GAME_ID:       'test-game-001',
  GAME_TITLE:    'Test Game',
  DEFAULT_TEAMS: 2,
  MAX_TEAMS:     4,
  THEMES: {
    classic: {
      bg: '#060ce9', 'bg-dark': '#040880', 'bg-answered': '#0a0a7a',
      'bg-empty': '#040a9a', accent: '#ffd700', text: '#ffffff',
      'modal-btn-bg': '#1a1aff', 'modal-btn-hover': '#3333ff', border: '#ffffff'
    },
    dark: {
      bg: '#0d0d0d', 'bg-dark': '#1a1a1a', 'bg-answered': '#2a2a2a',
      'bg-empty': '#111111', accent: '#00e5ff', text: '#e0e0e0',
      'modal-btn-bg': '#333333', 'modal-btn-hover': '#555555', border: '#444444'
    },
    light: {
      bg: '#f0f0f0', 'bg-dark': '#d0d8e8', 'bg-answered': '#b0c0d8',
      'bg-empty': '#e0e8f0', accent: '#005fa3', text: '#111111',
      'modal-btn-bg': '#cccccc', 'modal-btn-hover': '#aaaaaa', border: '#888888'
    }
  },
  CYCLE_THEMES:  ['classic', 'dark', 'light'],
  THEME_ICONS:   { classic: '⭐', dark: '🌙', light: '☀️' },
  current_theme: 'dark'
};

// ── Minimal DOM mock ──────────────────────────────────────────────────────────

// makeEl returns a lightweight element stub.  It covers every DOM surface
// that ox-jeopardy.js touches, without depending on jsdom or any npm package.
function makeEl(tag, opts) {
  opts = opts || {};
  const classes = new Set(
    (opts.className || '').split(' ').filter(Boolean)
  );
  const attrs    = Object.assign({}, opts.attrs || {});
  const children = [];
  let   _focused = false;
  let   _textContent = opts.textContent || '';
  let   _innerHTML   = opts.innerHTML   || '';

  const el = {
    tagName:  (tag || 'div').toUpperCase(),
    id:       opts.id || '',
    className: opts.className || '',
    dataset:  opts.dataset || {},
    _focused: false,
    _children: children,

    get textContent()    { return _textContent; },
    set textContent(v)   { _textContent = String(v); },
    get innerHTML()      { return _innerHTML; },
    set innerHTML(v)     { _innerHTML = v; children.length = 0; },

    style: {
      display: opts.display || '',
      setProperty(k, v) { this[k] = v; }
    },

    classList: {
      add(c)       { classes.add(c);    el.className = [...classes].join(' '); },
      remove(c)    { classes.delete(c); el.className = [...classes].join(' '); },
      contains(c)  { return classes.has(c); },
      toggle(c)    {
        if (classes.has(c)) { classes.delete(c); } else { classes.add(c); }
        el.className = [...classes].join(' ');
        return classes.has(c);
      }
    },

    setAttribute(k, v) { attrs[k] = v; },
    getAttribute(k)    { return attrs[k] !== undefined ? attrs[k] : null; },

    appendChild(child) { children.push(child); return child; },

    cloneNode() {
      const copy = makeEl(tag, {
        className:   [...classes].join(' '),
        textContent: _textContent,
        innerHTML:   _innerHTML,
        attrs:       Object.assign({}, attrs)
      });
      copy.style.display = el.style.display;
      return copy;
    },

    focus()  { _focused = true;  el._focused = true; },
    blur()   { _focused = false; el._focused = false; },

    // Naive closest: checks self only (sufficient for our tests).
    closest(sel) {
      return _matchesSel(el, sel) ? el : null;
    },

    // querySelector: checks provided _qOverride first, then children.
    querySelector(sel) {
      if (el._qOverride && el._qOverride[sel] !== undefined)
        return el._qOverride[sel];
      return _findFirst(children, sel);
    },
    querySelectorAll(sel) {
      if (el._qaOverride && el._qaOverride[sel] !== undefined)
        return el._qaOverride[sel];
      return _findAll(children, sel);
    },

    addEventListener() {},  // no-op
    removeEventListener() {}
  };
  return el;
}

// Very lightweight "does this element match selector?" for the common cases
// used by the tests: .class, #id, tag, tag.class, and compound-ish strings.
function _matchesSel(el, sel) {
  if (!sel || !el) return false;
  const s = sel.trim();
  if (s.startsWith('.')) return el.classList.contains(s.slice(1));
  if (s.startsWith('#')) return el.id === s.slice(1);
  return el.tagName === s.toUpperCase();
}

function _findFirst(children, sel) {
  for (const c of children) {
    if (_matchesSel(c, sel)) return c;
    const found = c.querySelector && c.querySelector(sel);
    if (found) return found;
  }
  return null;
}

function _findAll(children, sel) {
  const result = [];
  for (const c of children) {
    if (_matchesSel(c, sel)) result.push(c);
    if (c.querySelectorAll) result.push(...c.querySelectorAll(sel));
  }
  return result;
}

// makeDoc creates a document mock routing through a flat elMap.
// Keys in elMap:
//   '#id'   → getElementById('#id') and querySelector('#id')
//   '.cls'  → querySelector('.cls')
//   '*.cls' → querySelectorAll('.cls')  (prefix '*' signals array)
//   'sel'   → querySelector('sel')
//
// addEventListener stores listeners in doc._listeners[eventName] so tests
// can fire them directly via fireKey() / fireEvent() below.
function makeDoc(elMap) {
  const cssProps   = {};
  const _listeners = {};
  return {
    _listeners,
    addEventListener(ev, fn) {
      if (!_listeners[ev]) _listeners[ev] = [];
      _listeners[ev].push(fn);
    },
    removeEventListener() {},
    title: '',
    activeElement: null,

    documentElement: {
      style: {
        _props: cssProps,
        setProperty(k, v) { cssProps[k] = v; }
      }
    },

    querySelector(sel) {
      if (sel in elMap)        return elMap[sel];
      if ('#' + sel in elMap)  return elMap['#' + sel];
      return null;
    },
    querySelectorAll(sel) {
      const key = '*' + sel;
      return key in elMap ? elMap[key] : [];
    },
    getElementById(id) {
      return elMap['#' + id] || null;
    },
    createElement(tag) {
      return makeEl(tag);
    },
    createRange() {
      return {
        selectNodeContents() {},
        addRange() {}
      };
    }
  };
}

// makeLS wraps a Map as a localStorage-compatible object.
function makeLS() {
  const store = new Map();
  return {
    getItem(k)    { return store.has(k) ? store.get(k) : null; },
    setItem(k, v) { store.set(k, v); },
    removeItem(k) { store.delete(k); },
    _store: store
  };
}

// ── Cell builder ──────────────────────────────────────────────────────────────
//
// makeCell builds a standalone .grid-cell element.  Tests that call showModal,
// revealAnswer, or the keyboard handler pass cells as arguments; those cells
// don't live inside the sandbox's document, so we keep makeCell separate.

function makeCell(opts) {
  opts = opts || {};
  const col     = opts.col    !== undefined ? opts.col    : 0;
  const points  = opts.points !== undefined ? opts.points : '100';
  const isInert = opts.inert  || false;

  const cellInner = makeEl('div', { className: 'cell-inner', textContent: points });
  const answer    = makeEl('div', { className: 'front answer', textContent: opts.answer || 'The Answer' });
  const question  = makeEl('div', { className: 'back question', textContent: opts.question || 'The Question?' });

  const cell = makeEl('div', { className: 'grid-cell' + (isInert ? ' answered-card' : '') });
  cell.setAttribute('data-col', String(col));
  cell._qOverride = { '.cell-inner': cellInner, '.answer': answer, '.question': question };
  cell.querySelector = function(sel) {
    return cell._qOverride[sel] !== undefined ? cell._qOverride[sel] : null;
  };
  return cell;
}

// ── Sandbox factory ───────────────────────────────────────────────────────────
//
// makeSandbox(opts) → sandbox object
//
// The key design insight: makeSandbox IS the runtime environment for
// ox-jeopardy.js.  The semantic keys it accepts map directly onto the game's
// own model ---teams, answered cards, modal, theme toggle--- mirroring the
// browser state the real game expects to find at startup.  Tests describe
// which slice of game state they need; makeSandbox wires the plumbing so
// no CSS selector strings leak into test bodies.
//
// Recognised semantic keys (all optional):
//
//   themeToggle   true           → auto-builds #theme-toggle <button>;
//                                  returned as sb._themeToggle
//   teamsInner    true           → auto-builds #teams-inner <div>;
//                                  returned as sb._teamsInner
//   teams         Element[] | {name,points}[]
//                                → .team tiles; plain objects are auto-promoted
//                                  to stubbed elements (name/points children wired)
//   answeredCells Element[] | string[] | {id?,points?}[]
//                                → .answered-card cells; strings become cell ids;
//                                  {id,points} objects also wire .cell-inner
//   modal         true | {category?, existingActive?}
//                                → builds the full modal scaffolding
//                                  (#question-modal, .modal-inner,
//                                   #question-title, #continue-button,
//                                   one cat-cell);
//                                  returned as sb._modal, sb._modalInner,
//                                  sb._modalTitle, sb._continueBtn, sb._catCell
//   answerButton  true           → builds #answer-button with default label;
//                                  returned as sb._answerBtn
//   teamTiles     N              → builds N { team, plus, minus } stubs for
//                                  activateTeam/deactivateTeam tests;
//                                  returned as sb._teamTiles[i]
//   pointsTeam    N              → builds one team stub with N points for
//                                  adjustPoints tests;
//                                  returned as sb._pointsTeam.{team,ptsEl}
//   teamsBar      true           → builds #teams <div>; returned as sb._teamsBar
//   startOptions  true           → builds the full startGame DOM slice:
//                                  #options, #team-chooser, #teams-inner,
//                                  #teams, first-cell;
//                                  returned as sb._options, sb._chooser,
//                                  sb._teamsInner, sb._teamsBar, sb._firstCell
//   printView     true           → builds #print-view + one Science/100 clue row;
//                                  returned as sb._printView
//
// Sandbox behaviour opts:
//   ls            localStorage   → custom localStorage mock
//   alertLog      Array          → collects alert() calls
//   initialTheme  string         → overrides `current_theme` before script runs
//   confirmResult bool           → return value for confirm()
//   currentCell   Element        → set sandbox.current_cell after script runs
//   modalOpen     bool           → set sandbox.modal_open after script runs

function makeSandbox(opts) {
  opts = opts || {};
  const elMap = {};

  // ── themeToggle ────────────────────────────────────────────────────────────
  let _themeToggle;
  if (opts.themeToggle) {
    _themeToggle = makeEl('button', { id: 'theme-toggle' });
    elMap['#theme-toggle'] = _themeToggle;
  }

  // ── teamsInner ─────────────────────────────────────────────────────────────
  let _teamsInner;
  if (opts.teamsInner) {
    _teamsInner = makeEl('div', { id: 'teams-inner' });
    elMap['#teams-inner'] = _teamsInner;
  }

  // ── teamsBar ───────────────────────────────────────────────────────────────
  let _teamsBar;
  if (opts.teamsBar) {
    _teamsBar = makeEl('div', { id: 'teams' });
    elMap['#teams'] = _teamsBar;
  }

  // ── teams ──────────────────────────────────────────────────────────────────
  // Accepts either pre-built Element[] or plain {name, points} objects.
  // Plain objects are auto-promoted to stubbed .team elements so tests
  // never need to call makeEl for team tiles.
  let _teamEls;
  if (opts.teams !== undefined) {
    _teamEls = opts.teams.map(t => {
      if (t && t.tagName) return t;  // already an Element
      const nameEl   = makeEl('div', { className: 'name',   textContent: (t && t.name)   || 'Team' });
      const pointsEl = makeEl('div', { className: 'points', textContent: String((t && t.points !== undefined) ? t.points : 0) });
      const el = makeEl('div', { className: 'team' });
      el._qOverride   = { '.name': nameEl, '.points': pointsEl };
      el.querySelector = (sel) => el._qOverride[sel] || null;
      return el;
    });
    elMap['*#teams .team'] = _teamEls;
  }

  // ── answeredCells ──────────────────────────────────────────────────────────
  // Accepts Element[], string ids, or {id?, points?} objects.
  // {id, points} form also wires .cell-inner for aria-label restoration.
  let _answeredEls;
  if (opts.answeredCells !== undefined) {
    _answeredEls = opts.answeredCells.map(c => {
      if (c && c.tagName) return c;             // already an Element
      if (typeof c === 'string') {
        return makeEl('div', { id: c, className: 'answered-card' });
      }
      // {id?, points?} object form
      const el = makeEl('div', {
        id:        c.id        || '',
        className: 'answered-card'
      });
      const inner = makeEl('div', { className: 'cell-inner',
                                    textContent: String(c.points || '') });
      el._qOverride   = { '.cell-inner': inner };
      el.querySelector = (sel) => el._qOverride[sel] || null;
      return el;
    });
    elMap['*.grid-row-questions .answered-card'] = _answeredEls;
    elMap['*.answered-card']                     = _answeredEls;
  }

  // ── modal scaffolding ──────────────────────────────────────────────────────
  let _modal, _modalInner, _modalTitle, _continueBtn, _catCell, _answerBtn;
  if (opts.modal) {
    const mOpts = opts.modal === true ? {} : opts.modal;
    _modalTitle  = makeEl('div', { id: 'question-title' });
    _modalInner  = makeEl('div', { className: 'modal-inner' });
    _modalInner.innerHTML = '';
    _modal       = makeEl('div', { id: 'question-modal' });
    _modal._qOverride   = { '.modal-inner': _modalInner };
    _modal.querySelector = (sel) => _modal._qOverride[sel] || null;
    _continueBtn = makeEl('button', { id: 'continue-button' });
    _catCell     = makeEl('div', { className: 'cat-cell',
                                   textContent: mOpts.category || 'Science' });
    elMap['*.active-question']            = mOpts.existingActive || [];
    elMap['#question-title']              = _modalTitle;
    elMap['#question-modal .modal-inner'] = _modalInner;
    elMap['#question-modal']              = _modal;
    elMap['#continue-button']             = _continueBtn;
    elMap['*.grid-row-cats .cat-cell']    = [_catCell];
  }

  // ── answerButton ───────────────────────────────────────────────────────────
  if (opts.answerButton) {
    _answerBtn = makeEl('div', { id: 'answer-button' });
    _answerBtn.innerHTML = 'Reveal Response <kbd>Space</kbd>';
    _answerBtn.setAttribute('aria-label', 'Reveal Response (Spacebar)');
    elMap['#answer-button'] = _answerBtn;
  }

  // ── teamTiles (for activateTeam / deactivateTeam) ──────────────────────────
  let _teamTiles;
  if (opts.teamTiles) {
    _teamTiles = Array.from({ length: opts.teamTiles }, () => {
      const plus  = makeEl('span', { className: 'plus',  textContent: '+' });
      const minus = makeEl('span', { className: 'minus', textContent: '-' });
      const team  = makeEl('div',  { className: 'team' });
      team._qOverride   = { '.plus': plus, '.minus': minus };
      team.querySelector = (sel) => team._qOverride[sel] || null;
      return { team, plus, minus };
    });
  }

  // ── pointsTeam (for adjustPoints) ─────────────────────────────────────────
  let _pointsTeam;
  if (opts.pointsTeam !== undefined) {
    const ptsEl = makeEl('div', { className: 'points',
                                  textContent: String(opts.pointsTeam) });
    const team  = makeEl('div', { className: 'team' });
    team._qOverride   = { '.points': ptsEl };
    team.querySelector = (sel) => team._qOverride[sel] || null;
    _pointsTeam = { team, ptsEl };
  }

  // ── startOptions (full startGame DOM slice) ────────────────────────────────
  let _options, _chooser, _firstCell;
  if (opts.startOptions) {
    const sOpts = opts.startOptions === true ? {} : opts.startOptions;
    _options  = makeEl('div',    { id: 'options', className: 'visible' });
    _chooser  = makeEl('select', { id: 'team-chooser' });
    _chooser.value = String(sOpts.teamCount !== undefined ? sOpts.teamCount : 2);
    if (!_teamsInner) {
      _teamsInner = makeEl('div', { id: 'teams-inner' });
    }
    if (!_teamsBar) {
      _teamsBar = makeEl('div', { id: 'teams' });
    }
    _firstCell = makeEl('div', { className: 'grid-cell' });
    elMap['#options']  = _options;
    elMap['#team-chooser'] = _chooser;
    elMap['#teams-inner']  = _teamsInner;
    elMap['#teams']        = _teamsBar;
    elMap['.grid-first-row .grid-cell:not(.empty)'] = _firstCell;
  }

  // ── printView ──────────────────────────────────────────────────────────────
  let _printView;
  if (opts.printView) {
    _printView = makeEl('div', { id: 'print-view' });
    const catCell   = makeEl('div', { className: 'cat-cell', textContent: 'Science' });
    const cellInner = makeEl('div', { className: 'cell-inner', textContent: '100' });
    const answerEl  = makeEl('div', { className: 'front answer',  innerHTML: 'The Clue' });
    const questionEl= makeEl('div', { className: 'back question', innerHTML: 'The Response' });
    const gridCell  = makeEl('div', { className: 'grid-cell' });
    gridCell._qOverride = { '.cell-inner': cellInner, '.answer': answerEl, '.question': questionEl };
    gridCell.querySelector = (sel) => gridCell._qOverride[sel] || null;
    const questionRow = makeEl('div', { className: 'grid-row-questions' });
    questionRow._children.push(gridCell);
    questionRow.children = questionRow._children;
    elMap['#print-view']               = _printView;
    elMap['#game-preamble']            = null;
    elMap['*.grid-row-cats .cat-cell'] = [catCell];
    elMap['*.grid-row-questions']      = [questionRow];
  }

  // ── Forward any remaining raw CSS-selector keys ───────────────────────────
  // Keys not consumed by a semantic branch above pass straight to elMap.
  // This covers one-off overrides like `'#question-modal .question': el`.
  const SEMANTIC_KEYS = new Set([
    'themeToggle','teamsInner','teamsBar','teams','answeredCells',
    'modal','answerButton','teamTiles','pointsTeam','startOptions','printView',
    'ls','alertLog','initialTheme','confirmResult','currentCell','modalOpen'
  ]);
  for (const k of Object.keys(opts)) {
    if (!SEMANTIC_KEYS.has(k)) elMap[k] = opts[k];
  }

  // ── Run the sandbox ────────────────────────────────────────────────────────
  const ls       = opts.ls       || makeLS();
  const alertLog = opts.alertLog || [];

  const sandbox = Object.assign({}, DEFAULT_GLOBALS, {
    current_theme: opts.initialTheme !== undefined ? opts.initialTheme : 'dark',
    document:      makeDoc(elMap),
    getComputedStyle: () => ({ fontSize: '32px' }),
    window: {
      addEventListener() {},
      getSelection() { return { removeAllRanges() {}, addRange() {} }; }
    },
    localStorage: ls,
    alert:        (msg) => alertLog.push(msg),
    confirm:      () => (opts.confirmResult !== undefined ? opts.confirmResult : false)
  });
  vm.runInNewContext(SRC, sandbox);
  // Seed modal state AFTER running the script: the var declarations in SRC
  // initialise modal_open=false and current_cell=null when the script runs,
  // overwriting anything set before.  Post-run assignment wins.
  if (opts.currentCell !== undefined) sandbox.current_cell = opts.currentCell;
  if (opts.modalOpen   !== undefined) sandbox.modal_open   = opts.modalOpen;

  // ── Attach named elements to sandbox for test assertions ──────────────────
  if (_themeToggle)  sandbox._themeToggle  = _themeToggle;
  if (_teamsInner)   sandbox._teamsInner   = _teamsInner;
  if (_teamsBar)     sandbox._teamsBar     = _teamsBar;
  if (_teamEls)      sandbox._teamEls      = _teamEls;
  if (_answeredEls)  sandbox._answeredEls  = _answeredEls;
  if (_modal)      { sandbox._modal = _modal; sandbox._modalInner = _modalInner;
                     sandbox._modalTitle = _modalTitle; sandbox._continueBtn = _continueBtn;
                     sandbox._catCell = _catCell; }
  if (_answerBtn)    sandbox._answerBtn    = _answerBtn;
  if (_teamTiles)    sandbox._teamTiles    = _teamTiles;
  if (_pointsTeam)   sandbox._pointsTeam   = _pointsTeam;
  if (_options)    { sandbox._options = _options; sandbox._chooser = _chooser;
                     sandbox._firstCell = _firstCell; }
  if (_printView)    sandbox._printView    = _printView;

  // Seed answer-button stash as if DOMContentLoaded already ran, when present.
  if (_answerBtn) {
    sandbox._answerBtnOriginalHTML      = _answerBtn.innerHTML;
    sandbox._answerBtnOriginalAriaLabel = _answerBtn.getAttribute('aria-label');
  }

  sandbox._ls       = ls;
  sandbox._alertLog = alertLog;
  sandbox._elMap    = elMap;
  return sandbox;
}

// ── Tests ─────────────────────────────────────────────────────────────────────

// fireKey dispatches a synthetic keydown event through all registered
// document 'keydown' listeners in the given sandbox.
function fireKey(sb, keyCode) {
  let defaultPrevented = false;
  const e = {
    keyCode,
    preventDefault() { defaultPrevented = true; }
  };
  (sb.document._listeners['keydown'] || []).forEach(fn => fn(e));
  return { defaultPrevented };
}

// ── Group 2: saveState / loadState / clearState ───────────────────────────────

describe('saveState / loadState / clearState --- localStorage round-trips', () => {

  test('saveState writes a JSON blob keyed by GAME_ID', () => {
    const sb = makeSandbox({ teams: [{ name: 'Alpha', points: 300 }], answeredCells: [] });
    sb.saveState();
    const raw = sb._ls.getItem('jeopardy-' + DEFAULT_GLOBALS.GAME_ID);
    assert.ok(raw, 'nothing was written to localStorage');
    const parsed = JSON.parse(raw);
    assert.deepStrictEqual(parsed.teams[0], { name: 'Alpha', points: '300' });
  });

  test('saveState captures answered cell ids', () => {
    const sb = makeSandbox({ teams: [], answeredCells: ['cell-2-1'] });
    sb.saveState();
    const state = sb.loadState();
    assert.ok(state.answeredCards['cell-2-1'], 'answered cell id not saved');
  });

  test('clearState removes saved data so loadState returns null', () => {
    const sb = makeSandbox({ teams: [], answeredCells: [] });
    sb.saveState();
    sb.clearState();
    assert.strictEqual(sb.loadState(), null);
  });

  test('loadState returns null on corrupt JSON', () => {
    const ls = makeLS();
    ls.setItem('jeopardy-' + DEFAULT_GLOBALS.GAME_ID, '{ bad json !!');
    const sb = makeSandbox({ ls });
    assert.strictEqual(sb.loadState(), null);
  });

  test('saveState swallows localStorage errors silently', () => {
    const ls = makeLS();
    ls.setItem = () => { throw new Error('quota exceeded'); };
    const sb = makeSandbox({ teams: [], answeredCells: [], ls });
    // Must not throw:
    assert.doesNotThrow(() => sb.saveState());
  });
});

// ── Group 3: applyTheme ───────────────────────────────────────────────────────

describe('applyTheme --- CSS custom property injection', () => {

  test('sets --jeopardy-* CSS properties on documentElement', () => {
    const sb = makeSandbox({ themeToggle: true });
    sb.applyTheme('classic');
    const props = sb.document.documentElement.style._props;
    assert.strictEqual(props['--jeopardy-bg'],    DEFAULT_GLOBALS.THEMES.classic.bg);
    assert.strictEqual(props['--jeopardy-accent'], DEFAULT_GLOBALS.THEMES.classic.accent);
  });

  test('updates #theme-toggle button text to the theme icon', () => {
    const sb = makeSandbox({ themeToggle: true });
    sb.applyTheme('dark');
    assert.strictEqual(sb._themeToggle.textContent, '🌙');
  });

  test('falls back to 🎨 when theme has no icon entry', () => {
    const sb = makeSandbox({ themeToggle: true });
    sb.THEMES['neon'] = { bg: '#ff00ff', accent: '#00ff00' };
    sb.applyTheme('neon');
    assert.strictEqual(sb._themeToggle.textContent, '🎨');
  });

  test('persists chosen theme name to localStorage', () => {
    const sb = makeSandbox({ themeToggle: true });
    sb.applyTheme('light');
    const stored = sb._ls.getItem('jeopardy-theme-' + DEFAULT_GLOBALS.GAME_ID);
    assert.strictEqual(stored, 'light');
  });

  test('is a no-op when name is not in THEMES', () => {
    const sb = makeSandbox({ themeToggle: true, initialTheme: 'dark' });
    sb._themeToggle.textContent = '🌙';  // simulate icon already set
    sb.applyTheme('nonexistent');
    assert.strictEqual(sb.current_theme,             'dark', 'current_theme mutated');
    assert.strictEqual(sb._themeToggle.textContent,  '🌙',  'button text mutated');
    assert.strictEqual(
      sb._ls.getItem('jeopardy-theme-' + DEFAULT_GLOBALS.GAME_ID),
      null, 'localStorage written for bad theme'
    );
  });
});

// ── Group 4: cycleTheme ───────────────────────────────────────────────────────

describe('cycleTheme --- CYCLE_THEMES rotation', () => {

  function sbWithTheme(initial) {
    return makeSandbox({ themeToggle: true, initialTheme: initial });
  }

  test('dark → light (next in [classic, dark, light])', () => {
    const sb = sbWithTheme('dark');
    sb.cycleTheme();
    assert.strictEqual(sb.current_theme, 'light');
  });

  test('light → classic (wraps to start)', () => {
    const sb = sbWithTheme('light');
    sb.cycleTheme();
    assert.strictEqual(sb.current_theme, 'classic');
  });

  test('unknown current_theme → cycles to index 0 (classic)', () => {
    // indexOf returns -1 for an unknown theme, so (-1+1) % 3 = 0 → classic.
    const sb = sbWithTheme('unknown');
    sb.cycleTheme();
    assert.strictEqual(sb.current_theme, 'classic');
  });

});

// ── Group 5: buildTeams ───────────────────────────────────────────────────────

describe('buildTeams --- team div creation', () => {

  test('appends n team divs to #teams-inner', () => {
    const sb = makeSandbox({ teamsInner: true });
    sb.buildTeams(3);
    assert.strictEqual(sb._teamsInner._children.length, 3);
  });

  test('team innerHTML includes default name and 0 points', () => {
    const sb = makeSandbox({ teamsInner: true });
    sb.buildTeams(1);
    const html = sb._teamsInner._children[0].innerHTML;
    assert.ok(html.includes('Team 1'), 'default name missing');
    assert.ok(html.includes('>0<'),    'default 0 points missing');
  });

  test('resets innerHTML (clears old children) before building', () => {
    const sb = makeSandbox({ teamsInner: true });
    sb.buildTeams(3);
    sb.buildTeams(1);
    assert.strictEqual(sb._teamsInner._children.length, 1);
  });

  test('restore applies saved name and points', () => {
    const sb = makeSandbox({ teamsInner: true });
    const restore = { teams: [{ name: 'Heroes', points: '500' }] };
    sb.buildTeams(1, restore);
    const html = sb._teamsInner._children[0].innerHTML;
    assert.ok(html.includes('Heroes'), 'restored name missing');
    assert.ok(html.includes('>500<'), 'restored points missing');
  });

  test('partial restore falls back to defaults for missing entries', () => {
    const sb = makeSandbox({ teamsInner: true });
    // restore.teams[1] is undefined; team 2 should use "Team 2" / "0"
    const restore = { teams: [{ name: 'Alpha', points: '100' }] };
    sb.buildTeams(2, restore);
    const html1 = sb._teamsInner._children[0].innerHTML;
    const html2 = sb._teamsInner._children[1].innerHTML;
    assert.ok(html1.includes('Alpha'), 'first team name wrong');
    assert.ok(html2.includes('Team 2'), 'second team name not defaulted');
  });

  test('missing #teams-inner is a no-op (no crash)', () => {
    const sb = makeSandbox({});
    assert.doesNotThrow(() => sb.buildTeams(3));
  });
});

// ── Group 6: activateTeam / deactivateTeam ────────────────────────────────────

describe('activateTeam / deactivateTeam --- active state toggle', () => {

  test('activateTeam adds active-team class', () => {
    const sb = makeSandbox({ teamTiles: 1 });
    const { team } = sb._teamTiles[0];
    sb.activateTeam(team);
    assert.ok(team.classList.contains('active-team'));
  });

  test('activateTeam changes plus/minus to ↑/↓', () => {
    const sb = makeSandbox({ teamTiles: 1 });
    const { team, plus, minus } = sb._teamTiles[0];
    sb.activateTeam(team);
    assert.strictEqual(plus.textContent,  '↑');
    assert.strictEqual(minus.textContent, '↓');
  });

  test('activateTeam deactivates previously active team first', () => {
    const sb = makeSandbox({ teamTiles: 2 });
    const [t1, t2] = sb._teamTiles;
    sb.activateTeam(t1.team);
    sb.activateTeam(t2.team);
    // t1 must now be deactivated
    assert.ok(!t1.team.classList.contains('active-team'));
    assert.strictEqual(t1.plus.textContent,  '+');
    assert.strictEqual(t1.minus.textContent, '-');
    // t2 is now active
    assert.ok(t2.team.classList.contains('active-team'));
  });

  test('deactivateTeam removes active-team class and restores buttons', () => {
    const sb = makeSandbox({ teamTiles: 1 });
    const { team, plus, minus } = sb._teamTiles[0];
    sb.activateTeam(team);
    sb.deactivateTeam();
    assert.ok(!team.classList.contains('active-team'));
    assert.strictEqual(plus.textContent,  '+');
    assert.strictEqual(minus.textContent, '-');
  });

  test('deactivateTeam when active_team is null is a no-op', () => {
    const sb = makeSandbox({});
    assert.doesNotThrow(() => sb.deactivateTeam());
  });
});

// ── Group 7: adjustPoints ─────────────────────────────────────────────────────

describe('adjustPoints --- score mutation', () => {

  test('adds delta to numeric points', () => {
    const sb = makeSandbox({ pointsTeam: 0, teams: [], answeredCells: [] });
    const { team, ptsEl } = sb._pointsTeam;
    sb.adjustPoints(team, 100);
    assert.strictEqual(ptsEl.textContent, '100');
  });

  test('allows negative totals', () => {
    const sb = makeSandbox({ pointsTeam: 0, teams: [], answeredCells: [] });
    const { team, ptsEl } = sb._pointsTeam;
    sb.adjustPoints(team, -200);
    assert.strictEqual(ptsEl.textContent, '-200');
  });

  test('calls saveState after updating', () => {
    // Wire the team into '#teams .team' so saveState can read it back.
    const sb = makeSandbox({ pointsTeam: 0, teams: [{ name: 'T1', points: 0 }], answeredCells: [] });
    const { team } = sb._pointsTeam;
    sb.adjustPoints(team, 100);
    const raw = sb._ls.getItem('jeopardy-' + DEFAULT_GLOBALS.GAME_ID);
    assert.ok(raw !== null, 'saveState was not called');
  });

  test('alerts and does NOT mutate when points is non-numeric', () => {
    const sb = makeSandbox({ pointsTeam: 0, alertLog: [] });
    const { team, ptsEl } = sb._pointsTeam;
    ptsEl.textContent = 'abc';
    sb.adjustPoints(team, 100);
    assert.strictEqual(ptsEl.textContent, 'abc', 'points were mutated');
    assert.strictEqual(sb._alertLog.length, 1);
  });
});

// ── Group 8: currentPointValue ────────────────────────────────────────────────

describe('currentPointValue --- point value resolution', () => {

  test('returns value from .active-question .cell-inner when present', () => {
    const inner = makeEl('div', { className: 'cell-inner', textContent: '400' });
    const sb    = makeSandbox({ '.active-question .cell-inner': inner });
    assert.strictEqual(sb.currentPointValue(), 400);
  });

  test('falls back to .grid-row-questions .cell-inner when no active question', () => {
    const inner = makeEl('div', { className: 'cell-inner', textContent: '200' });
    const sb    = makeSandbox({
      '.active-question .cell-inner':   null,
      '.grid-row-questions .cell-inner': inner
    });
    assert.strictEqual(sb.currentPointValue(), 200);
  });

  test('returns 0 when neither element exists', () => {
    const sb = makeSandbox({
      '.active-question .cell-inner':    null,
      '.grid-row-questions .cell-inner': null
    });
    assert.strictEqual(sb.currentPointValue(), 0);
  });
});

// ── Group 9: showModal ────────────────────────────────────────────────────────

describe('showModal --- modal population and visibility', () => {

  test('sets modal.style.display to "flex"', () => {
    const sb = makeSandbox({ modal: true });
    sb.showModal(makeCell({ col: 0, points: '100' }));
    assert.strictEqual(sb._modal.style.display, 'flex');
  });

  test('sets current_cell to the provided cell', () => {
    const sb   = makeSandbox({ modal: true });
    const cell = makeCell({ col: 0, points: '100' });
    sb.showModal(cell);
    assert.strictEqual(sb.current_cell, cell);
  });

  test('adds active-question class to the cell', () => {
    const sb   = makeSandbox({ modal: true });
    const cell = makeCell({ col: 0, points: '100' });
    sb.showModal(cell);
    assert.ok(cell.classList.contains('active-question'));
  });

  test('removes active-question from previously active cells', () => {
    const oldActive = makeEl('div', { className: 'active-question' });
    const sb = makeSandbox({ modal: { existingActive: [oldActive] } });
    sb.showModal(makeCell({ col: 0, points: '100' }));
    assert.ok(!oldActive.classList.contains('active-question'));
  });

  test('sets #question-title text to "category for points"', () => {
    const sb = makeSandbox({ modal: true });
    sb.showModal(makeCell({ col: 0, points: '200' }));
    assert.strictEqual(sb._modalTitle.textContent, 'Science for 200');
  });

  test('appends answer clone (display block) and question clone (display none)', () => {
    const sb = makeSandbox({ modal: true });
    sb.showModal(makeCell({ col: 0, points: '100' }));
    assert.strictEqual(sb._modalInner._children.length, 2);
    assert.strictEqual(sb._modalInner._children[0].style.display, 'block'); // answer
    assert.strictEqual(sb._modalInner._children[1].style.display, 'none');  // question
  });

  test('prepends already-answered banner when cell has .answered-card class', () => {
    const sb = makeSandbox({ modal: true });
    sb.showModal(makeCell({ col: 0, points: '100', inert: true }));
    // banner + answer + question = 3 children
    assert.strictEqual(sb._modalInner._children.length, 3);
    assert.strictEqual(sb._modalInner._children[0].className, 'already-answered-banner');
  });

  test('focuses #continue-button', () => {
    const sb = makeSandbox({ modal: true });
    sb.showModal(makeCell({ col: 0, points: '100' }));
    assert.ok(sb._continueBtn._focused);
  });
});

describe('fitModal --- a long clue shrinks until it fits', () => {

  // Sets up a clue whose height is LINES times its font size, in a 600px tall modal; returns its final font size.
  function fittedSize(lines) {
    const inner = makeEl('div');
    const px = () => parseFloat(inner.style.fontSize || '32');
    inner.parentElement = { clientHeight: 600, get scrollHeight() { return Math.max(600, lines * px()); } };
    makeSandbox({ '#question-modal .modal-inner': inner }).fitModal();
    return px();
  }

  test('short text keeps the stylesheet size', () => assert.strictEqual(fittedSize(5), 32));
  test('long text shrinks just enough',        () => assert.strictEqual(fittedSize(25), 24));
  test('very long text stops at 16px',         () => assert.strictEqual(fittedSize(100), 16));
});

// ── Group 10: revealAnswer ────────────────────────────────────────────────────

describe('revealAnswer --- answer reveal and inert marking', () => {

  // Shared helper: builds a sandbox with a hidden .question element in the
  // modal and a current_cell ready for revealAnswer() to mark answered.
  function revealSb(opts) {
    opts = opts || {};
    const cell       = opts.cell || makeCell({ col: 0, points: '100' });
    const questionEl = makeEl('div', { className: 'question', textContent: 'What is 42?' });
    questionEl.style.display = opts.alreadyRevealed ? 'block' : 'none';
    const sb = makeSandbox({
      '#question-modal .question': questionEl,
      currentCell: cell, teams: [], answeredCells: []
    });
    sb._questionEl = questionEl;
    return { sb, cell };
  }

  test('sets .question display to "block"', () => {
    const { sb } = revealSb();
    sb.revealAnswer();
    assert.strictEqual(sb._questionEl.style.display, 'block');
  });

  test('adds .answered-card class to current_cell', () => {
    const { sb, cell } = revealSb();
    sb.revealAnswer();
    assert.ok(cell.classList.contains('answered-card'));
  });

  test('sets aria-label to "Answered" on current_cell', () => {
    const { sb, cell } = revealSb();
    sb.revealAnswer();
    assert.strictEqual(cell.getAttribute('aria-label'), 'Answered');
  });

  test('calls saveState (writes to localStorage)', () => {
    const { sb } = revealSb();
    sb.revealAnswer();
    const raw = sb._ls.getItem('jeopardy-' + DEFAULT_GLOBALS.GAME_ID);
    assert.ok(raw !== null, 'saveState was not called');
  });

  test('is idempotent: second call is a no-op', () => {
    const { sb, cell } = revealSb();
    sb.revealAnswer();
    const answeredBefore = cell.classList.contains('answered-card');
    sb.revealAnswer();
    assert.ok(answeredBefore === cell.classList.contains('answered-card'));
  });

  test('is a no-op when .question element is null', () => {
    const sb = makeSandbox({ '#question-modal .question': null });
    assert.doesNotThrow(() => sb.revealAnswer());
  });
});

// ── Group 11: hideModal ───────────────────────────────────────────────────────

describe('hideModal --- modal teardown', () => {

  test('sets #question-modal style.display to "none"', () => {
    const cell = makeCell({ col: 0 });
    const sb   = makeSandbox({ modal: true, currentCell: cell, modalOpen: true });
    sb._modal.style.display = 'flex';
    sb.hideModal();
    assert.strictEqual(sb._modal.style.display, 'none');
  });

  test('calls focus() on current_cell when it is set', () => {
    const cell = makeCell({ col: 0 });
    const sb   = makeSandbox({ modal: true, currentCell: cell });
    sb.hideModal();
    assert.ok(cell._focused);
  });

  test('does not crash when current_cell is null', () => {
    const sb = makeSandbox({ modal: true, currentCell: null });
    assert.doesNotThrow(() => sb.hideModal());
  });
});

// ── Group 12: startGame ───────────────────────────────────────────────────────

describe('startGame --- game orchestration', () => {

  test('removes "visible" class from #options', () => {
    const sb = makeSandbox({ startOptions: true, answeredCells: [] });
    sb.startGame(false);
    assert.ok(!sb._options.classList.contains('visible'));
  });

  test('sets #teams display to "flex"', () => {
    const sb = makeSandbox({ startOptions: true, answeredCells: [] });
    sb.startGame(false);
    assert.strictEqual(sb._teamsBar.style.display, 'flex');
  });

  test('reads team count from #team-chooser.value', () => {
    const sb = makeSandbox({ startOptions: { teamCount: 3 }, answeredCells: [] });
    sb.startGame(true);
    assert.strictEqual(sb._teamsInner._children.length, 3);
  });

  test('clear=true removes .answered-card class from all answered cells', () => {
    const sb = makeSandbox({
      startOptions:  true,
      answeredCells: [{ id: 'c1', points: 100 }, { id: 'c2', points: 200 }]
    });
    sb.startGame(true);
    for (const el of sb._answeredEls) {
      assert.ok(!el.classList.contains('answered-card'));
    }
  });

  test('clear=false with saved state restores answered cells by id', () => {
    const ls = makeLS();
    const cellId = 'cell-3-2';
    ls.setItem(
      'jeopardy-' + DEFAULT_GLOBALS.GAME_ID,
      JSON.stringify({ teams: [], answeredCards: { [cellId]: true } })
    );
    const targetCell = makeEl('div', { id: cellId, className: 'grid-cell' });
    const sb = makeSandbox({ startOptions: true, answeredCells: [], ls });
    sb.document.getElementById = (id) => id === cellId ? targetCell : null;

    sb.startGame(false);
    assert.ok(targetCell.classList.contains('answered-card'));
    assert.strictEqual(targetCell.getAttribute('aria-label'), 'Answered');
  });

  test('focuses first non-empty grid cell after start', () => {
    const sb = makeSandbox({ startOptions: true, answeredCells: [] });
    sb.startGame(true);
    assert.ok(sb._firstCell._focused);
  });
});

// ── Group 13: answer_revealed flag and button-label swap ──────────────────────
//
// After revealAnswer() fires:
//   - answer_revealed flips to true
//   - #answer-button copies #continue-button's innerHTML + aria-label
//   - a second Space keystroke routes to hideModal(), not revealAnswer()
//
// showModal() resets both back to the original reveal-label state so every
// fresh clue starts clean.

describe('answer_revealed flag --- Space-after-reveal closes modal', () => {

  // Both tests need modal + answerButton + a current cell.
  // makeSandbox({ modal: true, answerButton: true }) wires all of it and
  // auto-seeds _answerBtnOriginalHTML/_answerBtnOriginalAriaLabel.
  function revealLabelSb() {
    const cell = makeCell({ col: 0, points: '100' });
    const sb   = makeSandbox({
      modal: true, answerButton: true,
      '#question-modal .question': makeEl('div', {
        className: 'question', style: { display: 'none' }
      }),
      currentCell: cell, modalOpen: true,
      teams: [], answeredCells: []
    });
    // Wire the continue-button with home-label content (set after sandbox runs):
    sb._continueBtn.innerHTML = 'Home <kbd>ESC</kbd>';
    sb._continueBtn.setAttribute('aria-label', 'Home (Escape)');
    return { sb, cell };
  }

  test('revealAnswer copies #continue-button innerHTML onto #answer-button', () => {
    const { sb } = revealLabelSb();
    sb.revealAnswer();
    assert.strictEqual(sb._answerBtn.innerHTML, sb._continueBtn.innerHTML);
  });

  test('revealAnswer copies #continue-button aria-label onto #answer-button', () => {
    const { sb } = revealLabelSb();
    sb.revealAnswer();
    assert.strictEqual(
      sb._answerBtn.getAttribute('aria-label'),
      sb._continueBtn.getAttribute('aria-label')
    );
  });

  test('showModal resets answer_revealed to false', () => {
    const sb = makeSandbox({ modal: true, answerButton: true, modalOpen: true });
    sb.answer_revealed = true;   // simulate a prior revealAnswer()
    sb.showModal(makeCell({ col: 0, points: '200' }));
    assert.strictEqual(sb.answer_revealed, false);
  });

  test('showModal restores original #answer-button innerHTML', () => {
    const sb = makeSandbox({ modal: true, answerButton: true });
    const origHTML = sb._answerBtn.innerHTML;   // stashed by makeSandbox
    // Simulate the button having been swapped by a prior revealAnswer():
    sb._answerBtn.innerHTML = 'Home <kbd>ESC</kbd>';
    sb.showModal(makeCell({ col: 0, points: '100' }));
    assert.strictEqual(sb._answerBtn.innerHTML, origHTML);
  });
});

// ── Group 14: buildPrintView withAnswers flag ─────────────────────────────────
//
// buildPrintView(true)  → every row has three <td>s: points / clue / response.
// buildPrintView(false) → every row has two  <td>s: points / clue only.
// printGame()           → reads #print-with-answers.checked and passes it
//                         through, defaulting to true when the element is absent.

describe('buildPrintView --- withAnswers flag controls response column', () => {

  function findRow(sb) {
    const section = sb._printView._children.find(c => c.className === 'print-category');
    const table   = section._children.find(c => c.className === 'print-table');
    return table._children[0];
  }

  test('withAnswers=true: each row has points + clue + response columns', () => {
    const sb = makeSandbox({ printView: true });
    sb.buildPrintView(true);
    const section = sb._printView._children.find(c => c.className === 'print-category');
    assert.ok(section, 'no .print-category section found');
    assert.ok(section._children.find(c => c.className === 'print-table'), 'no .print-table');
    assert.strictEqual(findRow(sb)._children.length, 3,
      'expected 3 columns when withAnswers=true');
  });

  test('withAnswers=false: each row has points + clue only (no response)', () => {
    const sb = makeSandbox({ printView: true });
    sb.buildPrintView(false);
    assert.strictEqual(findRow(sb)._children.length, 2,
      'expected 2 columns when withAnswers=false');
  });

  test('withAnswers=true: response cell gets question innerHTML', () => {
    const sb = makeSandbox({ printView: true });
    sb.buildPrintView(true);
    assert.strictEqual(findRow(sb)._children[2].innerHTML, 'The Response');
  });

  test('printGame passes checkbox.checked=false to buildPrintView', () => {
    const sb = makeSandbox({ printView: true });
    const cb = makeEl('input', { id: 'print-with-answers' });
    cb.checked = false;
    let capturedWithAnswers;
    sb.buildPrintView = function(wa) { capturedWithAnswers = wa; };
    sb.document.querySelector = (sel) => sel === '#print-with-answers' ? cb : null;
    sb.window.print = function() {};
    sb.printGame();
    assert.strictEqual(capturedWithAnswers, false);
  });

  test('printGame defaults to withAnswers=true when checkbox absent', () => {
    const sb = makeSandbox({ printView: true });
    let capturedWithAnswers;
    sb.buildPrintView = function(wa) { capturedWithAnswers = wa; };
    sb.document.querySelector = () => null;
    sb.window.print = function() {};
    sb.printGame();
    assert.strictEqual(capturedWithAnswers, true);
  });
});

// ── Group 15: keyboard handler --- Enter / Space on a cell ────────────────────
//
// The keydown listener calls showModal(cell) when:
//   - activeElement is (or is inside) a .grid-row-questions .grid-cell
//   - the cell does not have .empty
//   - the key is Enter (13) or Space (32)
//
// It must NOT open the modal for .empty cells, when the modal is already
// open, or when a team tile is active.

describe('keyboard handler --- Enter/Space on a cell opens the modal', () => {

  // Build a sandbox with a focused grid cell and the modal scaffolding.
  // opts: empty(bool), modalOpen(bool), offGrid(bool), activeTeam(Element)
  function keySb(opts) {
    opts = opts || {};
    const cell = makeCell({ col: 0, points: '200' });
    if (opts.empty) cell.classList.add('empty');

    // Wire closest() for the two selectors the keyboard handler checks.
    cell.closest = (sel) => {
      if (sel === '.grid-row-questions .grid-cell') return opts.offGrid ? null : cell;
      if (sel === '.grid-cell')                     return cell;
      return null;
    };

    const sb = makeSandbox({ modal: true, modalOpen: opts.modalOpen || false });
    sb.document.activeElement = cell;
    if (opts.activeTeam) sb.active_team = opts.activeTeam;
    return { sb, cell };
  }

  test('Enter on a non-empty grid cell opens the modal', () => {
    const { sb } = keySb();
    fireKey(sb, 13 /* ENTER */);
    assert.strictEqual(sb._modal.style.display, 'flex');
    assert.strictEqual(sb.modal_open, true);
  });

  test('Enter calls preventDefault', () => {
    const { sb } = keySb();
    const { defaultPrevented } = fireKey(sb, 13);
    assert.ok(defaultPrevented);
  });

  test('Enter on an .empty cell does NOT open the modal', () => {
    const { sb } = keySb({ empty: true });
    fireKey(sb, 13);
    assert.notStrictEqual(sb._modal.style.display, 'flex');
    assert.strictEqual(sb.modal_open, false);
  });

  test('Enter when modal is already open does NOT call showModal again', () => {
    const { sb } = keySb({ modalOpen: true });
    sb._modal.style.display = 'flex';
    let showModalCalled = false;
    sb.showModal = () => { showModalCalled = true; };
    fireKey(sb, 13);
    assert.ok(!showModalCalled);
  });

  test('Enter when a team is active does NOT open the modal', () => {
    const sb2 = makeSandbox({ teamTiles: 1, modal: true });
    const { team, plus, minus } = sb2._teamTiles[0];
    plus.textContent  = '↑';
    minus.textContent = '↓';
    team.classList.add('active-team');
    const cell = makeCell({ col: 0, points: '200' });
    cell.closest = (sel) => sel === '.grid-row-questions .grid-cell' ? cell : null;
    sb2.document.activeElement = cell;
    sb2.active_team = team;
    sb2.document.querySelectorAll = () => [];
    let showModalCalled = false;
    sb2.showModal = () => { showModalCalled = true; };
    fireKey(sb2, 13);
    assert.ok(!showModalCalled);
  });

  test('Enter when focus is off the grid does NOT open the modal', () => {
    const { sb } = keySb({ offGrid: true });
    let showModalCalled = false;
    sb.showModal = () => { showModalCalled = true; };
    fireKey(sb, 13);
    assert.ok(!showModalCalled);
  });
});
