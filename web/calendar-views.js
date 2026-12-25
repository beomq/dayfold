import { addDays, calendarDayTone, dateKey, eventsOnDay, layoutDayEvents, monthGridDays, WEEKDAYS, weekStart } from './calendar-core.js';
import { icon } from './icons.js';

const MONTH_DAY = new Intl.DateTimeFormat('ko-KR', { month: 'long', day: 'numeric' });
const FULL_DAY = new Intl.DateTimeFormat('ko-KR', {
  year: 'numeric', month: 'long', day: 'numeric', weekday: 'long',
});
const DAY_MINUTES = 1440;
const FALLBACK_CATEGORY = { label: '일정', color: '#6969c5', tint: '#eeeefb', ink: '#42426d' };

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text != null) node.textContent = text;
  return node;
}

function button(className, label, action) {
  const node = element('button', className);
  node.type = 'button';
  node.setAttribute('aria-label', label);
  node.addEventListener('click', action);
  return node;
}

function glyph(name, size) {
  const node = element('span', 'cv-glyph');
  node.setAttribute('aria-hidden', 'true');
  node.innerHTML = icon(name, size);
  return node;
}

function minutesLabel(minute) {
  return String(Math.floor(minute / 60)).padStart(2, '0') + ':' + String(minute % 60).padStart(2, '0');
}

function dayRange(start, count) {
  return Array.from({ length: count }, (_, i) => addDays(start, i));
}

function clockRange(event, day) {
  if (event.allDay) return '종일';
  const key = dateKey(day);
  const start = event.start.slice(0, 10) < key ? '00:00' : event.start.slice(11, 16);
  const end = event.end.slice(0, 10) > key ? '24:00' : event.end.slice(11, 16);
  return start + ' – ' + end;
}

function categoryFor(event, context) {
  return context.byId.get(event.category) || FALLBACK_CATEGORY;
}

function applyCategory(node, category) {
  node.style.setProperty('--cv-ink', category.ink || FALLBACK_CATEGORY.ink);
  node.style.setProperty('--cv-tint', category.tint || FALLBACK_CATEGORY.tint);
  node.style.setProperty('--cv-color', category.color || FALLBACK_CATEGORY.color);
}

function eventButton(className, event, day, context) {
  const category = categoryFor(event, context);
  const label = [event.title, clockRange(event, day), category.label, event.location].filter(Boolean).join(' · ');
  const node = button(className, label, () => context.onEvent(event));
  node.title = label;
  applyCategory(node, category);
  return node;
}

export function markCalendarDate(node, day, holidays) {
  const holiday = holidays[dateKey(day)];
  node.dataset.dayTone = calendarDayTone(day.getDay(), holiday);
  node.title = holiday || '';
  const label = FULL_DAY.format(day);
  return holiday ? label + ' · ' + holiday : label;
}

function dayHeading(day, context) {
  const key = dateKey(day);
  const heading = button('cv-day-heading', '', () => context.onDay(key));
  heading.setAttribute('aria-label', markCalendarDate(heading, day, context.holidays) + ' 보기');
  if (key === context.todayKey) heading.setAttribute('aria-current', 'date');
  heading.append(element('span', 'cv-weekday', WEEKDAYS[day.getDay()]), element('span', 'cv-date', day.getDate()));
  return heading;
}

function allDayRow(days, context) {
  const groups = days.map(day => eventsOnDay(context.events, day).filter(event => event.allDay));
  if (!groups.some(group => group.length)) return null;
  const row = element('div', 'cv-columns cv-all-day');
  row.append(element('span', 'cv-side-label', '종일'));
  days.forEach((day, i) => {
    const cell = element('div', 'cv-all-day-cell');
    for (const event of groups[i]) {
      const pill = eventButton('cv-all-day-event', event, day, context);
      pill.textContent = event.title;
      cell.append(pill);
    }
    row.append(cell);
  });
  return row;
}

