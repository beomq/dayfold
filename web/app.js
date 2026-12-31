import {
  addDays,
  calendarDayTone,
  dateKey,
  eventsOnDay,
  exportPersonalCalendar,
  loadEvents,
  monthGridDays,
  saveEvents,
  seedEvents,
  validateEvent,
  WEEKDAYS,
  weekStart,
} from './calendar-core.js';
import { markCalendarDate, renderCalendarView } from './calendar-views.js';
import { editEvent } from './event-dialog.js';
import { GoogleCalendar } from './google-calendar.js';
import { icon } from './icons.js';
import { showConnections, showExport, showSearch } from './panels.js';

const categories = [
  { id: 'work', label: '회사 일', icon: 'briefcase', color: '#6d85d8', tint: '#e9edfc', ink: '#415897' },
  { id: 'project', label: '개인 프로젝트', icon: 'code', color: '#9c79cf', tint: '#f0eaf9', ink: '#7653a4' },
  { id: 'exercise', label: '운동', icon: 'dumbbell', color: '#4aa689', tint: '#e4f3eb', ink: '#32745e' },
  { id: 'personal', label: '개인 약속', icon: 'users', color: '#db9b43', tint: '#fff1dc', ink: '#946321' },
  { id: 'date', label: '데이트', icon: 'heart', color: '#d47e96', tint: '#fbe9ee', ink: '#9e506b' },
];
const $ = (selector) => document.querySelector(selector);
const dateFmt = (options) => new Intl.DateTimeFormat('ko-KR', options);
const monthYear = dateFmt({ year: 'numeric', month: 'long' });
const monthDay = dateFmt({ month: 'long', day: 'numeric' });
const shortDay = dateFmt({ month: 'numeric', day: 'numeric', weekday: 'short' });
const firstOfMonth = (date) => new Date(date.getFullYear(), date.getMonth(), 1);
const fromKey = (key) => new Date(key + 'T00:00');
const midnight = (date) => fromKey(dateKey(date));
const views = { day: '일간', week: '주간', month: '월간', list: '목록' };
const today = () => new Date();
const keys = {
  examples: 'dayfold.samples.v1',
  showExamples: 'dayfold.show-samples',
  filters: 'dayfold.filters',
  client: 'dayfold.google.client',
};
let anchor = midnight(today());
let miniMonth = firstOfMonth(anchor);
let view = matchMedia('(max-width:630px)').matches ? 'day' : 'week';
let lastCalendarView = view;
let locals = [],
  examples = [],
  googleEvents = [];
let filters = new Set(categories.map((c) => c.id));
let displayExamples = true,
  clientId = '';
// What the last read of this browser's storage could not make sense of.
const unread = new Set();
let localsRead = false,
  rereadFailed = false;
let noticeTimer,
  noticeDialog,
  googleRequest = 0,
  fetchedRange = '',
  lastClockMinute = '';
let lastCalendarDate = dateKey(today());
let google,
  previouslyConnected = false;
let googleLoadFailed = false;
let holidays = {};

