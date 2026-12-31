import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate } from 'node:timers/promises';
import { loadEvents, saveEvents } from '../web/calendar-core.js';

// Node has no HTML controls. Give the real app handlers event targets and form values,
// leaving layout, native validation and focus traversal to browser tests.
function element() {
  const parts = new Map();
  return Object.assign(new EventTarget(), {
    dataset: {}, style: { setProperty() {} }, classList: { toggle() {}, add() {}, contains: () => false },
    children: [], lastElementChild: {}, append() {}, replaceChildren() {}, remove() {},
    setAttribute() {}, removeAttribute() {}, before() {}, querySelectorAll: () => [],
    focus() { document.activeElement = this; },
    querySelector(selector) {
      if (!parts.has(selector)) parts.set(selector, element());
      return parts.get(selector);
    },
    setCustomValidity(message) { this.validationMessage = message; },
    showModal() { this.open = true; },
    close() { this.open = false; this.dispatchEvent(new Event('close')); },
  });
}

async function calendar(t, events = []) {
  const data = new Map([['dayfold.show-samples', '0']]);
  const storage = { getItem: key => data.get(key) ?? null, setItem: (key, value) => data.set(key, value) };
  saveEvents(events, storage);
  const locks = { request: async (_, write) => write() };
  const page = element();
  let dialog;
  const document = Object.assign(element(), {
    body: element(),
    querySelector: selector => selector.endsWith('[open]') ? (dialog?.open ? dialog : null) : page.querySelector(selector),
    createElement(tag) {
      if (tag !== 'dialog') return element();
      dialog = element();
      const form = dialog.querySelector('form');
      const names = ['title', 'location', 'notes', 'allDay', 'startDate', 'endDate', 'startTime', 'endTime'];
      form.elements = Object.fromEntries(names.map(name => [name, element()]));
      form.reportValidity = () => Object.values(form.elements).every(input => !input.validationMessage);
      form.querySelector('input[name="category"]:checked').value = 'work';
      dialog.querySelector('.ed-footer').querySelector('.ed-confirm').hidden = true;
      return dialog;
    },
  });
  const globals = {
    document, window: new EventTarget(), navigator: { locks }, localStorage: storage,
    matchMedia: () => Object.assign(new EventTarget(), { matches: true }),
    getComputedStyle: () => ({ getPropertyValue: () => '60px' }),
  };
  for (const [key, value] of Object.entries(globals)) {
    const old = Object.getOwnPropertyDescriptor(globalThis, key);
    Object.defineProperty(globalThis, key, { configurable: true, value });
    t.after(() => old ? Object.defineProperty(globalThis, key, old) : delete globalThis[key]);
  }
  t.mock.method(globalThis, 'fetch', async () => Response.json({}));
  t.mock.method(globalThis, 'setInterval', () => {});
  t.mock.method(globalThis, 'setTimeout', () => {});
  await import(`../web/app.js?${encodeURIComponent(t.name)}`);
  function open(selector = '#create') {
    page.querySelector(selector).onclick();
    const form = dialog.querySelector('form');
    const footer = dialog.querySelector('.ed-footer');
    return { dialog, form, fields: form.elements, footer, submit: () => form.dispatchEvent(new Event('submit')) };
  }
  return { open, storage, locks, page };
}

test('공간 부족으로 거부된 폼은 입력 원문을 유지하고 고쳐서 한 번만 저장한다', async t => {
  const { open, storage } = await calendar(t);
  t.mock.method(storage, 'setItem', () => {
    throw new DOMException('Synthetic quota full', 'QuotaExceededError');
  }, { times: 1 });
  const { dialog, form, fields, submit } = open();
  fields.title.value = '  거부된 입력 초안 ';
  fields.notes.value = ' 보존해야 할\n초안 ';
  fields.location.value = ' 회의실 ';
  fields.allDay.checked = true;
  fields.allDay.dispatchEvent(new Event('change'));
  form.querySelector('input[name="category"]:checked').value = 'project';
  const values = () => Object.values(fields).map(input => [input.value, input.checked, input.disabled]);
  const before = values();
  submit();
  await setImmediate();
  assert.equal(dialog.open, true);
  assert.equal(dialog.querySelector('.ed-body').inert, false);
  assert.equal(dialog.querySelector('.ed-footer').querySelector('.ed-primary').disabled, false);
  assert.deepEqual(values(), before);
  assert.deepEqual(loadEvents(storage), []);
  const message = dialog.querySelector('.ed-feedback').textContent;
  assert.match(message, /공간/);
  assert.doesNotMatch(message, /Synthetic|Quota/);
  fields.title.value = '다시 저장';
  submit();
  await setImmediate();
  assert.equal(dialog.open, false);
  assert.deepEqual(loadEvents(storage).map(e => [e.title, e.category, e.notes, e.location, e.allDay]),
    [['다시 저장', 'project', '보존해야 할\n초안', '회의실', true]]);
});