function timeBlock(slot, day, context) {
  const { event, startMinute, endMinute, column, columns } = slot;
  const block = eventButton('cv-block', event, day, context);
  const duration = endMinute - startMinute;
  block.style.top = (startMinute / DAY_MINUTES * 100) + '%';
  block.style.height = 'calc(' + (duration / DAY_MINUTES * 100) + '% - 2px)';
  block.style.left = 'calc(' + (column / columns * 100) + '% + 3px)';
  block.style.width = 'calc(' + (100 / columns) + '% - 6px)';
  block.classList.toggle('cv-compact', duration < 50);
  block.classList.toggle('cv-brief', duration < 30);
  const title = element('span', 'cv-block-title');
  const category = categoryFor(event, context);
  if (category.icon) title.append(glyph(category.icon, 13));
  title.append(element('span', 'cv-block-title-text', event.title));
  block.append(title, element('span', 'cv-block-time', clockRange(event, day)));
  return block;
}

function slotTarget(day, context) {
  const key = dateKey(day);
  let minute = 9 * 60;
  const marker = element('span', 'cv-keyboard-marker');
  const target = button('cv-slot-target', '', click => {
    if (click.detail > 0) {
      const rect = target.getBoundingClientRect();
      const offset = (click.clientY - rect.top) / rect.height;
      minute = Math.min(1425, Math.max(0, Math.floor(offset * DAY_MINUTES / 15) * 15));
    }
    context.onCreate(key, minutesLabel(minute));
  });
  function update() {
    marker.style.top = (minute / DAY_MINUTES * 100) + '%';
    marker.textContent = minutesLabel(minute);
    target.setAttribute('aria-label', FULL_DAY.format(day) + ' ' + minutesLabel(minute) + ' 일정 추가, 위아래 방향키로 시간 선택');
  }
  target.addEventListener('keydown', event => {
    if (event.key !== 'ArrowUp' && event.key !== 'ArrowDown') return;
    event.preventDefault();
    minute = Math.max(0, Math.min(1425, minute + (event.key === 'ArrowUp' ? -15 : 15)));
    update();
    marker.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  });
  update();
  marker.setAttribute('aria-hidden', 'true');
  target.append(marker);
  return target;
}

function timeColumn(day, context) {
  const column = element('div', 'cv-day-column');
  const isToday = dateKey(day) === context.todayKey;
  if (isToday) column.classList.add('cv-is-today');
  column.append(slotTarget(day, context));
  for (const slot of layoutDayEvents(context.events, day)) {
    column.append(timeBlock(slot, day, context));
  }
  if (isToday) {
    const line = element('div', 'cv-now-line');
    const minutes = context.today.getHours() * 60 + context.today.getMinutes();
    line.style.top = (minutes / DAY_MINUTES * 100) + '%';
    line.setAttribute('aria-hidden', 'true');
    column.append(line);
  }
  return column;
}

function timeView(context) {
  const days = context.view === 'day' ? [context.anchor] : dayRange(weekStart(context.anchor), 7);
  const scroller = element('section', 'cv-scroll cv-' + context.view);
  scroller.setAttribute('aria-label', context.view === 'day' ? '일간 시간표' : '주간 시간표');
  scroller.style.setProperty('--cv-days', days.length);
  const canvas = element('div', 'cv-canvas');
  const header = element('div', 'cv-sticky-head');
  const headings = element('div', 'cv-columns cv-day-headings');
  const zone = new Intl.DateTimeFormat('en', { timeZoneName: 'shortOffset' })
    .formatToParts(context.anchor).find(part => part.type === 'timeZoneName')?.value || '시간';
  headings.append(element('span', 'cv-side-label', zone));
  for (const day of days) headings.append(dayHeading(day, context));
  header.append(headings);
  const allDay = allDayRow(days, context);
  if (allDay) header.append(allDay);
  const body = element('div', 'cv-columns cv-time-body');
  const axis = element('div', 'cv-time-axis');
  for (let hour = 0; hour < 24; hour++) {
    const label = element('span', 'cv-hour', minutesLabel(hour * 60));
    label.style.top = (hour / 24 * 100) + '%';
    axis.append(label);
  }
  body.append(axis, ...days.map(day => timeColumn(day, context)));
  canvas.append(header, body);
  scroller.append(canvas);
  return scroller;
}