function notice(message, duration = 4500) {
  const node = $('#notice');
  node.hidden = false;
  node.textContent = message;
  clearTimeout(noticeTimer);
  document.removeEventListener('focusin', clearOldResult);
  if (!duration) return;
  noticeDialog = $('dialog[open]');
  noticeTimer = setTimeout(() => {
    node.hidden = true;
  }, duration);
  document.addEventListener('focusin', clearOldResult);
}
// Focus moves into a dialog as it opens. That ends a result shown before it, not one shown inside it.
function clearOldResult({ target }) {
  const dialog = target.closest('dialog');
  if (dialog && dialog !== noticeDialog) $('#notice').hidden = true;
}
function setPreference(key, value) {
  try {
    localStorage.setItem(key, value);
  } catch {
    notice('브라우저 저장 공간을 사용할 수 없어 이 설정은 이번 창에서만 유지됩니다.');
  }
}
function readExamples() {
  const raw = localStorage.getItem(keys.examples);
  if (raw === null) return seedEvents(today());
  const events = JSON.parse(raw);
  if (!Array.isArray(events) || events.some((event) => validateEvent(event)))
    throw new Error('예시 일정 저장 데이터를 읽지 못했습니다.');
  return events;
}
function readLocalState() {
  unread.clear();
  rereadFailed = false;
  try {
    locals = loadEvents();
    localsRead = true;
  } catch {
    // Keep the last good read. Before there is one, the events are unknown, not absent.
    unread.add('locals');
  }
  try {
    displayExamples = localStorage.getItem(keys.showExamples) !== '0';
    examples = readExamples();
  } catch {
    examples = [];
    unread.add('examples');
  }
  let selected = null;
  try {
    selected = JSON.parse(localStorage.getItem(keys.filters) || 'null');
    if (selected && !Array.isArray(selected)) throw new Error('카테고리 설정이 목록이 아닙니다.');
  } catch {
    selected = null;
    unread.add('filters');
  }
  filters = new Set(categories.filter((c) => !selected || selected.includes(c.id)).map((c) => c.id));
}
function localsUnknown() {
  return unread.has('locals') && !localsRead;
}
function renderReadStatus() {
  const lines = [];
  if (localsUnknown()) {
    const visible = visibleEvents();
    const onlyExamples = visible.length > 0 && visible.every((event) => examples.includes(event));
    lines.push(
      '저장된 개인 일정을 읽지 못했습니다. 저장된 내용은 그대로 두었습니다.' +
        (onlyExamples ? ' 지금은 예시 일정만 보입니다.' : ''),
    );
  } else if (unread.has('locals')) lines.push('저장된 개인 일정을 읽지 못해 마지막으로 읽은 일정을 보여 줍니다.');
  if (displayExamples && unread.has('examples'))
    lines.push(
      unread.has('locals')
        ? '예시 일정도 읽지 못했습니다.'
        : '예시 일정을 읽지 못했습니다. 개인 일정은 정상입니다.',
    );
  if (unread.has('filters'))
    lines.push(
      '카테고리 설정을 읽지 못해 모든 카테고리를 보여 줍니다. ‘내 카테고리’에서 다시 고르면 새로 저장됩니다.',
    );
  // Hiding the focused button would drop keyboard focus, whoever repaired the data.
  if (!lines.length && document.activeElement === $('#reload-data')) $('#main').focus({ preventScroll: true });
  $('#read-status').hidden = !lines.length;
  // One notice per line. Non-breaking spaces keep each phrase whole on a phone.
  const message = ((rereadFailed ? '다시 읽었지만 ' : '') + lines.join('\n')).replace(
    /(읽지|보여|그대로|다시|새로|내|예시) /g,
    '$1\u00a0',
  );
  const text = $('#read-status-text');
  // Every render comes through here. Announce a change, not each redraw.
  if (text.textContent !== message) text.textContent = message;
}
function rereadLocalState() {
  readLocalState();
  rereadFailed = unread.size > 0;
  render();
}
function allEvents() {
  return [...locals, ...(displayExamples ? examples : []), ...googleEvents];
}
function visibleEvents() {
  return allEvents().filter((event) => filters.has(event.category));
}
function inRange(events, start, end) {
  const lower = dateKey(start) + 'T00:00',
    upper = dateKey(end) + 'T00:00';
  return events.filter((event) => event.start < upper && event.end > lower);
}
function displayRange() {
  if (view === 'day') return [anchor, addDays(anchor, 1)];
  if (view === 'month')
    return [firstOfMonth(anchor), new Date(anchor.getFullYear(), anchor.getMonth() + 1, 1)];
  return [weekStart(anchor), addDays(weekStart(anchor), 7)];
}
function fetchRange() {
  const first = weekStart(firstOfMonth(anchor));
  const nextMonth = new Date(anchor.getFullYear(), anchor.getMonth() + 1, 1);
  return [first, addDays(weekStart(nextMonth), 7)];
}
async function refreshGoogle(force = false) {
  if (!google.connected) return;
  const [from, to] = fetchRange();
  const key = dateKey(from) + '/' + dateKey(to);
  if (!force && fetchedRange === key) return;
  const seq = ++googleRequest;
  fetchedRange = key;
  try {
    const result = await google.list(from, to);
    if (seq !== googleRequest) return;
    googleEvents = result;
    googleLoadFailed = false;
    render();
  } catch (error) {
    if (seq !== googleRequest) return;
    fetchedRange = '';
    googleLoadFailed = true;
    googleEvents = [];
    render();
    throw error;
  }
}
function fetchOnNavigate() {
  refreshGoogle().catch((error) => notice(error.message));
}

