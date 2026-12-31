import { icon } from './icons.js';

const formatDate = new Intl.DateTimeFormat('ko-KR', {
  year: 'numeric', month: 'short', day: 'numeric', weekday: 'short',
});

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text != null) node.textContent = text;
  return node;
}

function glyph(name, size = 18) {
  const span = element('span', 'dfp-icon');
  span.setAttribute('aria-hidden', 'true');
  span.innerHTML = icon(name, size);
  return span;
}

function button(className, label) {
  const node = element('button', className, label);
  node.type = 'button';
  return node;
}

function panel(id, heading, iconName) {
  const existing = document.getElementById(id);
  if (existing) {
    existing.focus();
    return null;
  }
  const dialog = element('dialog', 'dfp-dialog');
  dialog.id = id;
  dialog.setAttribute('aria-labelledby', id + '-title');
  const header = element('div', 'dfp-heading');
  const badge = element('span', 'dfp-heading-icon');
  badge.append(glyph(iconName, 22));
  const title = element('h2', 'dfp-title', heading);
  title.id = id + '-title';
  const close = button('dfp-close');
  close.setAttribute('aria-label', '닫기');
  close.append(glyph('x', 19));
  close.addEventListener('click', () => dialog.close());
  header.append(badge, title, close);
  dialog.append(header);
  dialog.addEventListener('close', () => dialog.remove(), { once: true });
  let outsideStart = false;
  dialog.addEventListener('pointerdown', event => {
    outsideStart = outside(dialog, event);
  });
  dialog.addEventListener('click', event => {
    if (outsideStart && outside(dialog, event)) dialog.close();
    outsideStart = false;
  });
  return dialog;
}

function outside(dialog, event) {
  if (event.target !== dialog) return false;
  const bounds = dialog.getBoundingClientRect();
  return event.clientX < bounds.left || event.clientX >= bounds.right ||
    event.clientY < bounds.top || event.clientY >= bounds.bottom;
}

function open(dialog) {
  document.body.append(dialog);
  dialog.showModal();
}

