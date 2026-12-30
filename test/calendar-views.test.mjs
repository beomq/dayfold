import assert from 'node:assert/strict';
import test from 'node:test';
import { renderCalendarView } from '../web/calendar-views.js';

// A 390px-wide week: 364px shows part of a 48px axis followed by seven 92px days.
const AXIS = 48, DAY = 92, VISIBLE = 364;

const descendants = node => node.children.filter(child => child instanceof FakeElement)
  .flatMap(child => [child, ...descendants(child)]);

// Exercise the view's actual handlers; painting, scroll clamping and native focus require a browser.
class FakeElement extends EventTarget {
  children = [];
  className = '';
  dataset = {};
  style = { setProperty() {} };
  classList = { add() {}, toggle() {}, contains: name => this.className.split(' ').includes(name) };
  clientWidth = VISIBLE;
  scrollLeft = 0;

  constructor(tag) { super(); this.tag = tag; }
  get offsetLeft() { return AXIS + DAY * (this.parent.children.indexOf(this) - 1); }
  get offsetWidth() { return this.className === 'cv-time-axis' ? AXIS : DAY; }
  getBoundingClientRect() { return { height: 24 * 56 }; }
  append(...items) {
    for (const item of items) if (item instanceof FakeElement) item.parent = this;
    this.children.push(...items);
  }
  replaceChildren(...items) { this.children = []; this.append(...items); }
  remove() { this.parent.children = this.parent.children.filter(child => child !== this); }
  querySelectorAll(selector) { return descendants(this).filter(node => node.classList.contains(selector.slice(1))); }
  querySelector(selector) { return this.querySelectorAll(selector)[0] ?? null; }
  setAttribute() {}
  focus() { document.focused = this; }
  showModal() { this.open = true; }
  close() { this.open = false; this.dispatchEvent(new Event('close')); }
}

function calendar(t) {
  const nodes = [];
  function createElement(tag) {
    const node = new FakeElement(tag);
    nodes.push(node);
    return node;
  }
  const previous = globalThis.document;
  const container = createElement('main'), body = createElement('body');
  const attached = () => [container, body].flatMap(descendants);
  globalThis.document = {
    createElement, body,
    get activeElement() { return attached().includes(this.focused) ? this.focused : body; },
  };
  t.after(() => {
    if (previous === undefined) delete globalThis.document;
    else globalThis.document = previous;
  });
  return { container, nodes, find: name => attached().filter(node => node.classList.contains(name)) };
}

for (const view of ['day', 'week']) {
  test(`${view}: 종일 목록을 먼저 닫고 같은 제목의 여섯 번째 원본 일정만 연다`, t => {
    const { container, nodes } = calendar(t);
    const today = new Date(2026, 11, 30, 9, 45);
    const events = Array.from({ length: 6 }, (_, i) => ({
      id: String(6 - i), title: '연말 모임', category: 'work', allDay: true,
      start: '2026-12-30T00:00', end: '2026-12-31T00:00', source: i ? 'local' : 'google',
    }));
    const selected = [];
    renderCalendarView(container, {
      view, today, anchor: today, events, categories: [], holidays: {},
      onEvent(event) { selected.push({ event, dialogOpen: nodes.some(n => n.open) }); },
    });
    const cell = nodes.find(node => node.className === 'cv-all-day-cell' && node.children.length);
    cell.children[0].dispatchEvent(new Event('click'));
    assert.deepEqual(selected, [], '전체 목록을 열 때 첫 일정을 임의로 선택하지 않는다');
    assert.equal(nodes.filter(node => node.tag === 'dialog' && node.open).length, 1);
    const choices = nodes.filter(node => node.className === 'cv-all-day-choice');
    assert.equal(choices.length, 6);
    choices[5].dispatchEvent(new Event('click'));
    assert.equal(selected.length, 1);
    assert.equal(selected[0].dialogOpen, false);
    assert.equal(selected[0].event, events[0]);
  });
}