const original = {
  id: '회의', title: '원본', category: 'work', source: 'local', location: '', notes: '',
  start: '2099-12-30T09:00', end: '2099-12-30T10:00', allDay: false,
};

function deleteEvent(footer) {
  footer.querySelector('.ed-delete').dispatchEvent(new Event('click'));
  footer.querySelector('.ed-confirm').querySelector('[data-remove]').dispatchEvent(new Event('click'));
}

function escapeKey() {
  return Object.assign(new Event('keydown', { cancelable: true }), { key: 'Escape' });
}

function escape(dialog, { cancelable = true } = {}) {
  if (!dialog.dispatchEvent(escapeKey())) return;
  // The native default action sends cancel before closing.
  if (dialog.dispatchEvent(new Event('cancel', { cancelable }))) dialog.close();
}

// Node's EventTarget has no parent tree. Deliver a control's event to the listening container.
function bubble(container, type, control) {
  container.dispatchEvent(Object.defineProperty(new Event(type), 'target', { value: control }));
}

test('Escape로 닫기를 묻고 다시 Escape를 누르면 원문을 그대로 작성한다', async t => {
  const { open, storage } = await calendar(t);
  const { dialog, fields, footer, submit } = open();
  fields.title.value = '  초안 ';
  fields.notes.value = '첫 줄\n둘째 줄 ';
  escape(dialog);
  const prompt = footer.querySelector('.ed-confirm');
  assert.equal(dialog.open, true);
  assert.equal(prompt.hidden, false);
  assert.equal(document.activeElement, prompt.querySelector('[data-keep]'));
  assert.equal(document.activeElement.textContent, '계속 작성');
  submit();
  escape(dialog);
  await setImmediate();
  assert.equal(dialog.open, true);
  assert.equal(prompt.hidden, true);
  assert.equal(fields.title.value, '  초안 ');
  assert.equal(fields.notes.value, '첫 줄\n둘째 줄 ');
  assert.deepEqual(loadEvents(storage), []);
});

test('메모 복귀 직후 다시 Escape를 눌러도 취소 불가능한 기본 닫기가 확인을 건너뛰지 않는다', async t => {
  const { open, storage } = await calendar(t);
  const { dialog, fields, footer } = open();
  const prompt = footer.querySelector('.ed-confirm');
  const keep = prompt.querySelector('[data-keep]');
  fields.title.value = '독서 모임';
  fields.notes.value = '읽던 책과 메모 가져가기';
  fields.notes.focus();
  bubble(dialog.querySelector('.ed-body'), 'focusin', fields.notes);

  escape(dialog);
  assert.equal(document.activeElement, keep);
  keep.dispatchEvent(new Event('click'));
  assert.equal(document.activeElement, fields.notes);
  escape(dialog);
  assert.equal(prompt.hidden, false);
  escape(dialog);
  assert.equal(prompt.hidden, true);
  assert.equal(document.activeElement, fields.notes);
  escape(dialog, { cancelable: false });
  assert.equal(dialog.open, true);
  assert.equal(prompt.hidden, false);
  assert.equal(document.activeElement, keep);
  assert.equal(fields.title.value, '독서 모임');
  assert.equal(fields.notes.value, '읽던 책과 메모 가져가기');
  assert.deepEqual(loadEvents(storage), []);
});

test('확인 중에 다른 칸을 지나가도 쓰던 칸으로 돌아가고, 그 사이 고친 칸이 있으면 그 칸으로 돌아간다', async t => {
  const { open } = await calendar(t);
  const { dialog, form, fields } = open();
  const body = dialog.querySelector('.ed-body');
  fields.notes.value = '읽던 책과 메모 가져가기';
  bubble(body, 'focusin', fields.notes);
  escape(dialog);
  bubble(body, 'focusin', fields.title);
  escape(dialog);
  assert.equal(document.activeElement, fields.notes);

  escape(dialog);
  bubble(body, 'focusin', fields.title);
  fields.title.value = '독서 모임';
  bubble(form, 'input', fields.title);
  escape(dialog);
  assert.equal(document.activeElement, fields.title);
});

