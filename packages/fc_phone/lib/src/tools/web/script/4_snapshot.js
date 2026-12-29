// The page as an outline: one line for each thing, with a reference where
// something can be done. A line that begins with a quote is text of the page.

const longList = 30;
const listPart = 20;
const maxDepth = 1500;

function node(role, name) {
  return { role: role, name: name || '', ref: '', state: '', kids: [], isOpen: false };
}

// Adds text, joined with the text before it unless a block came in between.
function addText(into, text) {
  const last = into.kids[into.kids.length - 1];
  if (last && last.role === 'text' && !into.isBroken) last.name += text;
  else if (/\S/.test(text)) push(into.kids, { role: 'text', name: text });
  else return;
  into.isBroken = false;
}

function snapshot() {
  const root = args.ref ? byRef(args.ref) : null;
  if (args.ref && !root) return { stale: true };
  const top = node('page');
  const how = { isWhole: root, inView: args.inView === true, left: args.most || 4000, isCut: false, overlays: new Set() };
  const modal = root ? null : modalOnTop();
  const start = root || modal || document.body || document.documentElement;
  if (start) {
    const around = { isVisible: true, isPointer: false, isInside: false, depth: 0 };
    if (start === document.body) {
      buildOverlays(top, around, how);
      buildKids(start, top, around, how);
    } else {
      build(start, top, around, how);
    }
  }
  const lines = { text: '', count: 0 };
  for (let i = 0; i < top.kids.length; i++) render(top.kids[i], '', '', lines);
  const scroller = document.scrollingElement || document.documentElement;
  return {
    text: lines.text,
    lines: lines.count,
    title: cut(squeeze(document.title), 200),
    address: location.href,
    next: state.next,
    isModal: !!modal,
    isCut: how.isCut,
    scrolled: scroller ? Math.round(scroller.scrollTop) : 0,
    height: scroller ? Math.round(scroller.scrollHeight) : 0,
    view: window.innerHeight,
    isLoading: document.readyState === 'loading',
  };
}

// The dialog that keeps the user from everything else, if one is open.
function modalOnTop() {
  const found = document.querySelectorAll('dialog[open],[aria-modal="true"]');
  for (let i = found.length - 1; i >= 0; i--) {
    const el = found[i];
    if (el.localName === 'dialog' && !isModal(el) && el.getAttribute('aria-modal') !== 'true') continue;
    const box = el.getBoundingClientRect();
    if (box.width < 1 || box.height < 1) continue;
    if (closest(el, (at) => at.getAttribute('aria-hidden') === 'true')) continue;
    const style = styleOf(el);
    if (style.visibility === 'visible' && style.display !== 'none' && style.opacity !== '0') return el;
  }
  return null;
}

function isModal(el) {
  try {
    return el.matches(':modal');
  } catch (_) {
    return false; // iOS 15 does not know the word.
  }
}

// Dialogs that leave the rest of the page usable are often at its end, but they
// lie on top of it.
function buildOverlays(into, around, how) {
  const found = document.querySelectorAll('dialog[open],[role=dialog],[role=alertdialog]');
  for (let i = 0; i < found.length && i < 5; i++) {
    const el = found[i];
    if (how.overlays.has(el) || closest(el, (at) => styleIsNone(at) || at.getAttribute('aria-hidden') === 'true')) continue;
    const before = into.kids.length;
    build(el, into, around, how);
    if (into.kids.length > before) how.overlays.add(el);
  }
}

function buildKids(el, into, around, how) {
  const first = how.isWhole === el ? null : listStart(el);
  if (first) {
    buildPart(el, first, into, around, how);
    return;
  }
  eachChild(el, (child) => build(child, into, around, how));
}

