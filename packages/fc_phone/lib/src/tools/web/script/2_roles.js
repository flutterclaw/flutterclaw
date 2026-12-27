const inputRoles = {
  button: 'button', submit: 'button', reset: 'button', image: 'button', file: 'file field',
  password: 'password field', checkbox: 'checkbox', radio: 'radio', range: 'slider', number: 'spinbutton', search: 'searchbox',
  color: 'color field', date: 'date field', time: 'time field', month: 'month field',
  week: 'week field', 'datetime-local': 'date and time field',
};
const tagRoles = {
  button: 'button', summary: 'button', textarea: 'textbox', nav: 'navigation', main: 'main',
  aside: 'complementary', article: 'article', ul: 'list', ol: 'list', menu: 'list', li: 'item',
  dl: 'list', table: 'table', tr: 'row', td: 'cell', th: 'cell', dialog: 'dialog',
  fieldset: 'group', details: 'group', progress: 'progressbar', meter: 'meter', output: 'status',
  h1: 'heading', h2: 'heading', h3: 'heading', h4: 'heading', h5: 'heading', h6: 'heading',
  canvas: 'canvas', video: 'video', audio: 'audio', figure: 'figure', hr: 'separator', option: 'option',
};
// Roles that say what something is. Others are read as if they were not there.
const known = {};
{
  const names = 'button link checkbox radio switch tab menuitem menuitemcheckbox menuitemradio option ' +
    'treeitem textbox searchbox combobox listbox slider spinbutton heading img navigation main complementary ' +
    'article region form search banner contentinfo list listitem table grid treegrid row cell gridcell ' +
    'columnheader rowheader dialog alertdialog alert status log group radiogroup tablist tabpanel menu menubar ' +
    'toolbar tree figure progressbar meter scrollbar separator tooltip';
  let from = 0;
  for (let at = 0; at <= names.length; at++) {
    if (at === names.length || names.charAt(at) === ' ') {
      known[names.slice(from, at)] = true;
      from = at + 1;
    }
  }
}
const shortRoles = {
  listitem: 'item', gridcell: 'cell', columnheader: 'cell', rowheader: 'cell', grid: 'table', treegrid: 'table',
};
// Something the user operates. They have a reference and a name from what is in them.
const controls = {
  button: 1, link: 1, checkbox: 1, radio: 1, switch: 1, tab: 1, menuitem: 1, menuitemcheckbox: 1,
  menuitemradio: 1, option: 1, treeitem: 1, textbox: 1, searchbox: 1, combobox: 1, listbox: 1, slider: 1,
  spinbutton: 1, scrollbar: 1, 'file field': 1, 'color field': 1, 'date field': 1, 'time field': 1,
  'month field': 1, 'week field': 1, 'date and time field': 1, 'password field': 1,
};
const nameFromContent = {
  button: 1, link: 1, checkbox: 1, radio: 1, switch: 1, tab: 1, menuitem: 1, menuitemcheckbox: 1,
  menuitemradio: 1, option: 1, treeitem: 1, heading: 1, tooltip: 1, cell: 1, row: 1,
};
// Containers worth a line only when somebody gave them a name.
const onlyNamed = { region: 1, form: 1, group: 1, figure: 1, banner: 1, contentinfo: 1, complementary: 1 };

function roleOf(el) {
  const given = squeeze(attribute(el, 'role')).toLowerCase();
  if (given) {
    const space = given.indexOf(' ');
    const first = space < 0 ? given : given.slice(0, space);
    if (known[first]) {
      if (first === 'img' && el.localName === 'canvas') return 'canvas';
      return shortRoles[first] || first;
    }
    if ((first === 'none' || first === 'presentation') && !isFocusable(el)) return '';
  }
  return nativeRole(el);
}

