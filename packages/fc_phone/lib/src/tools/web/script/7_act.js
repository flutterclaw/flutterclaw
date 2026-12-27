// Doing something with one element.

// Brings the element into view and finds a point where a tap reaches it.
function aim() {
  let el = byRef(args.ref);
  if (!el) return { stale: true };
  let target = el;
  let point = reach(target);
  // A field that is drawn by its label.
  if (!point.isFree && el.labels && el.labels.length && (el.type === 'checkbox' || el.type === 'radio' || el.type === 'file')) {
    const other = reach(el.labels[0]);
    if (other.isFree) {
      target = el.labels[0];
      point = other;
    }
  }
  if (!point.isFree) return { isHidden: point.isHidden === true, cover: point.cover || '', coverRef: point.coverRef || '' };
  guard(target);
  return { x: point.x, y: point.y };
}

function reach(el) {
  if (!el.getClientRects().length) return { isHidden: true };
  el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
  const boxes = el.getClientRects();
  const win = el.ownerDocument.defaultView;
  let cover = null;
  let wasInView = false;
  for (let i = 0; i < boxes.length && i < 4; i++) {
    const box = boxes[i];
    const left = Math.max(box.left, 0);
    const top = Math.max(box.top, 0);
    const width = Math.min(box.right, win.innerWidth) - left;
    const height = Math.min(box.bottom, win.innerHeight) - top;
    if (width < 1 || height < 1) continue;
    wasInView = true;
    for (let tried = 0; tried < 5; tried++) {
      const x = left + width * (tried === 0 ? 0.5 : tried & 1 ? 0.2 : 0.8);
      const y = top + height * (tried === 0 ? 0.5 : tried < 3 ? 0.25 : 0.75);
      const hit = deepest(el.ownerDocument, x, y);
      if (hit && (contains(el, hit) || isTransparent(el) && contains(hit, el))) {
        const outer = outside(el, x, y);
        if (outer) return { isFree: true, x: outer.x, y: outer.y };
      }
      if (hit && !cover) cover = hit;
    }
  }
  if (!wasInView || !cover) return { isHidden: true };
  const over = overlayOf(cover) || cover;
  return {
    cover: cut(squeeze(attribute(over, 'aria-label') || textFor(over, { isTop: true, fromContent: true, seen: new Set() })), 80) || over.localName,
    coverRef: refOf(over),
  };
}

// Taps on such an element reach what is behind it, which may be its own parent.
function isTransparent(el) {
  return styleOf(el).pointerEvents === 'none';
}

function deepest(root, x, y) {
  let hit = root.elementFromPoint(x, y);
  while (hit && hit.shadowRoot) {
    const inside = hit.shadowRoot.elementFromPoint(x, y);
    if (!inside || inside === hit) break;
    hit = inside;
  }
  return hit;
}

// The point in the coordinates of the page, if no frame around hides it.
function outside(el, x, y) {
  let win = el.ownerDocument.defaultView;
  while (win !== window) {
    const frame = win.frameElement;
    const box = frame.getBoundingClientRect();
    x += box.left + frame.clientLeft;
    y += box.top + frame.clientTop;
    win = frame.ownerDocument.defaultView;
    const hit = deepest(frame.ownerDocument, x, y);
    if (hit !== frame) return null;
  }
  return { x: x, y: y };
}

const pointerEvents = ['pointerdown', 'mousedown', 'touchstart', 'pointerup', 'mouseup', 'touchend', 'click'];

// Pages move. A tap that would reach something else than what was meant is
// kept from the page.
function guard(target) {
  release();
  const doc = target.ownerDocument;
  const held = { doc: doc, hit: '', wrong: null };
  held.listen = (event) => {
    const hit = event.composedPath ? event.composedPath()[0] : event.target;
    const isMeant = contains(target, hit) || isTransparent(target) || isLabelFor(target, hit);
    if (!event.isTrusted) {
      // Where the system has no touch for apps, a script sends all events of one
      // to what its finger comes down on. The page sends events of its own as well.
      if (event.type === 'pointerdown' && held.hit !== 'yes') {
        held.hit = isMeant ? 'yes' : 'no';
        held.wrong = isMeant ? null : hit;
      }
      if (hit !== held.wrong) return;
    } else if (isMeant) {
      if (!held.hit) held.hit = 'yes';
      return;
    } else {
      // A label sends a second click to its field.
      if (held.hit === 'yes' && event.type === 'click' && event.detail === 0) return;
      held.hit = 'no';
    }
    event.preventDefault();
    event.stopImmediatePropagation();
  };
  for (let i = 0; i < pointerEvents.length; i++) {
    doc.defaultView.addEventListener(pointerEvents[i], held.listen, { capture: true, passive: false });
  }
  state.guard = held;
}

