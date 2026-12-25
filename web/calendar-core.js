const STORAGE_KEY = 'calendar.events.v1';
const CATEGORIES = new Set(['work', 'project', 'exercise', 'personal', 'date']);
const SOURCES = new Set(['local', 'google']);
const DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;
const LOCAL_MINUTE = /^\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d$/;

function localDate(value) {
  // A date-only ISO string would otherwise be parsed as midnight in UTC.
  return typeof value === 'string' && DATE_ONLY.test(value)
    ? new Date(value + 'T00:00')
    : new Date(value);
}

export function dateKey(value) {
  const date = localDate(value);
  if (!Number.isFinite(date.getTime())) throw new RangeError('날짜를 확인해 주세요.');
  const year = String(date.getFullYear()).padStart(4, '0');
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return [year, month, day].join('-');
}

export function addDays(value, count) {
  const date = localDate(value);
  date.setDate(date.getDate() + count);
  return date;
}

export function weekStart(value) {
  const date = localDate(value);
  date.setHours(0, 0, 0, 0);
  return addDays(date, -date.getDay());
}

export const WEEKDAYS = ['일', '월', '화', '수', '목', '금', '토'];

export function calendarDayTone(weekday, holiday) {
  if (holiday || weekday === 0) return 'red';
  return weekday === 6 ? 'blue' : '';
}

export function monthGridDays(anchor) {
  const first = new Date(anchor.getFullYear(), anchor.getMonth(), 1);
  const last = new Date(anchor.getFullYear(), anchor.getMonth() + 1, 0);
  const start = weekStart(first);
  const count = Math.ceil((first.getDay() + last.getDate()) / 7) * 7;
  return Array.from({ length: count }, (_, i) => addDays(start, i));
}

function isRealLocalMinute(value) {
  if (typeof value !== 'string' || !LOCAL_MINUTE.test(value)) return false;
  const date = new Date(value);
  return Number.isFinite(date.getTime()) && dateKey(date) === value.slice(0, 10)
    && date.getHours() === Number(value.slice(11, 13))
    && date.getMinutes() === Number(value.slice(14, 16));
}

export function validateEvent(event) {
  if (!event || typeof event.title !== 'string' || !event.title.trim()) return '일정 제목을 입력해 주세요.';
  if (!CATEGORIES.has(event.category)) return '일정 분류를 선택해 주세요.';
  if (!isRealLocalMinute(event.start) || !isRealLocalMinute(event.end)) return '시작과 종료 날짜 및 시간을 확인해 주세요.';
  if (event.end <= event.start) return '종료는 시작보다 늦어야 합니다.';
  if (typeof event.allDay !== 'boolean') return '종일 일정 여부를 확인해 주세요.';
  if (event.allDay && (!event.start.endsWith('T00:00') || !event.end.endsWith('T00:00'))) {
    return '종일 일정은 날짜 단위로 입력해 주세요.';
  }
  if (!SOURCES.has(event.source)) return '일정 출처를 확인해 주세요.';
  if (typeof event.id !== 'string' || !event.id.trim()) return '일정 식별자가 없습니다.';
  return '';
}

function checkEvents(events) {
  if (!Array.isArray(events)) throw new Error('저장된 일정 목록을 읽을 수 없습니다.');
  const ids = new Set();
  for (const event of events) {
    const error = validateEvent(event);
    if (error) throw new Error(error);
    if (ids.has(event.id)) throw new Error('같은 식별자를 가진 일정이 있습니다.');
    ids.add(event.id);
  }
  return events;
}

export function loadEvents(storage = globalThis.localStorage) {
  const raw = storage.getItem(STORAGE_KEY);
  if (raw === null) return [];
  let events;
  try {
    events = JSON.parse(raw);
  } catch {
    throw new Error('저장된 일정 데이터를 읽을 수 없습니다.');
  }
  return checkEvents(events);
}

export function saveEvents(events, storage = globalThis.localStorage) {
  storage.setItem(STORAGE_KEY, JSON.stringify(checkEvents(events)));
}