// app.js passes a new anchor for every date the user picks and the same one when only events change.
function weekAt(t, anchor, scrollLeft) {
  const { container, find } = calendar(t);
  const show = date => renderCalendarView(container, {
    view: 'week', today: anchor, anchor: date, events: [], categories: [], holidays: {},
  });
  show(anchor);
  find('cv-scroll')[0].scrollLeft = scrollLeft;
  return { show, offset: () => find('cv-scroll')[0].scrollLeft };
}

for (const [name, date, column, from] of [
  ['일요일', new Date(2026, 11, 27), 0, 163],
  ['토요일', new Date(2027, 0, 2), 6, 163],
  ['같은 수요일', new Date(2026, 11, 30), 3, 328],
]) {
  test(`주간: 가려진 ${name}을 고르면 그 열이 시간축과 오른쪽 끝 사이에 모두 보인다`, t => {
    const { show, offset } = weekAt(t, new Date(2026, 11, 30), from);
    show(date);
    const left = AXIS + DAY * column;
    assert(left - AXIS >= offset() && left + DAY <= offset() + VISIBLE, `가로 위치 ${offset()}`);
  });
}

const wednesday = new Date(2026, 11, 30);
for (const [when, date] of [
  ['같은 선택일의 일정만 갱신되면', wednesday],
  ['이미 보이는 금요일을 고르면', new Date(2027, 0, 1)],
]) {
  test(`주간: ${when} 직접 옮긴 가로 위치를 유지한다`, t => {
    const { show, offset } = weekAt(t, wednesday, 328);
    show(date);
    assert.equal(offset(), 328);
  });
}

const allDay = (id, title) => ({
  id, title, category: 'work', allDay: true, start: '2026-12-30T00:00', end: '2026-12-31T00:00', source: 'local',
});

// Open the list, focus one of its three choices, then let another window replace the stored events.
function listAfterUpdate(t, updated, focused = 2) {
  const { container, nodes, find } = calendar(t);
  const opened = [];
  const show = events => renderCalendarView(container, {
    view: 'week', today: wednesday, anchor: wednesday, events, categories: [], holidays: {},
    onEvent(event) { opened.push(event); },
  });
  show([allDay('a', '준비'), allDay('b', '점검'), allDay('c', '정리')]);
  find('cv-all-day-more')[0].dispatchEvent(new Event('click'));
  find('cv-all-day-choice')[focused].focus();
  show(updated);
  return { find, opened, dialogOpen: () => nodes.some(node => node.open) };
}

for (const [when, focused, updated, expected] of [
  ['보던 일정이 지워지면 남은 이웃', 2, [allDay('a', '준비'), allDay('b', '점검 시간 변경')], 1],
  ['앞선 일정이 지워지면 보던 일정', 1, [allDay('b', '점검'), allDay('c', '정리')], 0],
]) {
  test(`열린 종일 목록은 다른 창의 변경을 반영하고 ${when}에 초점을 둔다`, t => {
    const { find } = listAfterUpdate(t, updated, focused);
    const choices = find('cv-all-day-choice');
    assert.deepEqual(choices.map(choice => choice.children[1].textContent), updated.map(event => event.title));
    assert.equal(document.activeElement, choices[expected]);
  });
}

test('갱신된 종일 목록에서 고르면 최신 일정을 열고 다시 그린 전체 버튼에 초점을 둔다', t => {
  const changed = allDay('b', '점검 시간 변경');
  const { find, opened } = listAfterUpdate(t, [allDay('a', '준비'), changed, allDay('c', '정리')]);
  find('cv-all-day-choice')[1].dispatchEvent(new Event('click'));
  assert.equal(opened[0], changed);
  assert.equal(document.activeElement, find('cv-all-day-more')[0]);
});

test('종일 일정이 모두 사라지면 빈 목록을 닫고 그 날짜 머리글에 초점을 둔다', t => {
  const { find, dialogOpen } = listAfterUpdate(t, []);
  assert.equal(dialogOpen(), false);
  assert.equal(document.activeElement, find('cv-day-heading')[3]);
});