function nativeRole(el) {
  const tag = el.localName;
  switch (tag) {
    case 'a':
    case 'area':
      return el.hasAttribute('href') ? 'link' : '';
    case 'input': {
      const type = el.type;
      if (type === 'hidden') return '';
      if (el.hasAttribute('list') && !inputRoles[type]) return 'combobox';
      return inputRoles[type] || 'textbox';
    }
    case 'select':
      return el.multiple || el.size > 1 ? 'listbox' : 'combobox';
    case 'img':
      return el.getAttribute('alt') === '' && !el.title && !attribute(el, 'aria-label') ? '' : 'img';
    case 'svg':
      return attribute(el, 'aria-label') || attribute(el, 'aria-labelledby') || el.querySelector(':scope > title')
        ? 'img' : '';
    case 'section':
      return 'region';
    case 'form':
      return 'form';
    case 'search':
      return 'search';
    case 'header':
    case 'footer':
      return closest(parentOf(el), (at) => sectioning[at.localName]) ? '' :
        tag === 'header' ? 'banner' : 'contentinfo';
  }
  if (typeof tagRoles[tag] === 'string') return tagRoles[tag];
  return isEditable(el) ? 'textbox' : '';
}
const sectioning = { article: 1, aside: 1, main: 1, nav: 1, section: 1 };

function isFocusable(el) {
  return el.tabIndex >= 0;
}

// The outermost element of something the user can write in directly.
function isEditable(el) {
  if (!el.isContentEditable || !el.hasAttribute('contenteditable')) return false;
  const parent = parentOf(el);
  return !(parent && parent.isContentEditable);
}

function isField(el) {
  const tag = el.localName;
  return tag === 'input' || tag === 'textarea' || tag === 'select' || el.isContentEditable === true;
}

// What must never leave the page: passwords, codes and card numbers.
const secretHints = /(^|\s)(current-password|new-password|one-time-code|cc-number|cc-csc|cc-exp\S*)(\s|$)/;
const secretNames = /passw|passcode|kennwort|contrase|(^|[^a-z])(pin|pwd|mdp|senha|cvv2?|cvc2?|csc|otp|ssn)([^a-z]|$)|card.?(num|no)|cc.?num|security.?code|iban/i;
// The same in the words in front of a field, whose name can be made by a machine.
const secretWords = /%secretWords%/iu;
const cardDigits = /%cardDigits%/;

function isSecret(el) {
  if (el.localName !== 'input' && el.localName !== 'textarea') return false;
  if (el.type === 'password' || state.secrets && state.secrets.has(el)) {
    // A field stays one when the page shows its text.
    (state.secrets || (state.secrets = new WeakSet())).add(el);
    return true;
  }
  if (secretHints.test(attribute(el, 'autocomplete').toLowerCase())) return true;
  return el.type !== 'checkbox' && el.type !== 'radio' && el.type !== 'submit' && el.type !== 'button' &&
    el.type !== 'hidden' && (secretNames.test(attribute(el, 'name') + ' ' + el.id) ||
      // Large ones often ask not to write such things there.
      el.localName === 'input' && secretWords.test(wordsAt(el)) || isCardNumber(el.value));
}

// Everything that tells people what a field is for. Not its name: that can hold
// the values of other fields, which would ask here again.
function wordsAt(el) {
  let text = attribute(el, 'aria-label');
  eachLabel(el, (label) => { text += ' ' + label.textContent; });
  for (let i = 0; el.labels && i < el.labels.length; i++) text += ' ' + el.labels[i].textContent;
  return cut(squeeze(text + ' ' + attribute(el, 'placeholder') + ' ' + attribute(el, 'title')), 300);
}

// The last digit of a card checks the others.
function isCardNumber(text) {
  const digits = text.replace(/[\s-]/g, '');
  if (!cardDigits.test(digits)) return false;
  let sum = 0;
  for (let i = 0; i < digits.length; i++) {
    const digit = +digits.charAt(digits.length - 1 - i) * (i & 1 ? 2 : 1);
    sum += digit > 9 ? digit - 9 : digit;
  }
  return sum % 10 === 0;
}