function isLabelFor(target, hit) {
  return target.localName === 'label' && target.control === hit;
}

function release() {
  const held = state.guard;
  state.guard = null;
  if (!held) return { hit: '' };
  const win = held.doc.defaultView;
  for (let i = 0; win && i < pointerEvents.length; i++) win.removeEventListener(pointerEvents[i], held.listen, true);
  return { hit: held.hit };
}

function changed(el) {
  const win = el.ownerDocument.defaultView;
  el.dispatchEvent(new win.Event('change', { bubbles: true }));
}

function typed(el, text) {
  const win = el.ownerDocument.defaultView;
  el.dispatchEvent(new win.InputEvent('input', {
    bubbles: true, composed: true, inputType: 'insertText', data: text,
  }));
}

// Puts the text there the way the browser does, past what frameworks put over
// the property of a single element.
function setValue(el, text) {
  const win = el.ownerDocument.defaultView;
  const type = el.localName === 'textarea' ? win.HTMLTextAreaElement : win.HTMLInputElement;
  Object.getOwnPropertyDescriptor(type.prototype, 'value').set.call(el, text);
}

function fill() {
  const el = byRef(args.ref);
  if (!el) return { stale: true };
  const text = args.text;
  if (isSecret(el) || isCardNumber(text)) {
    return { problem: 'Passwords, codes and card numbers are only for the user, who types them after browser_ask_user.' };
  }
  if (el.matches(':disabled') || el.readOnly === true) return { problem: 'It cannot be changed.' };
  el.scrollIntoView({ block: 'center', behavior: 'instant' });
  if (el.localName === 'select') return choose(el, text);
  if (el.type === 'checkbox' || el.type === 'radio') return { problem: 'It has no text. Leave "text" out to tap it.' };
  if (el.type === 'file') return { problem: 'It takes a file. Use "file" instead of "text".' };
  if (el.localName === 'input' || el.localName === 'textarea') {
    if (el.maxLength >= 0 && text.length > el.maxLength) {
      return { problem: 'It takes at most ' + el.maxLength + ' characters.' };
    }
    el.focus({ preventScroll: true });
    const before = el.value;
    setValue(el, text);
    if (text && !el.value) {
      setValue(el, before);
      return { problem: formatOf(el) };
    }
    typed(el, text);
    changed(el);
    return { value: el.isConnected ? cut(squeeze(el.value), 200) : cut(squeeze(text), 200) };
  }
  if (el.isContentEditable) {
    el.focus({ preventScroll: true });
    const doc = el.ownerDocument;
    const selection = doc.defaultView.getSelection();
    selection.selectAllChildren(el);
    const isDone = text ? doc.execCommand('insertText', false, text) : doc.execCommand('delete');
    if (!isDone || text && squeeze(el.innerText).indexOf(cut(squeeze(text), 20).replace('…', '')) < 0) {
      el.textContent = text;
      typed(el, text);
    }
    return { value: cut(squeeze(el.innerText), 200) };
  }
  return { problem: 'Nothing can be written there.' };
}

function formatOf(el) {
  const formats = {
    date: '2027-03-31', time: '14:30', month: '2027-03', week: '2027-W13',
    'datetime-local': '2027-03-31T14:30', number: '12.5', color: '#ff0000',
  };
  const example = formats[el.type];
  return 'It does not take this text.' + (example ? ' Write it like ' + example + '.' : '');
}

function choose(el, text) {
  const wanted = squeeze(text).toLowerCase();
  let found = null;
  let near = '';
  let count = 0;
  for (let i = 0; i < el.options.length; i++) {
    const option = el.options[i];
    const name = squeeze(option.label || option.text);
    if (name.toLowerCase() === wanted || option.value === text) {
      if (option.disabled) return { problem: 'The option ' + quoted(name) + ' is not available.' };
      found = option;
      break;
    }
    if (name.toLowerCase().indexOf(wanted) >= 0 && count < 20) {
      near += (near ? ', ' : '') + quoted(cut(name, 60));
      count++;
    }
  }
  if (!found) return { problem: 'It has no option ' + quoted(cut(text, 60)) + '.' + (near ? ' There are ' + near + '.' : '') };
  el.focus({ preventScroll: true });
  if (!el.multiple) el.selectedIndex = found.index;
  else found.selected = !found.selected;
  typed(el, text);
  changed(el);
  return { value: cut(squeeze(found.label || found.text), 200) };
}

