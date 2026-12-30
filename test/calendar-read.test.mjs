import assert from 'node:assert/strict';
import test from 'node:test';
import { dateKey } from '../web/calendar-core.js';

// Node has no DOM. Start the real app on event targets that keep what it writes to them;
// Chrome checks layout, focus and native storage events.
function element() {
  const parts = new Map();
  return Object.assign(new EventTarget(), {
    dataset: {}, style: { setProperty() {} }, classList: { toggle() {}, add() {}, contains: () => false },
    children: [], lastElementChild: {}, append() {}, replaceChildren() {}, remove() {},
    setAttribute() {}, removeAttribute() {}, querySelectorAll: () => [],
    focus() { document.activeElement = this; },
    querySelector(selector) {
      if (!parts.has(selector)) parts.set(selector, element());
      return parts.get(selector);
    },
  });
}

const day = dateKey(new Date());
const event = (id, category) => ({
  id, title: id, category, start: day + 'T09:00', end: day + 'T10:00',
  allDay: false, location: '', notes: '', source: 'local',
});
const EVENTS = 'calendar.events.v1', SAMPLES = 'dayfold.samples.v1', FILTERS = 'dayfold.filters';
const saved = JSON.stringify([event('회의', 'work'), event('산책', 'exercise')]);
const samples = JSON.stringify([event('예시', 'date')]);

async function start(t, entries) {
  const data = new Map(Object.entries(entries));
  const created = [];
  const page = element();
  const window = new EventTarget();
  const document = Object.assign(element(), {
    body: element(),
    querySelector: selector => selector.endsWith('[open]') ? null : page.querySelector(selector),
    createElement() {
      created.push(element());
      return created.at(-1);
    },
  });
  const globals = {
    document, window, matchMedia: () => new EventTarget(),
    getComputedStyle: () => ({ getPropertyValue: () => '60px' }),
    localStorage: { getItem: key => data.get(key) ?? null, setItem: (key, value) => data.set(key, value) },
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
  const text = selector => String(page.querySelector(selector).textContent ?? '');
  return {
    data, page, text,
    week: () => text('#week-count'),
    status: () => page.querySelector('#read-status').hidden === false
      ? text('#read-status-text').replaceAll('\u00a0', ' ') : null,
    writeElsewhere(key, value) {
      data.set(key, value);
      window.dispatchEvent(Object.assign(new Event('storage'), { key }));
    },
    choose(category, checked) {
      const input = created.map(node => node.querySelector('input')).find(node => node.dataset.category === category);
      input.checked = checked;
      input.dispatchEvent(new Event('change'));
    },
  };
}

test('개인 일정을 읽지 못하면 0건이라 하지 않고 원문을 둔 채 다시 읽을 수 있다', async t => {
  const app = await start(t, { [EVENTS]: '{', [SAMPLES]: samples });
  assert.doesNotMatch(app.week(), /\d/);
  assert.doesNotMatch(app.text('.upcoming-title'), /없어요/);
  assert.match(app.status(), /개인 일정.*예시 일정만/);
  app.page.querySelector('#reload-data').onclick();
  assert.match(app.status(), /다시 읽었지만/);
  assert.deepEqual([...app.data], [[EVENTS, '{'], [SAMPLES, samples]]);
  app.data.set(EVENTS, saved);
  app.page.querySelector('#reload-data').onclick();
  assert.equal(app.week(), '3');
  assert.equal(app.status(), null);
});

test('예시만 읽지 못하면 개인 일정과 뒤에 읽는 카테고리 설정은 그대로 쓴다', async t => {
  const app = await start(t, { [EVENTS]: saved, [SAMPLES]: '{}', [FILTERS]: '["work"]' });
  assert.equal(app.week(), '1');
  assert.match(app.status(), /예시 일정/);
  assert.doesNotMatch(app.text('#visible-count'), /예시 일정 포함/);
});

test('카테고리 설정만 읽지 못하면 모두 보여 주고 다시 고를 때 그 설정만 저장한다', async t => {
  const app = await start(t, { [EVENTS]: saved, [SAMPLES]: samples, [FILTERS]: '[' });
  assert.equal(app.week(), '3');
  assert.match(app.status(), /카테고리/);
  assert.doesNotMatch(app.status() + app.text('#notice'), /[A-Za-z]/);
  app.choose('work', false);
  assert.equal(app.status(), null);
  assert.deepEqual(Object.fromEntries(app.data), {
    [EVENTS]: saved, [SAMPLES]: samples, [FILTERS]: '["project","exercise","personal","date"]',
  });
  app.writeElsewhere(FILTERS, '{}');
  assert.equal(app.week(), '3');
  assert.match(app.status(), /카테고리/);
});

test('다른 창이 일정을 손상시키면 마지막으로 읽은 일정임을 밝히고 복구되면 안내를 거둔다', async t => {
  const app = await start(t, { [EVENTS]: saved, [SAMPLES]: samples });
  assert.equal(app.week(), '3');
  app.writeElsewhere(EVENTS, '{');
  assert.equal(app.week(), '3');
  assert.match(app.status(), /마지막으로 읽은/);
  app.writeElsewhere(EVENTS, '[]');
  assert.equal(app.week(), '1');
  assert.equal(app.status(), null);
});

test('예시를 모두 숨겼으면 예시만 보인다고 말하지 않는다', async t => {
  const app = await start(t, { [EVENTS]: '{', [SAMPLES]: samples, [FILTERS]: '[]' });
  assert.match(app.status(), /개인 일정/);
  assert.doesNotMatch(app.status(), /예시 일정만/);
  app.choose('date', true);
  assert.match(app.status(), /예시 일정만/);
});

test('다시 읽기에 초점이 있을 때 안내가 사라지면 본문으로 초점을 옮긴다', async t => {
  const app = await start(t, { [EVENTS]: '{', [SAMPLES]: samples });
  const button = app.page.querySelector('#reload-data'), main = app.page.querySelector('#main');
  button.focus();
  app.writeElsewhere(EVENTS, saved);
  assert.equal(app.status(), null);
  assert.ok(document.activeElement === main);
  app.writeElsewhere(EVENTS, '{');
  assert.ok(document.activeElement === main);
  button.focus();
  button.onclick();
  assert.ok(document.activeElement === button);
  app.data.set(EVENTS, saved);
  button.onclick();
  assert.ok(document.activeElement === main);
});

test('일정이 정말 없으면 기존 빈 안내를 보여 준다', async t => {
  const app = await start(t, { [EVENTS]: '[]', [SAMPLES]: '[]' });
  assert.equal(app.week(), '0');
  assert.equal(app.text('.upcoming-title'), '예정된 일정이 없어요');
  assert.equal(app.status(), null);
});
