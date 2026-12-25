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