// Puts dots over secret fields while a picture is taken. What another site shows
// in a frame for a payment cannot be told apart, so all of it goes.
async function veil() {
  unveil();
  const undo = state.unveil = [];
  const cover = (el, property, value) => {
    const before = el.style.getPropertyValue(property);
    const priority = el.style.getPropertyPriority(property);
    const hadStyle = el.hasAttribute('style');
    el.style.setProperty(property, value, 'important');
    push(undo, () => {
      el.style.setProperty(property, before, priority);
      if (!hadStyle && !attribute(el, 'style')) el.removeAttribute('style');
    });
  };
  eachField(document, (el) => {
    if (el.type !== 'password' && isSecret(el)) cover(el, '-webkit-text-security', 'disc');
  });
  const frames = document.querySelectorAll('iframe');
  for (let i = 0; i < frames.length; i++) {
    const words = attribute(frames[i], 'name') + ' ' + attribute(frames[i], 'title') + ' ' + attribute(frames[i], 'src');
    if (!documentOf(frames[i]) && /card|payment|cvv|cvc|hosted.?field/i.test(words)) cover(frames[i], 'opacity', '0');
  }
  // Until it is drawn. Pages nobody looks at may not draw at all. Not with
  // `Promise`, which a page can have replaced.
  await {
    then: (done) => {
      requestAnimationFrame(() => requestAnimationFrame(done));
      setTimeout(done, 200);
    },
  };
  return {};
}

function unveil() {
  const undo = state.unveil || [];
  state.unveil = null;
  for (let i = 0; i < undo.length; i++) undo[i]();
  return {};
}

// Gives a file of the workspace to a file field.
function giveFile() {
  const el = byRef(args.ref);
  if (!el) return { stale: true };
  if (el.localName !== 'input' || el.type !== 'file') return { problem: 'It does not take a file.' };
  const binary = atob(args.data);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  const win = el.ownerDocument.defaultView;
  const transfer = new win.DataTransfer();
  transfer.items.add(new win.File([bytes], args.name, { type: args.type }));
  el.files = transfer.files;
  typed(el, null);
  changed(el);
  return { value: args.name };
}

// Enter, as on a keyboard: scripts of the page come first, then its form.
function submit() {
  const el = byRef(args.ref);
  if (!el) return { stale: true };
  const win = el.ownerDocument.defaultView;
  const key = (type) => el.dispatchEvent(new win.KeyboardEvent(type, {
    key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true, composed: true,
  }));
  const isLeft = key('keydown') && key('keypress');
  if (el.isConnected) key('keyup');
  if (isLeft && el.isConnected && el.form && el.localName === 'input') {
    const button = buttonFor(el);
    if (button) button.click();
    else if (el.form.requestSubmit) el.form.requestSubmit();
    // iOS 15 does not have it.
    else if (el.form.dispatchEvent(new win.Event('submit', { bubbles: true, cancelable: true }))) el.form.submit();
  }
  return {};
}

function scroll() {
  let el = null;
  if (args.ref) {
    el = byRef(args.ref);
    if (!el) return { stale: true };
    el = closest(el, canScroll);
  }
  if (!el) el = document.scrollingElement || document.documentElement;
  // A page whose body stands still and whose content moves.
  if (!args.ref && el.scrollHeight <= el.clientHeight + 4) {
    const middle = deepest(document, window.innerWidth / 2, window.innerHeight / 2);
    el = middle && closest(middle, canScroll) || el;
  }
  const isPage = el === document.scrollingElement || el === document.documentElement;
  const height = isPage ? window.innerHeight : el.clientHeight;
  const before = el.scrollTop;
  const to = args.direction === 'top' ? 0 : args.direction === 'bottom' ? el.scrollHeight :
    before + (args.direction === 'up' ? -1 : 1) * height * 0.85;
  el.scrollTo({ top: to, behavior: 'instant' });
  return {
    moved: Math.round(el.scrollTop - before),
    percent: el.scrollHeight <= height ? 100 : Math.round(100 * (el.scrollTop + height) / el.scrollHeight),
  };
}

function canScroll(el) {
  if (el.scrollHeight <= el.clientHeight + 4) return false;
  const overflow = styleOf(el).overflowY;
  return overflow === 'auto' || overflow === 'scroll' || overflow === 'overlay';
}