// Whether the children are a long list of the same kind, and where to begin.
function listStart(el) {
  const count = el.childElementCount;
  if (count <= longList || el.shadowRoot) return null;
  const kids = el.children;
  const middle = kids[count >> 1];
  const tag = middle.localName;
  if (tag === 'p' || tag === 'br' || inline[tag] && tag !== 'a' && tag !== 'span') return null;
  for (let i = 1; i < 8; i++) {
    const other = kids[Math.floor(count * i / 8)];
    if (other.localName !== tag || tag === 'div' && other.className !== middle.className) return null;
  }
  // The first one that is not above the visible part.
  let low = 0;
  let high = count - 1;
  if (kids[0].getBoundingClientRect().bottom < 0) {
    while (low < high) {
      const at = (low + high) >> 1;
      if (kids[at].getBoundingClientRect().bottom < 0) low = at + 1;
      else high = at;
    }
  }
  return { at: Math.min(low, count - listPart), count: count };
}

function buildPart(el, part, into, around, how) {
  const ref = refOf(el);
  if (part.at > 0) push(into.kids, { role: 'more', name: part.at + ' above', ref: ref });
  let shown = 0;
  let child = el.children[part.at];
  for (; child && shown < listPart; child = child.nextElementSibling, shown++) build(child, into, around, how);
  const left = part.count - part.at - shown;
  if (left > 0) push(into.kids, { role: 'more', name: left + ' more', ref: ref });
}

function build(at, into, around, how) {
  if (at.nodeType === 3) {
    if (around.isVisible && !around.isLabel) addText(into, at.data);
    return;
  }
  if (at.nodeType !== 1) return;
  const tag = at.localName;
  if (silent[tag] || how.overlays.has(at)) return;
  if (how.left <= 0) {
    how.isCut = true;
    return;
  }
  if (tag === 'br') {
    addText(into, ' ');
    return;
  }
  if (around.depth > maxDepth) return;
  if (at.getAttribute('aria-hidden') === 'true' && !isField(at) || at.inert === true) return;
  const style = styleOf(at);
  const display = style.display;
  if (display === 'none' || style.contentVisibility === 'hidden') return;
  if (how.inView && isOutOfView(at)) return;
  const isVisible = style.visibility === 'visible';
  const isPointer = style.cursor === 'pointer';
  const isBlock = display !== 'inline' && display !== 'contents';
  const below = {
    isVisible: isVisible, isPointer: isPointer, isInside: around.isInside, depth: around.depth + 1,
    isLabel: around.isLabel || tag === 'label' && namesField(at),
  };
  if (isBlock) into.isBroken = true;
  if (tag === 'iframe' || tag === 'frame') {
    if (isVisible) buildFrame(at, into, below, how);
  } else if (isVisible) {
    buildVisible(at, into, around, below, how);
  } else {
    buildKids(at, into, below, how);
  }
  if (isBlock) into.isBroken = true;
}

// Whether the text of a label is part of the line of its field.
function namesField(label) {
  const field = label.control;
  return !!field && !attribute(field, 'aria-label') && !attribute(field, 'aria-labelledby') && !styleIsNone(field);
}

function styleIsNone(el) {
  return styleOf(el).display === 'none';
}

function buildVisible(el, into, around, below, how) {
  const before = into.kids.length;
  buildAs(el, into, around, below, how);
  if (into.kids.length > before) how.left--;
}