function renderMini() {
  $('#mini-month').textContent = monthYear.format(miniMonth);
  const node = $('#mini-grid');
  node.replaceChildren();
  for (const [weekday, label] of WEEKDAYS.entries()) {
    const header = document.createElement('small');
    header.textContent = label;
    header.dataset.dayTone = calendarDayTone(weekday);
    node.append(header);
  }
  for (const date of monthGridDays(miniMonth)) {
    const key = dateKey(date);
    const button = document.createElement('button');
    button.className = 'mini-day';
    button.classList.toggle('outside', date.getMonth() !== miniMonth.getMonth());
    button.classList.toggle('today', key === dateKey(today()));
    button.classList.toggle('selected', key === dateKey(anchor));
    button.textContent = date.getDate();
    button.setAttribute('aria-label', markCalendarDate(button, date, holidays) + ' 선택');
    button.setAttribute('aria-pressed', String(key === dateKey(anchor)));
    if (key === dateKey(today())) button.setAttribute('aria-current', 'date');
    button.addEventListener('click', () => {
      closeDrawer();
      navigate(date, view === 'month' ? 'day' : view);
    });
    node.append(button);
  }
}
function buildFilters() {
  const node = $('#category-filters');
  for (const category of categories) {
    const label = document.createElement('label');
    label.className = 'filter-row';
    label.style.setProperty('--cat', category.color);
    label.innerHTML =
      '<input type="checkbox"><span class="filter-check">' + icon('check', 12) + '</span><span></span>';
    const input = label.querySelector('input');
    input.dataset.category = category.id;
    label.lastElementChild.textContent = category.label;
    input.addEventListener('change', () => {
      if (input.checked) filters.add(category.id);
      else filters.delete(category.id);
      setPreference(keys.filters, JSON.stringify([...filters]));
      unread.delete('filters');
      render();
    });
    node.append(label);
  }
}
function renderSummary(visible) {
  const start = weekStart(anchor),
    end = addDays(start, 7);
  const weekEvents = inRange(visible, start, end);
  const current = today();
  const upcoming = visible
    .filter((e) => new Date(e.end) > current)
    .sort((a, b) => a.start.localeCompare(b.start))[0];
  const ongoing = upcoming && new Date(upcoming.start) <= current;
  const upcomingDay = upcoming ? fromKey(upcoming.start.slice(0, 10)) : anchor;
  const days = Array.from({ length: 7 }, (_, i) => eventsOnDay(weekEvents, addDays(start, i)).length);
  const max = Math.max(1, ...days);
  const durations = categories.map((cat) =>
    weekEvents
      .filter((e) => e.category === cat.id && !e.allDay)
      .reduce(
        (sum, e) =>
          sum +
          (Math.min(new Date(e.end).getTime(), end.getTime()) -
            Math.max(new Date(e.start).getTime(), start.getTime())) /
            60000,
        0,
      ),
  );
  const total = durations.reduce((sum, n) => sum + n, 0);
  const isCurrentWeek = dateKey(start) === dateKey(weekStart(current));
  $('#count-label').textContent = isCurrentWeek ? '이번 주 일정' : '선택한 주 일정';
  $('#week-count').textContent = weekEvents.length;
  $('#week-caption').textContent = monthDay.format(start) + ' – ' + monthDay.format(addDays(end, -1));

  const bars = days.map((count, i) => {
    const bar = document.createElement('span');
    bar.classList.toggle('current', dateKey(addDays(start, i)) === dateKey(current));
    bar.classList.toggle('high', count === max);
    bar.style.height = (count ? 28 + (count / max) * 72 : 7) + '%';
    return bar;
  });
  $('.bars').replaceChildren(...bars);

  const hours = Math.floor(total / 60),
    minutes = Math.round(total % 60);
  const duration = $('#duration-value');
  duration.replaceChildren();
  if (hours || !minutes) {
    const unit = document.createElement('small');
    unit.textContent = '시간';
    duration.append(String(hours), unit);
  }
  if (minutes) {
    const value = document.createElement('span');
    value.classList.toggle('subnum', hours > 0);
    value.textContent = minutes;
    const unit = document.createElement('small');
    unit.textContent = '분';
    duration.append(value, unit);
  }
  const strip = $('.duration-strip');
  strip.replaceChildren();
  durations.forEach((mins, i) => {
    if (!mins) return;
    const segment = document.createElement('span');
    segment.style.flex = String(mins);
    segment.style.backgroundColor = categories[i].color;
    strip.append(segment);
  });

  $('#upcoming-label').textContent = ongoing ? '진행 중인 일정' : '다가오는 일정';
  $('#upcoming-example').hidden = !upcoming || !examples.some((e) => e.id === upcoming.id);
  const paperDate = $('.paper-date');
  paperDate.textContent = String(upcomingDay.getDate()).padStart(2, '0');
  markCalendarDate(paperDate, upcomingDay, holidays);
  $('.upcoming-title').textContent = upcoming?.title || '예정된 일정이 없어요';
  let meta = '새 일정 만들기';
  if (upcoming) {
    let when = shortDay.format(upcomingDay);
    if (dateKey(upcomingDay) === dateKey(current)) when = '오늘';
    else if (dateKey(upcomingDay) === dateKey(addDays(current, 1))) when = '내일';
    const endDay =
      upcoming.end.slice(0, 10) === upcoming.start.slice(0, 10)
        ? ''
        : shortDay.format(new Date(upcoming.end)) + ' ';
    meta =
      when +
      ' · ' +
      (upcoming.allDay ? '종일' : upcoming.start.slice(11) + ' – ' + endDay + upcoming.end.slice(11));
  }
  $('#upcoming-time').textContent = meta;
  $('#next-event').onclick = () => openEvent(upcoming);

  const unknown = localsUnknown();
  $('.count-card small').hidden = unknown;
  $('#next-event').disabled = unknown;
  if (!unknown) return;
  // Samples or Google events alone cannot answer for the events that were not read.
  $('#week-count').textContent = duration.textContent = '알 수 없음';
  $('.bars').replaceChildren();
  strip.replaceChildren();
  $('#upcoming-label').textContent = '다가오는 일정';
  $('#upcoming-example').hidden = true;
  paperDate.textContent = String(current.getDate()).padStart(2, '0');
  markCalendarDate(paperDate, current, holidays);
  $('.upcoming-title').textContent = '개인 일정을 읽지 못했어요';
  $('#upcoming-time').textContent = '일정을 읽으면 다음 일정을 보여 줘요';
}
function render() {
  const visible = visibleEvents(),
    now = today();
  const dateLabel = $('#date-label');
  dateLabel.textContent = markCalendarDate(dateLabel, now, holidays);
  $('#example-toggle').checked = displayExamples;
  document.querySelectorAll('[data-category]').forEach((input) => {
    input.checked = filters.has(input.dataset.category);
  });
  const list = view === 'list';
  $('#nav-calendar').classList.toggle('active', !list);
  $('#nav-list').classList.toggle('active', list);
  $('#crumb-current').textContent = list ? '일정 목록' : '내 캘린더';
  $('#connection-dot').classList.toggle('online', google.connected);
  for (const button of $('#view-tabs').children) {
    button.classList.toggle('active', button.dataset.view === view);
    button.setAttribute('aria-pressed', String(button.dataset.view === view));
  }
  renderMini();
  renderSummary(visible);
  renderReadStatus();
  const [start, end] = displayRange();
  const last = addDays(end, -1);
  const periodTitle = $('#period-title');
  if (view === 'day') markCalendarDate(periodTitle, anchor, holidays);
  else {
    delete periodTitle.dataset.dayTone;
    periodTitle.removeAttribute('title');
  }
  periodTitle.textContent =
    view === 'month'
      ? monthYear.format(anchor)
      : view === 'day'
        ? monthDay.format(anchor) + ' ' + dateFmt({ weekday: 'long' }).format(anchor)
        : monthDay.format(start) + ' – ' + monthDay.format(last);
  renderCalendarView($('#calendar-view'), {
    view,
    anchor,
    today: now,
    events: visible,
    holidays,
    categories,
    onEvent: openEvent,
    onCreate: (key, time) => openEvent(null, key, time),
    onDay: (key) => navigate(fromKey(key), 'day'),
  });
  const shown = inRange(visible, start, end).length;
  $('#visible-count').textContent = localsUnknown()
    ? (shown ? '일정 ' + shown + '개 · ' : '') + '개인 일정은 읽지 못함'
    : '일정 ' + shown + '개' + (displayExamples && !unread.has('examples') ? ' · 예시 일정 포함' : '');
  const emptyList = $('#calendar-view .cv-empty p');
  if (emptyList && localsUnknown()) emptyList.textContent = '개인 일정을 읽지 못해 표시할 수 없습니다.';
  $('#timezone').textContent = '시간대 · ' + Intl.DateTimeFormat().resolvedOptions().timeZone;
  const googleStatus = $('#google-status');
  googleStatus.hidden = !googleLoadFailed;
}
function navigate(date, nextView = view) {
  anchor = midnight(date);
  miniMonth = firstOfMonth(anchor);
  view = nextView;
  if (view !== 'list') lastCalendarView = view;
  render();
  fetchOnNavigate();
}
function shiftPeriod(amount) {
  if (view === 'month') {
    const first = new Date(anchor.getFullYear(), anchor.getMonth() + amount, 1);
    const last = new Date(first.getFullYear(), first.getMonth() + 1, 0);
    first.setDate(Math.min(last.getDate(), anchor.getDate()));
    navigate(first);
  } else navigate(addDays(anchor, amount * (view === 'day' ? 1 : 7)));
}
function openEvent(original, defaultDate = dateKey(anchor), defaultTime) {
  const isExample = Boolean(original && examples.some((event) => event.id === original.id));
  const dialog = editEvent({ event: original, defaultDate, defaultTime, categories, isExample, onCommit });

  async function onCommit(result) {
    if (result.action === 'save') {
      const failure = validateEvent(result.event);
      if (failure) return failure;
    }
    const selected = anchor;
    function applyChange() {
      const current = isExample ? readExamples() : loadEvents();
      const id = result.action === 'delete' ? result.id : result.event.id;
      const latest = current.find((event) => event.id === id);
      if (JSON.stringify(latest ?? null) !== JSON.stringify(original ?? null)) {
        if (isExample) examples = current;
        else locals = current;
        return false;
      }
      const updated = current.filter((event) => event.id !== id);
      if (result.action === 'save') updated.push(result.event);
      if (isExample) {
        localStorage.setItem(keys.examples, JSON.stringify(updated));
        examples = updated;
      } else {
        saveEvents(updated);
        locals = updated;
      }
      return true;
    }
    let applied;
    try {
      applied = navigator.locks ? await navigator.locks.request('dayfold.write', applyChange) : applyChange();
    } catch (error) {
      const failure = error?.name === 'QuotaExceededError'
        ? '브라우저 저장 공간이 부족합니다. 공간을 확보한 뒤 다시 시도해 주세요.'
        : '일정 변경을 저장하지 못했습니다. 브라우저의 사이트 데이터 설정을 확인한 뒤 다시 시도해 주세요.';
      if (!dialog.open && !$('dialog[open]')) notice(failure, 9000);
      return failure;
    }
    // This write read the latest data, so an earlier read failure may be over.
    if (unread.size) readLocalState();
    // A queued write can outlive its editor. Refresh the data, not the user's selection.
    if (!applied || !dialog.open) {
      render();
      if (!applied) return '다른 창에서 일정이 바뀌었거나 삭제됐습니다. 입력한 내용을 복사한 뒤 최신 일정을 확인해 주세요.';
      return;
    }
    if (anchor === selected && result.action === 'save') {
      if (!filters.has(result.event.category)) {
        filters.add(result.event.category);
        setPreference(keys.filters, JSON.stringify([...filters]));
      }
      navigate(fromKey(result.event.start.slice(0, 10)));
      const scroller = $('.cv-scroll');
      if (!result.event.allDay && scroller) {
        const rowHeight = parseFloat(getComputedStyle(scroller).getPropertyValue('--cv-hour-height'));
        const minute = Number(result.event.start.slice(11, 13)) * 60 + Number(result.event.start.slice(14));
        scroller.scrollTop = Math.max(0, (minute / 60) * rowHeight - rowHeight);
      }
    } else render();
    notice(
      (isExample ? '예시 일정' : '일정') +
        (result.action === 'delete' ? '을 삭제했습니다.' : '을 저장했습니다.'),
    );
  }
}
function openSearch() {
  closeDrawer();
  showSearch({ events: allEvents(), categories, onSelect: openEvent });
}