export function exportPersonalCalendar(storage = globalThis.localStorage) {
  const events = loadEvents(storage)
    .filter(event => event.source === 'local')
    .map(({ id, title, category, start, end, allDay, location, notes, source }) => ({
      id, title, category, start, end, allDay,
      location: typeof location === 'string' ? location : '',
      notes: typeof notes === 'string' ? notes : '',
      source,
    }));
  return { version: 1, timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone, events };
}

function compareStart(a, b) {
  return a.start.localeCompare(b.start) || b.end.localeCompare(a.end) || a.id.localeCompare(b.id);
}

export function eventsOnDay(events, value) {
  const from = dateKey(value) + 'T00:00';
  const until = dateKey(addDays(value, 1)) + 'T00:00';
  return events
    .filter(event => event.start < event.end && event.start < until && event.end > from)
    .sort((a, b) => Number(b.allDay) - Number(a.allDay) || compareStart(a, b));
}

function minuteAt(value, day) {
  const date = value.slice(0, 10);
  if (date < day) return 0;
  if (date > day) return 1440;
  return Number(value.slice(11, 13)) * 60 + Number(value.slice(14, 16));
}

export function layoutDayEvents(events, value) {
  const day = dateKey(value);
  const slots = eventsOnDay(events, value)
    .filter(event => !event.allDay)
    .map(event => ({
      event, startMinute: minuteAt(event.start, day), endMinute: minuteAt(event.end, day),
      column: 0, columns: 1,
    }))
    .filter(slot => slot.endMinute > slot.startMinute)
    .sort((a, b) => a.startMinute - b.startMinute || b.endMinute - a.endMinute || compareStart(a.event, b.event));

  // Only events joined by a chain of overlaps need to share a width.
  let groupStart = 0;
  while (groupStart < slots.length) {
    const columnEnds = [];
    let groupEndMinute = slots[groupStart].endMinute;
    let i = groupStart;
    while (i < slots.length && slots[i].startMinute < groupEndMinute) {
      const slot = slots[i];
      const available = columnEnds.findIndex(end => end <= slot.startMinute);
      slot.column = available === -1 ? columnEnds.length : available;
      columnEnds[slot.column] = slot.endMinute;
      groupEndMinute = Math.max(groupEndMinute, slot.endMinute);
      i++;
    }
    for (let j = groupStart; j < i; j++) slots[j].columns = columnEnds.length;
    groupStart = i;
  }
  return slots;
}

const EXAMPLE_WEEK = [
  [1, '10:00', '11:00', 'work', '팀 주간 미팅', '회의실 A'],
  [1, '14:00', '15:30', 'project', '아이디어 스케치', '작업실'],
  [2, '13:00', '14:30', 'project', '사이드 프로젝트 기획', '작업실'],
  [2, '09:00', '10:30', 'work', '제품 로드맵 논의', '회의실 B'],
  [3, '09:30', '10:30', 'work', '프로덕트 디자인 리뷰', '디자인 스튜디오'],
  [3, '12:00', '13:00', 'personal', '친구와 점심', '연남동'],
  [3, '15:00', '16:30', 'project', '포트폴리오 작업', '작업실'],
  [4, '11:00', '12:00', 'work', '서비스 배포 점검', '온라인'],
  [4, '08:00', '09:00', 'exercise', '아침 필라테스', '동네 스튜디오'],
  [5, '10:30', '12:00', 'project', '프로토타입 테스트', '작업실'],
  [5, '15:00', '16:30', 'date', '카페 데이트', '성수동'],
  [6, '09:00', '10:00', 'exercise', '한강 러닝', '여의도 한강공원'],
  [6, '13:00', '14:30', 'date', '전시회 데이트', '서울시립미술관'],
  [0, '10:00', '11:30', 'exercise', '주말 테니스', '동네 테니스장'],
  [0, '15:00', '16:30', 'personal', '독서 모임', '동네 책방'],
];

export function seedEvents(today = new Date()) {
  const sunday = weekStart(today);
  return EXAMPLE_WEEK.map(([offset, start, end, category, title, location], index) => {
    const day = dateKey(addDays(sunday, offset));
    return {
      id: 'example-' + day + '-' + index, title, category,
      start: day + 'T' + start, end: day + 'T' + end,
      allDay: false, location, notes: '', source: 'local',
    };
  });
}