function buildAs(el, into, around, below, how) {
  let role = roleOf(el);
  if (el.localName === 'svg' && !role) return;
  if (!role && !around.isInside && isClickable(el, around, below)) role = 'clickable';
  if (!role) {
    buildKids(el, into, below, how);
    return;
  }
  const isControl = controls[role] === 1;
  if (isControl || role === 'clickable') {
    buildControl(el, role, into, below, how);
    return;
  }
  if (role === 'separator') return;
  if (role === 'img' || role === 'canvas' || role === 'video' || role === 'audio') {
    // Inside of a control the name says it already.
    if (around.isInside) return;
    const name = nameOf(el, role);
    if (role === 'img' && !name) return;
    push(into.kids, node(role, name));
    if (role === 'img' || role === 'canvas') return;
  }
  const authored = role === 'heading' || role === 'cell' || role === 'row' || role === 'item' ? '' : nameOf(el, role);
  if (onlyNamed[role] === 1 && !authored && el.localName !== 'details') {
    buildKids(el, into, below, how);
    return;
  }
  const made = node(role, authored);
  if (role === 'heading') made.role += ' ' + (attribute(el, 'aria-level') || /^h[1-6]$/.test(el.localName) && el.localName.charAt(1) || '2');
  if (role === 'progressbar' || role === 'meter') {
    made.state = progressOf(el);
    push(into.kids, made);
    return;
  }
  if (el.getAttribute('aria-current') && el.getAttribute('aria-current') !== 'false') made.state += ' [current]';
  if (el.localName === 'details' && !el.open) {
    // What is folded up is not there yet.
    for (let child = el.firstElementChild; child; child = child.nextElementSibling) {
      if (child.localName === 'summary') build(child, made, below, how);
    }
  } else {
    buildKids(el, made, below, how);
  }
  // The legend of a group and the caption of a table are its name already.
  const first = made.kids[0];
  if (authored && first && first.role === 'text' && squeeze(first.name) === authored) first.name = '';
  push(into.kids, made);
}

// Something without a role that reacts to a tap all the same.
function isClickable(el, around, below) {
  const isSet = el.hasAttribute('onclick') || el.hasAttribute('tabindex') && el.tabIndex >= 0;
  if (!isSet && !(below.isPointer && !around.isPointer)) return false;
  if (el === document.body || el === document.documentElement) return false;
  // A label is only a way to its field, which has a line of its own.
  if (el.localName === 'label' && el.control) return false;
  if (!isSet && el.localName !== 'label') {
    const box = el.getBoundingClientRect();
    if (box.width < 1 && box.height < 1) return false;
  }
  return isSet || !!squeeze(el.textContent) || !!attribute(el, 'aria-label') || !!attribute(el, 'title');
}

const inner = 'a[href],button,input,select,textarea,summary,[role=button],[role=link],[role=checkbox],' +
  '[role=tab],[role=menuitem],[role=switch],[contenteditable=""],[contenteditable=true]';

function buildControl(el, role, into, below, how) {
  const made = node(role, '');
  // Something large that reacts to a tap and holds other controls: show both.
  const holds = role !== 'combobox' && el.localName !== 'select' && el.firstElementChild && el.querySelector(inner);
  let name = '';
  if (role === 'clickable') {
    if (!holds) name = squeeze(textFor(el, { isTop: true, fromContent: true, seen: new Set() }));
    if (!name && !holds) return;
  } else {
    name = holds && !attribute(el, 'aria-label') && !attribute(el, 'aria-labelledby') ? '' : nameOf(el, role);
    if (!name && !holds && !isField(el)) name = hintOf(el);
  }
  made.name = name;
  made.ref = refOf(el);
  made.state = stateOf(el, role);
  push(into.kids, made);
  if (holds || role === 'listbox' && el.localName !== 'select') buildKids(el, made, below, how);
}