test('삭제를 묻는 중의 Escape는 확인만 닫고 고치던 내용과 일정을 남긴다', async t => {
  const { open, storage } = await calendar(t, [original]);
  const { dialog, fields, footer } = open('#next-event');
  const prompt = footer.querySelector('.ed-confirm');
  const remove = footer.querySelector('.ed-delete');
  for (const notes of ['', '고치던 메모']) {
    fields.notes.value = notes;
    remove.dispatchEvent(new Event('click'));
    assert.equal(prompt.hidden, false);
    escape(dialog);
    assert.equal(dialog.open, true);
    assert.equal(prompt.hidden, true);
    assert.equal(document.activeElement, remove);
    assert.equal(fields.notes.value, notes);
  }
  await setImmediate();
  assert.deepEqual(loadEvents(storage), [original]);
});

test('조합 중이거나 이미 처리된 Escape와 키 반복은 편집과 확인 사이를 전환하지 않는다', async t => {
  const { open } = await calendar(t);
  const { dialog, fields, footer } = open();
  const prompt = footer.querySelector('.ed-confirm');
  fields.notes.value = '작성 중';
  for (const hidden of [true, false]) {
    const handled = escapeKey();
    handled.preventDefault();
    dialog.dispatchEvent(handled);
    assert.equal(prompt.hidden, hidden);
    assert.equal(dialog.dispatchEvent(Object.assign(escapeKey(), { isComposing: true })), true);
    assert.equal(prompt.hidden, hidden);
    assert.equal(dialog.dispatchEvent(Object.assign(escapeKey(), { repeat: true })), false);
    assert.equal(prompt.hidden, hidden);
    assert.equal(dialog.open, true);
    if (hidden) escape(dialog);
  }
});

test('분류만 바꿔도 상단 닫기로 확인하고 계속 작성한 뒤 변경만 버린다', async t => {
  const { open, storage } = await calendar(t, [original]);
  const { dialog, form, footer, fields } = open('#next-event');
  const category = form.querySelector('input[name="category"]:checked');
  category.value = 'project';
  dialog.querySelector('.ed-close').dispatchEvent(new Event('click'));
  assert.equal(dialog.open, true);
  const prompt = footer.querySelector('.ed-confirm');
  prompt.querySelector('[data-keep]').dispatchEvent(new Event('click'));
  assert.equal(category.value, 'project');
  assert.equal(document.activeElement, fields.title);
  footer.querySelector('.ed-cancel').dispatchEvent(new Event('click'));
  assert.equal(prompt.hidden, false);
  const discard = prompt.querySelector('[data-remove]');
  assert.equal(discard.textContent, '변경 버리기');
  discard.dispatchEvent(new Event('click'));
  await setImmediate();
  assert.equal(dialog.open, false);
  assert.deepEqual(loadEvents(storage), [original]);
});

test('하단 취소에서 계속 작성해도 이후의 일정 삭제 확인과 취소는 구분된다', async t => {
  const { open, storage } = await calendar(t, [original]);
  const { dialog, fields, footer } = open('#next-event');
  fields.allDay.checked = true;
  fields.allDay.dispatchEvent(new Event('change'));
  footer.querySelector('.ed-cancel').dispatchEvent(new Event('click'));
  assert.equal(dialog.open, true);
  const prompt = footer.querySelector('.ed-confirm');
  const keep = prompt.querySelector('[data-keep]');
  keep.dispatchEvent(new Event('click'));
  assert.equal(fields.allDay.checked, true);
  footer.querySelector('.ed-delete').dispatchEvent(new Event('click'));
  assert.equal(keep.textContent, '삭제 취소');
  keep.dispatchEvent(new Event('click'));
  assert.equal(dialog.open, true);
  assert.equal(prompt.hidden, true);
  assert.deepEqual(loadEvents(storage), [original]);
});

test('빈 새 일정, 변경 없는 일정, 원래 시각으로 되돌린 일정은 바로 닫힌다', async t => {
  const { open } = await calendar(t, [original]);
  const blank = open();
  escape(blank.dialog);
  assert.equal(blank.dialog.open, false);
  const unchanged = open('#next-event');
  unchanged.dialog.querySelector('.ed-close').dispatchEvent(new Event('click'));
  assert.equal(unchanged.dialog.open, false);
  const { dialog, fields, footer, form } = open('#next-event');
  for (const time of ['10:30', '09:00']) {
    fields.startTime.value = time;
    form.dispatchEvent(new Event('input'));
    fields.startTime.dispatchEvent(new Event('change'));
  }
  assert.equal(fields.endTime.value, '10:00');
  footer.querySelector('.ed-cancel').dispatchEvent(new Event('click'));
  assert.equal(dialog.open, false);
});

test('읽기 전용 일정의 닫기는 작성 확인을 거치지 않는다', async t => {
  const { open } = await calendar(t, [{ ...original, source: 'google' }]);
  const { dialog } = open('#next-event');
  dialog.querySelector('.ed-close').dispatchEvent(new Event('click'));
  assert.equal(dialog.open, false);
});

