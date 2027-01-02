// What lies on top of the page.

// The dialog that keeps the user from everything else, if one is open.
function modalOnTop() {
  const found = document.querySelectorAll('dialog[open],[aria-modal="true"]');
  for (let i = found.length - 1; i >= 0; i--) {
    const el = found[i];
    const isNative = el.localName === 'dialog' && isModal(el);
    if (el.localName === 'dialog' && !isNative && el.getAttribute('aria-modal') !== 'true') continue;
    const box = el.getBoundingClientRect();
    if (box.width < 1 || box.height < 1) continue;
    if (closest(el, (at) => at.getAttribute('aria-hidden') === 'true') || isFaded(el)) continue;
    const style = styleOf(el);
    if (style.visibility !== 'visible' || style.display === 'none') continue;
    if (isNative || canBeTouched(el, box)) return el;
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

function isFaded(el) {
  return !!closest(el, (at) => styleOf(at).opacity === '0');
}

// Many sites keep a closed menu in the page and only move it away or make it
// inert. Nothing is hit there. Many points, because a frame or a message may
// cover a part of a dialog that is open.
function canBeTouched(el, box) {
  const left = Math.max(box.left, 0);
  const top = Math.max(box.top, 0);
  const width = Math.min(box.right, window.innerWidth) - left;
  const height = Math.min(box.bottom, window.innerHeight) - top;
  if (width < 1 || height < 1) return false;
  for (let i = 0; i < 25; i++) {
    const hit = deepest(document, left + width * (0.1 + 0.2 * (i % 5)), top + height * (0.1 + 0.2 * Math.floor(i / 5)));
    if (hit && contains(el, hit)) return true;
  }
  return false;
}

// Dialogs that leave the rest of the page usable are often at its end, but they
// lie on top of it.
function buildOverlays(into, around, how) {
  const found = document.querySelectorAll('dialog[open],[role=dialog],[role=alertdialog]');
  for (let i = 0; i < found.length && i < 5; i++) {
    const el = found[i];
    if (how.overlays.has(el) || closest(el, (at) => styleIsNone(at) || at.getAttribute('aria-hidden') === 'true')) continue;
    if (isFaded(el) || isBesideWindow(el)) continue;
    const before = into.kids.length;
    build(el, into, around, how);
    if (into.kids.length > before) how.overlays.add(el);
  }
}

// A box without a size says nothing about what it holds.
function isBesideWindow(el) {
  const box = el.getBoundingClientRect();
  return box.width >= 1 && box.height >= 1 && (box.right <= 0 || box.bottom <= 0 ||
    box.left >= window.innerWidth || box.top >= window.innerHeight);
}