function monthView(context) {
  const { anchor } = context;
  const grid = element('section', 'cv-month');
  grid.setAttribute('aria-label', '월간 달력');
  for (const [weekday, label] of WEEKDAYS.entries()) {
    const heading = element('span', 'cv-month-weekday', label);
    heading.dataset.dayTone = calendarDayTone(weekday);
    grid.append(heading);
  }
  for (const day of monthGridDays(anchor)) {
    const key = dateKey(day);
    const outside = day.getMonth() !== anchor.getMonth();
    const cell = element('div', 'cv-month-cell');
    if (outside) cell.classList.add('cv-outside');
    if (key === context.todayKey) cell.classList.add('cv-is-today');
    const top = element('div', 'cv-month-top');
    const date = button('cv-month-date', '', () => context.onDay(key));
    date.setAttribute('aria-label', markCalendarDate(date, day, context.holidays) + ' 보기');
    date.textContent = day.getDate();
    if (key === context.todayKey) date.setAttribute('aria-current', 'date');
    const create = button('cv-month-add', MONTH_DAY.format(day) + ' 일정 추가', () => context.onCreate(key, '09:00'));
    create.textContent = '+';
    top.append(date, create);
    cell.append(top);
    const events = eventsOnDay(context.events, day);
    for (const event of events.slice(0, 3)) {
      const item = eventButton('cv-month-event', event, day, context);
      item.append(element('span', 'cv-dot'), element('span', 'cv-month-event-title', event.title));
      cell.append(item);
    }
    if (events.length > 3) {
      const more = button('cv-month-more', FULL_DAY.format(day) + ' 일정 ' + events.length + '개 모두 보기', () => context.onDay(key));
      more.textContent = '+' + (events.length - 3) + '개 더 보기';
      cell.append(more);
    }
    cell.addEventListener('click', e => {
      if (e.target === cell) context.onCreate(key, '09:00');
    });
    grid.append(cell);
  }
  return grid;
}

function listView(context) {
  const list = element('section', 'cv-list');
  list.setAttribute('aria-label', '주간 일정 목록');
  const groups = dayRange(weekStart(context.anchor), 7)
    .map(day => ({ day, events: eventsOnDay(context.events, day) }))
    .filter(group => group.events.length);
  if (!groups.length) {
    const empty = element('div', 'cv-empty');
    const symbol = element('span', 'cv-empty-icon');
    symbol.append(glyph('calendar', 26));
    const create = button('cv-empty-add', '일정 추가', () => context.onCreate(dateKey(context.anchor), '09:00'));
    create.textContent = '일정 추가';
    empty.append(symbol, element('p', '', '이번 주에 표시할 일정이 없습니다.'), create);
    list.append(empty);
    return list;
  }
  for (const { day, events } of groups) {
    const section = element('section', 'cv-list-group');
    const heading = element('h3', 'cv-list-date');
    const date = button('', '', () => context.onDay(dateKey(day)));
    date.setAttribute('aria-label', markCalendarDate(date, day, context.holidays) + ' 보기');
    date.textContent = MONTH_DAY.format(day) + ' ' + WEEKDAYS[day.getDay()] + '요일';
    heading.append(date);
    if (dateKey(day) === context.todayKey) heading.append(element('span', 'cv-today-tag', '오늘'));
    section.append(heading);
    for (const event of events) {
      const category = categoryFor(event, context);
      const row = eventButton('cv-list-item', event, day, context);
      const symbol = element('span', 'cv-list-symbol');
      if (category.icon) symbol.append(glyph(category.icon, 17));
      const detail = element('span', 'cv-list-details');
      detail.append(element('strong', 'cv-list-title', event.title));
      const metadata = [category.label, event.location, event.source === 'google' ? 'Google 캘린더' : null];
      detail.append(element('span', 'cv-list-meta', metadata.filter(Boolean).join(' · ')));
      row.append(symbol, detail, element('span', 'cv-list-time', clockRange(event, day)));
      section.append(row);
    }
    list.append(section);
  }
  return list;
}

export function renderCalendarView(container, options) {
  const context = { ...options, todayKey: dateKey(options.today), byId: new Map(options.categories.map(item => [item.id, item])) };
  const old = container.querySelector('.cv-scroll');
  const previous = old && old.classList.contains('cv-' + options.view) ? [old.scrollTop, old.scrollLeft] : null;
  const view = options.view === 'month' ? monthView(context) : options.view === 'list' ? listView(context) : timeView(context);
  container.replaceChildren(view);
  if (view.classList.contains('cv-scroll')) {
    const hourHeight = view.querySelector('.cv-time-body').getBoundingClientRect().height / 24;
    view.scrollTop = previous?.[0] ?? Math.max(0, 8 * hourHeight - 9);
    view.scrollLeft = previous?.[1] ?? 0;
  }
}
