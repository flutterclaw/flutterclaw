// Looking at one element.

// Where a frame of another site comes from, or an empty text.
function frameAddress(el) {
  if (el.localName !== 'iframe' && el.localName !== 'frame' || documentOf(el)) return '';
  try {
    const address = new URL(attribute(el, 'src'), el.ownerDocument.baseURI);
    return address.protocol === 'https:' || address.protocol === 'http:' ? address.href : '';
  } catch (_) {
    return '';
  }
}

// Whether a link opens a window of its own.
function opensWindow(link) {
  const target = attribute(link, 'target') || attribute(link.ownerDocument.querySelector('base[target]') || link, 'target');
  return !!target && !/^_(self|top|parent)$/i.test(target) && !link.ownerDocument.defaultView.frames[target];
}

// Whether a link is what sites open and close a part of the page with.
function isSwitch(link) {
  const around = parentOf(link);
  return attribute(link, 'role') === 'tab' || link.hasAttribute('aria-expanded') ||
    around && around.nodeType === 1 && attribute(around, 'role') === 'tab' && around.childElementCount === 1 ||
    /^(tab|pill|collapse|accordion|dropdown|modal)$/i.test(attribute(link, 'data-bs-toggle') || attribute(link, 'data-toggle'));
}

// What an element is, for the rule that decides whether the user must be asked.
function facts(el) {
  const role = frameAddress(el) ? 'frame' : roleOf(el) || 'clickable';
  const tag = el.localName;
  const form = el.form || closest(el, (at) => at.localName === 'form');
  const link = role === 'link' ? el : closest(el, (at) => at.localName === 'a' && at.hasAttribute('href'));
  const overlay = overlayOf(el);
  const scope = form || closest(el, (at) => {
    const own = attribute(at, 'role');
    return at.localName === 'dialog' || own === 'dialog' || own === 'form' || own === 'alertdialog';
  }) || el.ownerDocument;
  const type = tag === 'input' || tag === 'button' ? el.type : '';
  return {
    role: role,
    name: cut(role === 'frame' ? squeeze(attribute(el, 'title') || attribute(el, 'aria-label') || attribute(el, 'name')) : controls[role] ? nameOf(el, role) || hintOf(el) :
      squeeze(textFor(el, { isTop: true, fromContent: true, seen: new Set() })), 160),
    tag: tag,
    type: type,
    host: location.host,
    address: location.href,
    link: link && link.href && !link.hasAttribute('download') ? '' + (link.href.baseVal || link.href) : '',
    file: link && link.href && link.hasAttribute('download') ? '' + link.href : '',
    linkText: link ? attribute(link, 'href') : '',
    frame: frameAddress(el),
    opensWindow: !!link && opensWindow(link),
    isSwitch: link === el && isSwitch(link),
    isDownload: !!link && link.hasAttribute('download'),
    isDisabled: el.disabled === true || attribute(el, 'aria-disabled') === 'true' || el.matches(':disabled'),
    isField: isField(el),
    isEditable: isField(el) && el.readOnly !== true && type !== 'submit' && type !== 'button' && type !== 'reset' && type !== 'image',
    isSecret: isSecret(el),
    isSubmit: !!form && (type === 'submit' || type === 'image'),
    hasForm: !!form,
    isGetForm: !!form && attribute(form, 'method').toLowerCase() !== 'post' && attribute(form, 'method').toLowerCase() !== 'dialog' && form.hasAttribute('action'),
    hasSecrets: hasSecrets(scope),
    hasFields: hasFields(scope),
    isSearch: isSearch(el, role, form),
    opens: tag === 'summary' || el.hasAttribute('aria-expanded') || el.hasAttribute('aria-controls') ||
      !!attribute(el, 'aria-haspopup') && attribute(el, 'aria-haspopup') !== 'false' || el.hasAttribute('popovertarget'),
    isInOverlay: !!overlay,
    isAboutCookies: !!overlay && isAboutCookies(overlay),
    enters: entersWith(el),
  };
}

// The button that Enter in a field presses.
function buttonFor(el) {
  if (!el.form || el.localName !== 'input') return null;
  const parts = el.form.elements;
  for (let i = 0; i < parts.length; i++) {
    if ((parts[i].type === 'submit' || parts[i].type === 'image') && !parts[i].disabled) return parts[i];
  }
  return null;
}

function entersWith(el) {
  const button = buttonFor(el);
  return button ? cut(nameOf(button, 'button'), 160) : '';
}

function hasSecrets(scope) {
  let isFound = false;
  eachField(scope, (field) => {
    isFound = isFound || field.type !== 'hidden' && isSecret(field) && field.getClientRects().length > 0;
  });
  return isFound;
}

function hasFields(scope) {
  let isFound = false;
  eachField(scope, (field) => {
    if (isFound || field.type === 'hidden' || field.type === 'submit' || field.type === 'button') return;
    isFound = field.getClientRects().length > 0 && !isSearch(field, roleOf(field), field.form);
  });
  return isFound;
}

function isSearch(el, role, form) {
  if (role === 'searchbox' || attribute(el, 'enterkeyhint') === 'search') return true;
  if (closest(el, (at) => at.localName === 'search' || attribute(at, 'role') === 'search')) return true;
  return /^(q|s|query|search|suche|busca|buscar|recherche)$/i.test(attribute(el, 'name')) ||
    !!form && /search/i.test(attribute(form, 'action')) && attribute(form, 'method').toLowerCase() !== 'post';
}

// What lies over the page and holds the element.
function overlayOf(el) {
  return closest(el, (at) => {
    if (at === document.body) return false;
    const own = attribute(at, 'role');
    if (at.localName === 'dialog' || own === 'dialog' || own === 'alertdialog') return true;
    const position = styleOf(at).position;
    return position === 'fixed' || position === 'sticky';
  });
}

function isAboutCookies(overlay) {
  const text = attribute(overlay, 'aria-label') + ' ' + overlay.id + ' ' + attribute(overlay, 'class') + ' ' +
    textFor(overlay, { isTop: true, fromContent: true, seen: new Set() }).slice(0, 3000);
  return text.length < 3200 && /cookie|consent|gdpr/i.test(text);
}

function look() {
  const el = byRef(args.ref);
  return el ? facts(el) : { stale: true };
}
