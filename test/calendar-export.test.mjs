import test from 'node:test';
import assert from 'node:assert/strict';
import { exportPersonalCalendar, seedEvents } from '../web/calendar-core.js';

function stored(entries) {
  const data = new Map(Object.entries(entries).map(([key, value]) => [key, JSON.stringify(value)]));
  return { getItem: key => data.get(key) ?? null };
}

const local = {
  id: '자가등록', title: '오후 요가 🧘', category: 'exercise',
  start: '2027-01-08T14:30', end: '2027-01-08T15:15', allDay: false,
  location: '요가원', notes: '매트 가져오기', source: 'local',
};

test('개인 일정만 앱의 JSON 형식으로 내보내고 설정과 추가 필드를 제외한다', () => {
  const storage = stored({
    'calendar.events.v1': [
      { ...local, extra: '비공개 추가 필드' },
      { ...local, id: 'google:ab', title: '작업 회의', source: 'google' },
    ],
    'dayfold.samples.v1': seedEvents('2026-12-02'),
    'dayfold.google.client': '공개 클라이언트',
    'dayfold.filters': [],
  });
  assert.deepEqual(exportPersonalCalendar(storage), {
    version: 1, timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone, events: [local],
  });
});

test('예시만 있는 브라우저는 내보낼 개인 일정이 없다', () => {
  assert.deepEqual(exportPersonalCalendar(stored({ 'dayfold.samples.v1': [local] })).events, []);
});

test('현지 분 단위 시각과 종일 일정의 배타적 종료일을 유지한다', () => {
  const allDay = { ...local, id: '전시', start: '2027-01-09T00:00', end: '2027-01-11T00:00', allDay: true };
  const payload = exportPersonalCalendar(stored({ 'calendar.events.v1': [local, allDay] }));
  assert.deepEqual(JSON.parse(JSON.stringify(payload)).events, [local, allDay]);
});

test('손상된 저장값으로 빈 백업을 만들지 않는다', () => {
  assert.throws(() => exportPersonalCalendar({ getItem: () => '{' }), /읽을 수 없습니다/);
});

test('메뉴를 열 때는 파일을 만들지 않고 같은 건수의 변경도 다시 확인한 뒤 내보낸다', async t => {
  // Exercise the app's menu and the panel's button. Chrome checks native downloads and focus.
  const nodes = [];
  function element() {
    const parts = new Map();
    const node = Object.assign(new EventTarget(), {
      dataset: {}, style: { setProperty() {} }, classList: { add() {}, toggle() {}, contains: () => false },
      children: [], lastElementChild: {}, append() {}, replaceChildren() {}, remove() {},
      setAttribute() {}, removeAttribute() {}, focus() {}, click() { this.dispatchEvent(new Event('click')); },
      showModal() { this.open = true; }, querySelectorAll: () => [],
      querySelector(selector) {
        if (!parts.has(selector)) parts.set(selector, element());
        return parts.get(selector);
      },
    });
    nodes.push(node);
    return node;
  }
  let current = local;
  const document = Object.assign(element(), { body: element(), createElement: element, getElementById: () => null });
  const globals = {
    document, window: new EventTarget(), matchMedia: () => new EventTarget(),
    localStorage: { getItem: key => key === 'calendar.events.v1' ? JSON.stringify([current]) : null },
  };
  for (const [key, value] of Object.entries(globals)) {
    const old = Object.getOwnPropertyDescriptor(globalThis, key);
    Object.defineProperty(globalThis, key, { configurable: true, value });
    t.after(() => old ? Object.defineProperty(globalThis, key, old) : delete globalThis[key]);
  }
  const files = [];
  t.mock.method(URL, 'createObjectURL', file => { files.push(file); return 'blob:export'; });
  t.mock.method(globalThis, 'fetch', async () => Response.json({}));
  t.mock.method(globalThis, 'setInterval', () => {});
  t.mock.method(globalThis, 'setTimeout', () => {});
  await import('../web/app.js');

  document.querySelector('#nav-export').onclick();
  assert.equal(files.length, 0, '범위를 확인하기 전에 파일을 만들면 안 됩니다.');
  const download = nodes.find(node => node.className === 'dfp-submit');
  current = { ...local, notes: '다른 창에서 고친 메모' };
  download.click();
  assert.equal(files.length, 0);
  download.click();
  assert.equal(files.length, 1);
  assert.deepEqual(JSON.parse(await files[0].text()).events, [current]);
});