function openExport() {
  closeDrawer();
  showExport({ readCalendar: exportPersonalCalendar, onDownload: downloadForIPhone });
}

function downloadForIPhone(json) {
  const link = document.createElement('a');
  link.download = 'dayfold-events-' + dateKey(today()) + '.json';
  const file = new Blob([json], { type: 'application/json;charset=utf-8' });
  const url = URL.createObjectURL(file);
  try {
    link.href = url;
    document.body.append(link);
    link.click();
    return link.download;
  } finally {
    link.remove();
    // Give Safari time to start the download before releasing its source.
    setTimeout(() => URL.revokeObjectURL(url), 60_000);
  }
}

function openConnections() {
  closeDrawer();
  showConnections({
    clientId,
    connected: google.connected,
    onPrepare: () => google.prepare(),
    onConnect: async (id) => {
      if (clientId !== id) google = new GoogleCalendar(id);
      clientId = id;
      setPreference(keys.client, id);
      await google.connect();
      previouslyConnected = true;
      render();
      // Consent succeeded independently of the first calendar read.
      refreshGoogle(true).catch((error) => notice(error.message));
    },
    onDisconnect: async () => {
      googleRequest++;
      fetchedRange = '';
      googleLoadFailed = false;
      googleEvents = [];
      previouslyConnected = false;
      try {
        await google.disconnect();
      } finally {
        render();
      }
    },
  });
}
function setDrawer(open) {
  const sidebar = $('#sidebar'),
    shade = $('#drawer-shade');
  const returnFocus = !open && (sidebar.contains(document.activeElement) || document.activeElement === shade);
  document.body.classList.toggle('drawer-open', open);
  $('.workspace').inert = open;
  // A closing menu is still visible, but it no longer takes focus or clicks.
  sidebar.inert = shade.inert = !open;
  if (open) {
    sidebar.setAttribute('role', 'dialog');
    sidebar.setAttribute('aria-modal', 'true');
  } else {
    sidebar.removeAttribute('role');
    sidebar.removeAttribute('aria-modal');
  }
  shade.hidden = !open;
  $('#menu-button').setAttribute('aria-expanded', String(open));
  if (open) $('#close-menu').focus();
  if (returnFocus) $('#menu-button').focus();
  if (open) return;
  // A wide window shows the sidebar all the time and has no transition to wait for.
  Promise.allSettled(sidebar.getAnimations().map((transition) => transition.finished)).then(() => {
    if (!document.body.classList.contains('drawer-open')) sidebar.inert = false;
  });
}
function closeDrawer() {
  if (document.body.classList.contains('drawer-open')) setDrawer(false);
}

