// What all scripts share. The parts are joined into one function body, whose
// parameters are `op` and `args`; see tool/gen_page_script.dart.
//
// On some systems the page can reach the objects this runs with. Therefore
// nothing here uses methods of Array.prototype, iterators or JSON, which pages
// like to replace, and results are flat objects of texts, numbers and flags. A
// hostile page can still lie, but only about itself.

const state = (() => {
  const key = '__fcPage';
  let found = window[key];
  if (!found || found.version !== 1) {
    found = { version: 1, next: 1, ids: new WeakMap(), elements: Object.create(null), guard: null };
    Object.defineProperty(window, key, { value: found, configurable: true });
  }
  // Numbers go on where the last page ended, so an old one never means
  // something new.
  if (args.next > found.next) found.next = args.next;
  return found;
})();

function push(list, item) {
  list[list.length] = item;
}

function refOf(el) {
  let number = state.ids.get(el);
  if (!number) {
    number = state.next++;
    state.ids.set(el, number);
    state.elements[number] = new WeakRef(el);
  }
  return 'e' + number;
}

// The element of a reference, or null when it is gone from the page.
function byRef(ref) {
  const held = state.elements[+String(ref).slice(1)];
  const el = held && held.deref();
  if (!el || !el.isConnected) return null;
  for (let doc = el.ownerDocument; doc !== document;) {
    const frame = doc.defaultView && doc.defaultView.frameElement;
    if (!frame || !frame.isConnected) return null;
    doc = frame.ownerDocument;
  }
  return el;
}

// The parent as it is shown: through slots and out of shadow trees.
function parentOf(node) {
  if (node.assignedSlot) return node.assignedSlot;
  const parent = node.parentNode;
  return parent && parent.nodeType === 11 && parent.host ? parent.host : parent;
}

// Calls `visit` for each child as it is shown.
function eachChild(el, visit) {
  if (el.localName === 'slot') {
    const given = el.assignedNodes({ flatten: true });
    if (given.length) {
      for (let i = 0; i < given.length; i++) visit(given[i]);
      return;
    }
  }
  for (let child = (el.shadowRoot || el).firstChild; child; child = child.nextSibling) visit(child);
}

// Calls `visit` for every field, also in shadow trees and in frames of the same site.
function eachField(root, visit) {
  const all = root.querySelectorAll('*');
  for (let i = 0; i < all.length; i++) {
    const el = all[i];
    const tag = el.localName;
    if (isField(el)) visit(el);
    else if (el.shadowRoot) eachField(el.shadowRoot, visit);
    else if (tag === 'iframe' || tag === 'frame') {
      const doc = documentOf(el);
      if (doc) eachField(doc, visit);
    }
  }
}

function closest(el, test) {
  for (let at = el; at && at.nodeType === 1; at = parentOf(at)) if (test(at)) return at;
  return null;
}

function contains(outer, inner) {
  for (let at = inner; at; at = parentOf(at)) if (at === outer) return true;
  return false;
}

function attribute(el, name) {
  const value = el.getAttribute(name);
  return value === null ? '' : value;
}

function styleOf(el) {
  return el.ownerDocument.defaultView.getComputedStyle(el);
}

function squeeze(text) {
  return text.replace(/[\s\u00a0\u200b\ufeff]+/g, ' ').trim();
}

function cut(text, length) {
  if (text.length <= length) return text;
  let end = length - 1;
  const last = text.charCodeAt(end - 1);
  if (last >= 0xd800 && last < 0xdc00) end--;
  return text.slice(0, end) + '…';
}

function hostOf(address) {
  try {
    return new URL(address, document.baseURI).host;
  } catch (_) {
    return '';
  }
}

function documentOf(frame) {
  try {
    const doc = frame.contentDocument;
    return doc && doc.body ? doc : null;
  } catch (_) {
    return null;
  }
}