export function showExport({ readCalendar, onDownload }) {
  const dialog = panel('dayfold-export-panel', '아이폰으로 내보내기', 'calendarDays');
  if (!dialog) return;
  const title = dialog.querySelector('.dfp-title');
  title.tabIndex = -1;
  title.autofocus = true;
  const body = element('div', 'dfp-export-body');
  const messages = element('div', 'dfp-export-messages');
  const summary = element('div', 'dfp-export-summary');
  summary.id = 'dayfold-export-summary';
  summary.setAttribute('role', 'status');
  summary.setAttribute('aria-atomic', 'true');
  dialog.setAttribute('aria-describedby', summary.id);
  const download = button('dfp-submit', 'JSON 파일 받기');
  const guide = element('div', 'dfp-export-guide');
  guide.append(
    element('strong', null, '아이폰 Dayfold에서 가져오려면'),
    element('p', null, '설정 → 웹 일정 가져오기에서 파일을 선택하세요.'),
    element('p', null, 'ID가 같으면 기존\u00a0일정을 유지합니다.'),
  );

  const changed = '일정이 바뀌었습니다. 다시 확인하세요.';
  const failed = '파일을 받지 못했습니다. 다시 시도하세요.';
  const scope = (count, problem) => [
    element('strong', null, `직접 만든 개인 일정 ${count}개`),
    element('p', null, '전체 기간 · 숨긴 분류 포함'),
    element('p', null, '장소와 메모도 파일에 담깁니다.'),
    element('p', null, '예시와 Google\u00a0일정은 제외합니다.'),
    problem
      ? element('p', 'dfp-error', problem)
      : element('p', null, '개인 파일이니 안전하게 보관하세요.'),
  ];
  const requested = filename => [
    element('strong', null, '다운로드를 요청했습니다.'),
    element('p', null, '브라우저 다운로드 목록을 확인하세요.'),
    element('strong', 'dfp-export-file', filename),
    element('p', null, '파일이 없으면 다운로드 차단 설정을 확인하고 다시 받으세요.'),
  ];

  // Invisible copies hold the tallest message's space, so the button stays put at any width or text size.
  const spacers = element('div', 'dfp-export-spacers');
  spacers.setAttribute('aria-hidden', 'true');
  for (const lines of [scope(0), scope(0, changed), scope(0, failed), requested('dayfold-events-0000-00-00.json')]) {
    const copy = element('div', 'dfp-export-summary');
    copy.append(...lines);
    spacers.append(copy);
  }
  messages.append(summary, spacers);
  body.append(messages, download, guide);
  dialog.append(body);

  function unavailable(reason) {
    summary.replaceChildren(element('p', null, reason));
    spacers.hidden = download.hidden = guide.hidden = true;
    if (dialog.open) dialog.querySelector('.dfp-close').focus();
  }

  let reviewed, total;
  function review() {
    let calendar;
    try {
      calendar = readCalendar();
    } catch (error) {
      // Damaged data arrives as a plain Error. Blocked or missing storage has another name.
      const damaged = error instanceof Error && error.name === 'Error';
      unavailable(damaged
        ? '저장된 일정을 읽을 수 없습니다. 사이트 데이터를 지우지 마세요. 이전에 받은 JSON 파일이나 아이폰에 옮긴 일정이 있는지 먼저 확인하세요.'
        : '일정에 접근할 수 없습니다. 브라우저에서 이 사이트의 데이터 저장을 허용한 뒤 다시 시도하세요.');
      return false;
    }
    if (!calendar.events.length) {
      unavailable('내보낼 개인 일정이 없습니다. 새 일정을 등록한 뒤 다시 시도해 주세요.');
      return false;
    }
    // Recheck the exact export, not just the count: another tab can change a note.
    const json = JSON.stringify(calendar, null, 2);
    if (json === reviewed) return true;
    total = calendar.events.length;
    summary.replaceChildren(...scope(total, reviewed !== undefined && changed));
    reviewed = json;
    download.textContent = 'JSON 파일 받기';
    return false;
  }

  download.addEventListener('click', () => {
    if (!review()) return;
    try {
      const filename = onDownload(reviewed);
      summary.replaceChildren(...requested(filename));
    } catch {
      summary.replaceChildren(...scope(total, failed));
    }
    download.textContent = 'JSON 파일 다시 받기';
  });
  review();
  open(dialog);
}