document.querySelectorAll('[data-icon]').forEach((node) => {
  node.innerHTML = icon(node.dataset.icon);
});
try {
  const response = await fetch(new URL('./data/korean-holidays.json', import.meta.url));
  if (!response.ok) throw new Error();
  holidays = await response.json();
} catch {
  notice('공휴일 정보를 불러올 수 없습니다. 페이지를 새로고침해 주세요.');
}
readLocalState();
try {
  clientId = localStorage.getItem(keys.client) || '';
} catch {}
google = new GoogleCalendar(clientId);
buildFilters();
for (const [value, label] of Object.entries(views)) {
  const node = document.createElement('button');
  node.dataset.view = value;
  node.textContent = label;
  node.addEventListener('click', () => navigate(anchor, value));
  $('#view-tabs').append(node);
}
$('#prev').onclick = () => shiftPeriod(-1);
$('#next').onclick = () => shiftPeriod(1);
$('#today').onclick = () => navigate(today());
$('#mini-prev').onclick = () => {
  miniMonth.setMonth(miniMonth.getMonth() - 1);
  renderMini();
};
$('#mini-next').onclick = () => {
  miniMonth.setMonth(miniMonth.getMonth() + 1);
  renderMini();
};
$('#create').onclick = () => openEvent();
$('#nav-list').onclick = () => {
  closeDrawer();
  navigate(anchor, 'list');
};
$('#nav-calendar').onclick = () => {
  closeDrawer();
  navigate(anchor, lastCalendarView);
};
$('#nav-connect').onclick = openConnections;
$('#nav-export').onclick = openExport;
$('#search').onclick = openSearch;
$('#menu-button').onclick = () => setDrawer(true);
$('#drawer-shade').onclick = closeDrawer;
$('#close-menu').onclick = closeDrawer;
$('#example-toggle').onchange = (event) => {
  displayExamples = event.target.checked;
  setPreference(keys.showExamples, displayExamples ? '1' : '0');
  render();
};
$('#google-status').onclick = () =>
  google.connected ? refreshGoogle(true).catch((error) => notice(error.message)) : openConnections();