test('저장이 거부된 뒤에도 닫기 확인에서 돌아와 초안을 수정하고 저장한다', async t => {
  const { open, storage } = await calendar(t);
  t.mock.method(storage, 'setItem', () => { throw new Error('write refused'); }, { times: 1 });
  const { dialog, fields, footer, submit } = open();
  fields.title.value = '미저장';
  submit();
  await setImmediate();
  escape(dialog);
  assert.equal(dialog.open, true);
  footer.querySelector('.ed-confirm').querySelector('[data-keep]').dispatchEvent(new Event('click'));
  assert.equal(fields.title.value, '미저장');
  fields.title.value = '수정 후 저장';
  submit();
  await setImmediate();
  assert.equal(dialog.open, false);
  assert.deepEqual(loadEvents(storage).map(event => event.title), ['수정 후 저장']);
});

for (const action of ['수정', '삭제']) {
  test(`다른 창의 최신본을 이전 폼으로 ${action}하지 않고 초안도 유지한다`, async t => {
    const { storage, locks, open } = await calendar(t, [original]);
    const { dialog, fields, submit, footer } = open('#next-event');
    fields.title.value = '첫 창의 수정';
    const latest = { ...original, notes: '두 번째 창의 저장' };
    locks.request = async (_, write) => {
      saveEvents([latest], storage);
      return write();
    };
    if (action === '수정') submit();
    else deleteEvent(footer);
    await setImmediate();
    assert.deepEqual(loadEvents(storage), [latest]);
    assert.equal(dialog.open, true);
    assert.equal(fields.title.value, '첫 창의 수정');
    assert.match(dialog.querySelector('.ed-feedback').textContent, /다른 창/);
  });
}

test('잠금 API 없이도 공백 제목을 고친 뒤 같은 일정을 수정하고 삭제한다', async t => {
  const { storage, open } = await calendar(t, [original]);
  navigator.locks = undefined;
  const editor = open('#next-event');
  editor.fields.title.value = '  ';
  editor.submit();
  assert.ok(editor.fields.title.validationMessage);
  assert.deepEqual(loadEvents(storage), [original]);
  editor.fields.title.value = '수정한 제목';
  editor.form.dispatchEvent(new Event('input'));
  editor.submit();
  await setImmediate();
  assert.equal(editor.dialog.open, false);
  assert.deepEqual(loadEvents(storage), [{ ...original, title: '수정한 제목' }]);
  const reopened = open('#next-event');
  deleteEvent(reopened.footer);
  await setImmediate();
  assert.equal(reopened.dialog.open, false);
  assert.deepEqual(loadEvents(storage), []);
});

test('잠금 대기 중 중복 제출과 닫기 후 늦은 저장이 새 날짜와 편집기를 건드리지 않는다', async t => {
  const { storage, open, locks, page } = await calendar(t);
  let release;
  const held = new Promise(resolve => { release = resolve; });
  const queued = [];
  locks.request = (name, write) => { queued.push(name); return held.then(write); };
  const first = open();
  first.fields.title.value = '늦게 저장';
  first.submit();
  first.submit();
  await setImmediate();
  assert.deepEqual(queued, ['dayfold.write']);
  assert.equal(first.dialog.open, true);
  assert.equal(first.dialog.dispatchEvent(escapeKey()), true);
  first.footer.querySelector('.ed-cancel').dispatchEvent(new Event('click'));
  assert.equal(first.dialog.open, false);
  page.querySelector('#next').onclick();
  const period = page.querySelector('#period-title').textContent;
  const next = open();
  next.fields.title.value = '새 초안';
  release();
  await setImmediate();
  assert.deepEqual(loadEvents(storage).map(e => e.title), ['늦게 저장']);
  assert.equal(page.querySelector('#period-title').textContent, period);
  assert.equal(next.dialog.open, true);
  assert.equal(next.fields.title.value, '새 초안');
});

test('닫은 창의 지연된 쓰기 실패가 새 편집기에 오류를 표시하지 않는다', async t => {
  const { storage, open, locks, page } = await calendar(t);
  let reject;
  locks.request = () => new Promise((_, fail) => { reject = fail; });
  const first = open();
  first.fields.title.value = '이전 초안';
  first.submit();
  first.dialog.close();
  const next = open();
  next.fields.title.value = '새 초안';
  reject(new Error('raw storage error'));
  await setImmediate();
  assert.deepEqual(loadEvents(storage), []);
  assert.equal(next.dialog.open, true);
  assert.equal(next.fields.title.value, '새 초안');
  assert.ok(!next.dialog.querySelector('.ed-feedback').textContent);
  assert.ok(!page.querySelector('#notice').textContent);
});