export function showSearch({ events, categories, onSelect }) {
  const dialog = panel('dayfold-search-panel', '일정 검색', 'search');
  if (!dialog) return;
  const field = element('label', 'dfp-search-field');
  const query = element('input');
  query.type = 'search';
  query.placeholder = '제목, 장소, 메모로 검색';
  query.setAttribute('aria-label', '일정 검색어');
  query.autocomplete = 'off';
  query.autofocus = true;
  field.append(glyph('search', 19), query);
  const status = element('div', 'dfp-search-status');
  status.setAttribute('role', 'status');
  const results = element('ul', 'dfp-results');
  const sorted = [...events].sort((a, b) => a.start.localeCompare(b.start) || a.title.localeCompare(b.title, 'ko'));
  const categoryMap = new Map(categories.map(category => [category.id, category]));
  const searchable = sorted.map(event => ({
    event, terms: [event.title, event.location, event.notes].filter(Boolean).join(' ').normalize('NFC').toLocaleLowerCase('ko'),
  }));

  function render() {
    results.replaceChildren();
    const words = query.value.normalize('NFC').trim().toLocaleLowerCase('ko').split(/\s+/).filter(Boolean);
    const matching = searchable.filter(({ terms }) => words.every(word => terms.includes(word)));
    status.textContent = (words.length ? '검색 결과 ' : '일정 ') + matching.length + '개';
    const fragment = document.createDocumentFragment();
    for (const { event } of matching) {
      const category = categoryMap.get(event.category);
      const item = element('li');
      const action = button('dfp-result');
      const badge = element('span', 'dfp-result-icon');
      badge.style.backgroundColor = category?.tint || '#efedf9';
      badge.style.color = category?.ink || '#504399';
      badge.append(glyph(category?.icon || 'calendar', 18));
      const details = element('span', 'dfp-result-copy');
      const label = element('strong', null, event.title);
      const date = new Date(event.start);
      const day = Number.isFinite(date.getTime()) ? formatDate.format(date) : event.start.slice(0, 10);
      const time = event.allDay ? '종일' : event.start.slice(11, 16);
      const subtitle = [day, time, event.location].filter(Boolean).join(' · ');
      details.append(label, element('span', 'dfp-result-meta', subtitle));
      const tag = element('span', 'dfp-category', event.source === 'google' ? 'Google' : category?.label);
      action.append(badge, details, tag);
      action.addEventListener('click', () => {
        dialog.close();
        onSelect(event);
      });
      item.append(action);
      fragment.append(item);
    }
    if (!matching.length) {
      fragment.append(element('li', 'dfp-empty', words.length ? '검색어와 일치하는 일정이 없습니다.' : '검색할 일정이 없습니다.'));
    }
    results.append(fragment);
    results.scrollTop = 0;
  }

  query.addEventListener('input', render);
  dialog.addEventListener('keydown', event => {
    if (event.isComposing) return;
    const actions = [...results.querySelectorAll('button')];
    if (!actions.length) return;
    if (event.key === 'Enter' && event.target === query) {
      event.preventDefault();
      actions[0].click();
    } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      if (event.target !== query && !actions.includes(event.target)) return;
      event.preventDefault();
      const index = actions.indexOf(event.target);
      if (event.key === 'ArrowUp' && index <= 0) query.focus();
      else actions[Math.min(actions.length - 1, index + (event.key === 'ArrowDown' ? 1 : -1))].focus();
    }
  });
  dialog.append(field, status, results);
  open(dialog);
  render();
  query.focus();
}

function external(label, href) {
  const link = element('a', 'dfp-link', label);
  link.href = href;
  link.target = '_blank';
  link.rel = 'noopener noreferrer';
  return link;
}

function connectionGuide() {
  const guide = element('details', 'dfp-guide');
  const summary = element('summary', null, '처음 연결하시나요?');
  summary.append(glyph('chevronDown', 15));
  const steps = element('ol', 'dfp-steps');
  const api = element('li');
  api.append(external('Google Calendar API', 'https://console.cloud.google.com/apis/library/calendar-json.googleapis.com'), '를 사용할 프로젝트에서 활성화하세요.');
  const auth = element('li');
  auth.append(external('Google 인증 플랫폼', 'https://console.cloud.google.com/auth/overview'), '에서 동의 화면을 설정하세요. 외부 테스트 중이면 사용할 Google 계정을 테스트 사용자에 추가하세요.');
  const client = element('li');
  client.append(external('클라이언트', 'https://console.cloud.google.com/auth/clients'), '에서 웹 애플리케이션용 OAuth 클라이언트를 만들고, 승인된 JavaScript 원본에 아래 주소를 등록하세요.');
  const origin = element('div', 'dfp-origin');
  const value = element('code', null, window.location.origin);
  const copy = button('dfp-copy');
  copy.setAttribute('aria-label', '현재 주소 복사');
  copy.title = '현재 주소 복사';
  copy.append(glyph('copy', 16));
  const report = element('span', 'dfp-copy-report');
  report.setAttribute('role', 'status');
  copy.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(window.location.origin);
      report.textContent = '복사했습니다.';
    } catch {
      const range = document.createRange();
      range.selectNodeContents(value);
      const selection = window.getSelection();
      selection?.removeAllRanges();
      selection?.addRange(range);
      report.textContent = '주소를 선택했습니다. 복사해 주세요.';
    }
  });
  origin.append(value, copy);
  client.append(origin, report);
  steps.append(api, auth, client, element('li', null, '생성된 클라이언트 ID를 위 입력란에 붙여 넣으세요.'));
  guide.append(summary, steps);
  return guide;
}

const webClientId = /^[a-z\d._-]+\.apps\.googleusercontent\.com$/i;