// For a button without a name: whatever the author called it for themselves.
function hintOf(el) {
  const image = el.querySelector('img[src],use');
  const words = attribute(el, 'data-testid') || attribute(el, 'name') || el.id ||
    image && (attribute(image, 'src') || attribute(image, 'href')).replace(/^.*[/#]|\.\w+$/g, '') ||
    attribute(el, 'class');
  return words ? 'no name, ' + cut(squeeze(words), 40) : 'no name';
}

function stateOf(el, role) {
  let text = '';
  const tag = el.localName;
  const aria = (name) => attribute(el, 'aria-' + name);
  if (role === 'checkbox' || role === 'radio' || role === 'switch' || role.slice(0, 9) === 'menuitemc' || role.slice(0, 9) === 'menuitemr') {
    const isMixed = el.indeterminate === true || aria('checked') === 'mixed';
    const isOn = tag === 'input' ? el.checked : aria('checked') === 'true';
    text += isMixed ? ' [mixed]' : isOn ? ' [checked]' : ' [not checked]';
  }
  if (el.disabled === true || aria('disabled') === 'true' || el.matches(':disabled')) text += ' [disabled]';
  if (tag === 'summary' && parentOf(el) && parentOf(el).localName === 'details') {
    text += parentOf(el).open ? ' [expanded]' : ' [collapsed]';
  } else if (aria('expanded')) {
    text += aria('expanded') === 'true' ? ' [expanded]' : ' [collapsed]';
  }
  if (aria('selected') === 'true') text += ' [selected]';
  if (aria('pressed') === 'true') text += ' [pressed]';
  if (aria('current') && aria('current') !== 'false') text += ' [current]';
  if (el.required === true || aria('required') === 'true') text += ' [required]';
  if (aria('invalid') === 'true' || isField(el) && el.validity && !el.validity.valid && el.value) text += ' [invalid]';
  if (el.readOnly === true && tag !== 'select' && role !== 'checkbox' && role !== 'radio') text += ' [read only]';
  if (role === 'link') {
    const host = el.host !== undefined ? el.host : el.href && el.href.baseVal ? hostOf(el.href.baseVal) : '';
    if (host && host !== location.host) text += ' to ' + host;
  } else if (isSecret(el)) {
    text += el.value ? ' [filled in]' : ' [empty]';
  } else if (role === 'combobox' || role === 'listbox') {
    text += choicesOf(el);
  } else if (role === 'textbox' || role === 'searchbox' || role === 'slider' || role === 'spinbutton' || isField(el) && role !== 'checkbox' && role !== 'radio' && role !== 'button') {
    const value = role === 'file field' ? fileNames(el) : squeeze(valueOf(el));
    if (value) text += ': ' + quoted(cut(value, 200));
  }
  return text;
}

function fileNames(el) {
  let text = '';
  for (let i = 0; el.files && i < el.files.length; i++) text += (text ? ', ' : '') + el.files[i].name;
  return text;
}

function choicesOf(el) {
  let text = squeeze(chosenOf(el));
  text = text ? ': ' + quoted(cut(text, 120)) : '';
  if (el.localName !== 'select') return text;
  const count = el.options.length;
  if (count > 12) return text + ' (' + count + ' options)';
  let names = '';
  for (let i = 0; i < count; i++) {
    const name = squeeze(el.options[i].label || el.options[i].text);
    if (name) names += (names ? ', ' : '') + quoted(cut(name, 60));
  }
  return text + ' (options ' + names + ')';
}

function progressOf(el) {
  const text = attribute(el, 'aria-valuetext');
  if (text) return ': ' + quoted(cut(squeeze(text), 80));
  const now = attribute(el, 'aria-valuenow') || (el.value === undefined ? '' : '' + el.value);
  const most = attribute(el, 'aria-valuemax') || (el.max === undefined ? '' : '' + el.max);
  return now ? ': ' + quoted(cut(now, 20) + (most ? ' of ' + cut(most, 20) : '')) : '';
}

function buildFrame(el, into, below, how) {
  const box = el.getBoundingClientRect();
  // Counters and the like.
  if (box.width < 5 || box.height < 5) return;
  const name = squeeze(attribute(el, 'title') || attribute(el, 'aria-label') || attribute(el, 'name'));
  const made = node('frame', name);
  const doc = documentOf(el);
  if (doc) {
    buildKids(doc.body, made, { isVisible: true, isPointer: false, isInside: false, depth: below.depth }, how);
    if (!made.kids.length) return;
  } else {
    const host = hostOf(attribute(el, 'src'));
    made.state = ' from ' + (host || 'another site');
    if (frameAddress(el)) {
      made.ref = refOf(el);
      made.state += ', not readable here; browser_click opens it in a tab';
    } else {
      made.state += ', cannot be read; use view "picture"';
    }
  }
  push(into.kids, made);
}

function isOutOfView(el) {
  const box = el.getBoundingClientRect();
  if (box.width < 1 || box.height < 1) return false;
  const win = el.ownerDocument.defaultView;
  return box.bottom <= 0 || box.top >= win.innerHeight || box.right <= 0 || box.left >= win.innerWidth;
}