$('#reload-data').onclick = rereadLocalState;
document.addEventListener('keydown', (e) => {
  if (e.isComposing || document.querySelector('dialog[open]')) return;
  if (e.key === 'Escape') {
    closeDrawer();
    return;
  }
  if (e.key === 'Tab' && document.body.classList.contains('drawer-open')) {
    const focusables = [...$('#sidebar').querySelectorAll('button,input')].filter(
      (el) => !el.disabled && el.getClientRects().length,
    );
    const first = focusables[0],
      last = focusables.at(-1);
    if (e.shiftKey && document.activeElement === first) {
      e.preventDefault();
      last.focus();
    } else if (!e.shiftKey && document.activeElement === last) {
      e.preventDefault();
      first.focus();
    }
  }
  if (e.key.toLowerCase() === 'k' && (e.metaKey || e.ctrlKey)) {
    e.preventDefault();
    openSearch();
  }
});
window.addEventListener('storage', (e) => {
  if (
    !e.key ||
    e.key === 'calendar.events.v1' ||
    [keys.examples, keys.showExamples, keys.filters].includes(e.key)
  ) {
    readLocalState();
    render();
  }
});
function refreshClock() {
  if (document.hidden) return;
  if (previouslyConnected && !google.connected) {
    previouslyConnected = false;
    googleRequest++;
    fetchedRange = '';
    googleEvents = [];
    googleLoadFailed = true;
    notice('Google 연결이 만료되었습니다. 캘린더 연결에서 다시 로그인해 주세요.');
    render();
  }
  const now = today(),
    minuteKey = dateKey(now) + '-' + now.getHours() + '-' + now.getMinutes();
  if (lastCalendarDate !== dateKey(now)) {
    if (dateKey(anchor) === lastCalendarDate) {
      anchor = midnight(now);
      miniMonth = firstOfMonth(anchor);
    }
    lastCalendarDate = dateKey(now);
    render();
    fetchOnNavigate();
  }
  if (lastClockMinute === minuteKey) return;
  lastClockMinute = minuteKey;
  const line = $('.cv-now-line');
  if (line) line.style.top = ((now.getHours() * 60 + now.getMinutes()) / 1440) * 100 + '%';
  if (!document.querySelector('dialog[open]') && !$('#summary').contains(document.activeElement))
    renderSummary(visibleEvents());
}
matchMedia('(max-width:900px)').addEventListener('change', (e) => {
  if (!e.matches) closeDrawer();
});
document.addEventListener('visibilitychange', refreshClock);
setInterval(refreshClock, 30000);
render();