export function showConnections({ clientId = '', connected = false, onConnect, onDisconnect, onPrepare }) {
  const dialog = panel('dayfold-connections-panel', '캘린더 연결', 'link');
  if (!dialog) return;
  let active = connected;
  let busy = false;
  let preparedId;
  const body = element('div', 'dfp-connection');
  const service = element('div', 'dfp-service');
  const logo = element('span', 'dfp-service-icon');
  logo.append(glyph('google', 25));
  const name = element('div', 'dfp-service-name');
  name.append(element('strong', null, 'Google 캘린더'), element('span', null, '기본 캘린더 · 읽기 전용'));
  const state = element('span', 'dfp-connection-state');
  service.append(logo, name, state);
  const description = element('p', 'dfp-description');
  const form = element('form', 'dfp-connection-form');
  const settings = element('div', 'dfp-client-fields');
  const label = element('label', 'dfp-label', 'OAuth 클라이언트 ID');
  const input = element('input', 'dfp-client-id');
  input.id = 'dayfold-google-client-id';
  input.type = 'text';
  input.autocomplete = 'off';
  input.autocapitalize = 'none';
  input.spellcheck = false;
  input.placeholder = '…apps.googleusercontent.com';
  input.value = clientId;
  label.htmlFor = input.id;
  const hint = element('p', 'dfp-hint', '웹 애플리케이션용 공개 ID를 입력하세요.');
  hint.id = 'dayfold-google-client-hint';
  input.setAttribute('aria-describedby', hint.id);
  settings.append(label, input, hint, connectionGuide());
  const feedback = element('p', 'dfp-feedback');
  feedback.setAttribute('role', 'status');
  const submit = button('dfp-submit');
  submit.type = 'submit';
  form.noValidate = true;
  form.append(settings, feedback, submit);

  function preload() {
    const id = input.value.trim();
    if (!onPrepare || active || id === preparedId || !webClientId.test(id)) return;
    preparedId = id;
    try {
      Promise.resolve(onPrepare(id)).catch(() => { if (preparedId === id) preparedId = undefined; });
    } catch {
      preparedId = undefined;
    }
  }

  function sync() {
    state.textContent = active ? '연결됨' : '연결 전';
    state.classList.toggle('dfp-connected', active);
    description.textContent = active
      ? 'Google 일정이 내 캘린더에 함께 표시됩니다. 새로고침하거나 권한이 만료되면 다시 연결해 주세요.'
      : 'Google 계정을 연결하면 기본 캘린더의 일정을 Dayfold에서 함께 볼 수 있습니다.';
    settings.hidden = active;
    input.disabled = busy || active;
    submit.disabled = busy;
    submit.classList.toggle('dfp-secondary', active);
    const verb = active ? '연결 해제' : 'Google 계정 연결';
    submit.textContent = busy ? (active ? '해제 중…' : '연결 중…') : verb;
  }

  function message(text, error = false) {
    feedback.textContent = text;
    feedback.classList.toggle('dfp-error', error);
  }
  input.addEventListener('input', () => {
    input.removeAttribute('aria-invalid');
    message('');
    preload();
  });
  form.addEventListener('submit', async event => {
    event.preventDefault();
    if (busy) return;
    const id = input.value.trim();
    if (!active && !webClientId.test(id)) {
      input.setAttribute('aria-invalid', 'true');
      message('apps.googleusercontent.com으로 끝나는 웹 클라이언트 ID를 입력해 주세요.', true);
      input.focus();
      return;
    }
    const wasActive = active;
    busy = true;
    message('');
    sync();
    try {
      if (wasActive) await onDisconnect();
      else await onConnect(id);
      active = !wasActive;
      message(active ? 'Google 캘린더를 연결했습니다.' : 'Google 캘린더 연결을 해제했습니다.');
    } catch (error) {
      if (wasActive) active = false;
      message(error?.message || '연결 상태를 변경하지 못했습니다. 다시 시도해 주세요.', true);
    } finally {
      busy = false;
      sync();
      if (dialog.open) submit.focus();
    }
  });
  body.append(service, description, form);
  dialog.append(body);
  sync();
  open(dialog);
  preload();
}
