import test from 'node:test';
import assert from 'node:assert/strict';
import {
  addDays, dateKey, eventsOnDay, layoutDayEvents, loadEvents, saveEvents,
  calendarDayTone, monthGridDays, seedEvents, validateEvent, weekStart,
} from '../web/calendar-core.js';

function appointment(id, start, end, extra = {}) {
  return { id, title: id, category: 'work', start, end, allDay: false,
    location: '', notes: '', source: 'local', ...extra };
}

test('주는 일요일부터 토요일까지이며 연도 경계를 넘고 원래 날짜를 보존한다', () => {
  const saturday = new Date(2022, 0, 1, 18);
  const sunday = weekStart(saturday);
  assert.equal(dateKey(sunday), '2021-12-26');
  assert.equal(sunday.getHours(), 0);
  assert.equal(dateKey(addDays(sunday, 7)), '2022-01-02');
  assert.equal(dateKey(weekStart('2022-01-02')), '2022-01-02');
  assert.equal(saturday.getHours(), 18);
  assert.equal(dateKey('2023-01-01'), '2023-01-01');
});

test('월 달력은 해당 달을 모두 포함하고 일요일부터 토요일까지 완전한 행을 만든다', () => {
  const february = monthGridDays(new Date(2026, 1, 15));
  assert.equal(february.length, 28);
  assert.equal(dateKey(february[0]), '2026-02-01');
  assert.equal(dateKey(february.at(-1)), '2026-02-28');
  const august = monthGridDays(new Date(2026, 7, 19));
  assert.equal(august.length, 42);
  assert.equal(dateKey(august[0]), '2026-07-26');
  assert.equal(dateKey(august.at(-1)), '2026-09-05');
});

test('공휴일은 토요일 색보다 우선하며 일반 평일을 바꾸지 않는다', () => {
  assert.equal(calendarDayTone(0), 'red');
  assert.equal(calendarDayTone(6), 'blue');
  assert.equal(calendarDayTone(3), '');
  assert.equal(calendarDayTone(6, '광복절'), 'red');
  assert.equal(calendarDayTone(1, '대체공휴일'), 'red');
});

test('자정 종료는 다음 날에 나타나지 않고 종일 일정과 다일 일정을 구분한다', () => {
  const night = appointment('야간', '2026-10-31T23:30', '2026-11-01T00:00');
  const early = appointment('철야', '2026-10-31T22:30', '2026-11-01T01:30');
  const holiday = appointment('휴가', '2026-10-30T00:00', '2026-11-02T00:00', { allDay: true });
  assert.deepEqual(eventsOnDay([night, early, holiday], '2026-11-01').map(e => e.id), ['휴가', '철야']);
  assert.deepEqual(layoutDayEvents([night, early, holiday], '2026-11-01'), [
    { event: early, startMinute: 0, endMinute: 90, column: 0, columns: 1 },
  ]);
  assert.deepEqual(layoutDayEvents([night], '2026-10-31'), [
    { event: night, startMinute: 1410, endMinute: 1440, column: 0, columns: 1 },
  ]);
  assert.deepEqual(eventsOnDay([holiday], '2026-11-02'), []);
  const empty = appointment('빈 구간', '2026-11-01T11:00', '2026-11-01T11:00');
  assert.deepEqual(layoutDayEvents([empty], '2026-11-01'), []);
});

test('겹침 묶음 안에서 끝난 열을 재사용하고 연이어 시작한 일정은 전체 너비로 표시한다', () => {
  const slots = [
    ['A', '08:00', '11:00'], ['B', '08:30', '09:30'],
    ['C', '09:00', '10:00'], ['D', '09:30', '11:30'], ['E', '11:30', '12:00'],
  ].map(([id, start, end]) => appointment(id, '2026-12-02T' + start, '2026-12-02T' + end));
  const result = layoutDayEvents([...slots].reverse(), '2026-12-02');
  assert.deepEqual(result.map(({ event, column, columns }) => [event.id, column, columns]),
    [['A', 0, 3], ['B', 1, 3], ['C', 2, 3], ['D', 1, 3], ['E', 0, 1]]);
});

test('폼 검증은 날짜 실재 여부, 종료 순서, 제목, 종일 경계를 확인한다', () => {
  const normal = appointment('회의', '2028-02-29T10:00', '2028-02-29T11:00');
  assert.equal(validateEvent(normal), '');
  assert.ok(validateEvent({ ...normal, start: '2026-02-29T10:00' }));
  assert.ok(validateEvent({ ...normal, end: normal.start }));
  assert.ok(validateEvent({ ...normal, title: '  ' }));
  assert.ok(validateEvent({ ...normal, allDay: true }));
  assert.ok(validateEvent({ ...normal, category: 'unknown' }));
});

test('저장 및 새로고침, 빈 데이터, 손상된 값과 중복 ID를 구분한다', () => {
  const values = new Map();
  const storage = { getItem: k => values.get(k) ?? null, setItem: (k, v) => values.set(k, v) };
  const events = [appointment('회의', '2026-12-02T10:00', '2026-12-02T11:00')];
  assert.deepEqual(loadEvents(storage), []);
  saveEvents(events, storage);
  assert.deepEqual(loadEvents(storage), events);
  assert.throws(() => saveEvents([...events, ...events], storage));
  assert.deepEqual(loadEvents(storage), events);
  const key = [...values.keys()][0];
  storage.setItem(key, 'invalid');
  assert.throws(() => loadEvents(storage));
  assert.equal(storage.getItem(key), 'invalid');
});

test('예시는 기준 주 안에 있고 요일에 관계없이 오늘 일정과 다섯 분류를 담는다', () => {
  for (let day = 0; day < 7; day++) {
    const today = addDays(new Date(2026, 10, 29), day);
    const events = seedEvents(today);
    assert.ok(events.length >= 14 && events.length <= 16);
    assert.equal(new Set(events.map(e => e.id)).size, events.length);
    assert.equal(new Set(events.map(e => e.category)).size, 5);
    assert.ok(events.every(e => !validateEvent(e)));
    assert.ok(events.every(e => e.start >= '2026-11-29' && e.start < '2026-12-06'));
    assert.equal(events.find(e => e.title === '팀 주간 미팅').start.slice(0, 10), '2026-11-30');
    assert.equal(events.find(e => e.title === '주말 테니스').start.slice(0, 10), '2026-11-29');
    assert.ok(eventsOnDay(events, today).length >= 2);
  }
});
