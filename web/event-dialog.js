const pad = value => String(value).padStart(2, '0');

function localDate(date) {
  return [date.getFullYear(), pad(date.getMonth() + 1), pad(date.getDate())].join('-');
}

function localTime(date) {
  return [pad(date.getHours()), pad(date.getMinutes())].join(':');
}

function shiftDay(value, days) {
  const date = new Date(value + 'T12:00');
  date.setDate(date.getDate() + days);
  return localDate(date);
}

function detailRow(list, label, value) {
  if (!value) return;
  const term = document.createElement('dt');
  term.textContent = label;
  const detail = document.createElement('dd');
  detail.textContent = value;
  list.append(term, detail);
}

function showGoogleDetails(dialog, event) {
  const heading = dialog.querySelector('h2');
  heading.textContent = event.title;
  const source = document.createElement('p');
  source.className = 'ed-source';
  source.textContent = 'Google 캘린더 · 읽기 전용';
  heading.before(source);

  const details = document.createElement('dl');
  details.className = 'ed-details';
  const format = value => new Intl.DateTimeFormat('ko-KR', {
    year: 'numeric', month: 'long', day: 'numeric', weekday: 'short',
    ...(event.allDay ? {} : { hour: 'numeric', minute: '2-digit' })
  }).format(new Date(value));

  if (event.allDay) {
    const last = shiftDay(event.end.slice(0, 10), -1);
    const date = format(event.start);
    detailRow(details, '종일', last === event.start.slice(0, 10) ? date : date + ' – ' + format(last + 'T12:00'));
  } else {
    detailRow(details, '시작', format(event.start));
    detailRow(details, '종료', format(event.end));
  }
  detailRow(details, '장소', event.location);
  detailRow(details, '메모', event.notes);
  dialog.querySelector('.ed-body').append(details);
  const footer = dialog.querySelector('.ed-footer');
  footer.innerHTML = '<button type="button" class="ed-primary">닫기</button>';
  footer.querySelector('button').addEventListener('click', () => dialog.close());
}

function showEditor(dialog, {event, defaultDate, defaultTime, categories, onCommit}) {
  dialog.querySelector('h2').textContent = event ? '일정 수정' : '새 일정';
  const form = dialog.querySelector('form');
  const body = dialog.querySelector('.ed-body');
  body.innerHTML = `
    <label class="ed-field">일정 이름
      <input name="title" type="text" maxlength="200" required placeholder="어떤 일정인가요?" autocomplete="off">
    </label>
    <fieldset class="ed-categories">
      <legend>캘린더</legend>
      <div class="ed-options"></div>
    </fieldset>
    <fieldset class="ed-dates">
      <legend>날짜 및 시간</legend>
      <label class="ed-all-day"><input name="allDay" type="checkbox">종일</label>
      <div class="ed-range">
        <div class="ed-range-row"><span aria-hidden="true">시작</span>
          <input name="startDate" type="date" required aria-label="시작 날짜">
          <input name="startTime" type="time" required aria-label="시작 시간">
        </div>
        <div class="ed-range-row"><span aria-hidden="true">종료</span>
          <input name="endDate" type="date" required aria-label="종료 날짜">
          <input name="endTime" type="time" required aria-label="종료 시간">
        </div>
      </div>
    </fieldset>
    <label class="ed-field">장소
      <input name="location" type="text" maxlength="400" placeholder="장소 추가" autocomplete="off">
    </label>
    <label class="ed-field">메모
      <textarea name="notes" rows="2" maxlength="5000" placeholder="기억하고 싶은 내용"></textarea>
    </label>`;

  const f = form.elements;
  const initialStart = event?.start || (defaultDate || localDate(new Date())) + 'T' + (defaultTime || '09:00');
  const oneHourLater = new Date(new Date(initialStart).getTime() + 60 * 60 * 1000);
  const initialEnd = event?.end || localDate(oneHourLater) + 'T' + localTime(oneHourLater);
  f.title.value = event?.title || '';
  f.location.value = event?.location || '';
  f.notes.value = event?.notes || '';
  f.allDay.checked = Boolean(event?.allDay);
  f.startDate.value = initialStart.slice(0, 10);
  f.endDate.value = event?.allDay ? shiftDay(initialEnd.slice(0, 10), -1) : initialEnd.slice(0, 10);
  f.startTime.value = event?.allDay ? '09:00' : initialStart.slice(11, 16);
  f.endTime.value = event?.allDay ? '10:00' : initialEnd.slice(11, 16);

  const options = dialog.querySelector('.ed-options');
  const selected = categories.some(category => category.id === event?.category) ? event.category : categories[0]?.id;
  for (const {id, label, color} of categories) {
    const choice = document.createElement('label');
    const radio = document.createElement('input');
    radio.type = 'radio';
    radio.name = 'category';
    radio.value = id;
    radio.checked = selected === id;
    radio.required = true;
    const chip = document.createElement('span');
    chip.style.setProperty('--ed-chip', color);
    chip.textContent = label;
    choice.append(radio, chip);
    options.append(choice);
  }

  const categoryValue = () => form.querySelector('input[name="category"]:checked').value;
  function draftValues() {
    return [
      f.title.value, categoryValue(), f.allDay.checked, f.startDate.value, f.startTime.value,
      f.endDate.value, f.endTime.value, f.location.value, f.notes.value,
    ];
  }
  const initialValues = draftValues();

  const footer = dialog.querySelector('.ed-footer');
  footer.innerHTML = `
    <div class="ed-delete-group" hidden>
      <button type="button" class="ed-delete">삭제</button>
    </div>
    <div class="ed-actions">
      <button type="button" class="ed-secondary ed-cancel">취소</button>
      <button type="submit" class="ed-primary">저장</button>
    </div>
    <div class="ed-confirm" role="group" aria-labelledby="ed-question" hidden>
      <strong id="ed-question"></strong>
      <div><button type="button" class="ed-secondary" data-keep></button>
      <button type="button" class="ed-danger" data-remove></button></div>
    </div>`;
  const deleteGroup = footer.querySelector('.ed-delete-group');
  const actions = footer.querySelector('.ed-actions');
  const confirmation = footer.querySelector('.ed-confirm');
  const cancel = footer.querySelector('.ed-cancel');
  const save = footer.querySelector('.ed-primary');
  const remove = footer.querySelector('.ed-delete');
  const keep = confirmation.querySelector('[data-keep]');
  const confirm = confirmation.querySelector('[data-remove]');
  const feedback = dialog.querySelector('.ed-feedback');
  deleteGroup.hidden = !event;
  let confirming = null;
  let lastField = f.title;
  // Moving through the form during a confirmation must not change where editing resumes.
  body.addEventListener('focusin', e => { if (!confirming) lastField = e.target; });

  function setConfirmation(action) {
    confirming = action;
    deleteGroup.hidden = !event || Boolean(action);
    actions.hidden = Boolean(action);
    confirmation.hidden = !action;
    const discard = action === 'discard';
    confirmation.classList.toggle('ed-confirm-discard', discard);
    feedback.hidden = discard;
    if (!action) return;
    confirmation.querySelector('strong').textContent = discard ? '저장하지 않은 변경을 버릴까요?' : '이 일정을 삭제할까요?';
    keep.textContent = discard ? '계속 작성' : '삭제 취소';
    confirm.textContent = discard ? '변경 버리기' : '일정 삭제';
    keep.focus();
  }

  function resumeEditing() {
    const target = confirming === 'delete' ? remove : lastField;
    setConfirmation(null);
    (target.disabled ? f.title : target).focus();
  }

  function requestClose(e) {
    e.preventDefault();
    if (body.inert) {
      dialog.close();
    } else if (confirming && e.type !== 'click') {
      resumeEditing();
    } else if (draftValues().some((value, index) => value !== initialValues[index])) {
      setConfirmation('discard');
    } else {
      dialog.close();
    }
  }

  dialog.addEventListener('cancel', requestClose);
  dialog.addEventListener('keydown', e => {
    if (e.key !== 'Escape' || e.isComposing || e.defaultPrevented || body.inert) return;
    // A later native dialog cancel may not be cancelable. Handle Escape before it fires.
    if (e.repeat) e.preventDefault();
    else requestClose(e);
  });
  dialog.querySelector('.ed-close').addEventListener('click', requestClose);
  cancel.addEventListener('click', requestClose);
  remove.addEventListener('click', () => {
    feedback.textContent = '';
    setConfirmation('delete');
  });
  keep.addEventListener('click', resumeEditing);
  confirm.addEventListener('click', () => {
    if (confirming === 'discard') dialog.close();
    else if (confirming === 'delete') commit({action: 'delete', id: event.id});
  });

  function setPending(pending) {
    body.inert = pending;
    for (const button of [save, remove, keep, confirm]) button.disabled = pending;
    cancel.textContent = pending ? '닫기' : '취소';
  }

  async function commit(change) {
    if (!dialog.open || body.inert) return;
    const focus = document.activeElement;
    setPending(true);
    feedback.textContent = change.action === 'delete'
      ? '창을 닫아도 삭제는 계속됩니다.'
      : '창을 닫아도 저장은 계속됩니다.';
    const failure = await onCommit(change);
    if (!dialog.open) return;
    if (!failure) {
      dialog.close();
      return;
    }
    setPending(false);
    if (confirming) setConfirmation(null);
    feedback.textContent = failure;
    if (document.activeElement === document.body || document.activeElement === dialog) {
      (change.action === 'delete' ? cancel : focus).focus();
    }
  }

  function toggleTime() {
    for (const input of [f.startTime, f.endTime]) {
      input.hidden = f.allDay.checked;
      input.disabled = f.allDay.checked;
    }
  }
  toggleTime();

  function startValue() {
    return f.startDate.value + 'T' + (f.allDay.checked ? '00:00' : f.startTime.value);
  }
  function endValue() {
    if (f.allDay.checked && f.endDate.value) return shiftDay(f.endDate.value, 1) + 'T00:00';
    return f.endDate.value + 'T' + f.endTime.value;
  }
  let lastStart = startValue();

  f.allDay.addEventListener('change', () => {
    if (f.endDate.value && f.endTime.value === '00:00' && (!f.allDay.checked || f.endDate.value > f.startDate.value)) {
      // Pickers show an inclusive last day. Restore the following midnight when switching back.
      f.endDate.value = shiftDay(f.endDate.value, f.allDay.checked ? -1 : 1);
    } else if (!f.allDay.checked && f.endDate.value === f.startDate.value && f.endTime.value <= f.startTime.value) {
      const later = new Date(new Date(startValue()).getTime() + 60 * 60 * 1000);
      f.endDate.value = localDate(later);
      f.endTime.value = localTime(later);
    }
    toggleTime();
    lastStart = startValue();
  });
  function moveEndWithStart() {
    const nextStart = startValue();
    const oldStart = new Date(lastStart);
    const newStart = new Date(nextStart);
    const end = new Date(endValue());
    if (![oldStart, newStart, end].some(date => Number.isNaN(date.getTime())) && end > oldStart) {
      if (f.allDay.checked) {
        // Count calendar days without adding a local daylight-saving offset.
        const oldDay = Date.parse(lastStart.slice(0, 10) + 'T00:00Z');
        const newDay = Date.parse(nextStart.slice(0, 10) + 'T00:00Z');
        f.endDate.value = shiftDay(f.endDate.value, (newDay - oldDay) / 86400000);
      } else {
        const nextEnd = new Date(newStart.getTime() + (end.getTime() - oldStart.getTime()));
        f.endDate.value = localDate(nextEnd);
        f.endTime.value = localTime(nextEnd);
      }
    }
    if (!Number.isNaN(newStart.getTime())) lastStart = nextStart;
  }
  f.startDate.addEventListener('change', moveEndWithStart);
  f.startTime.addEventListener('change', moveEndWithStart);
  form.addEventListener('input', e => {
    lastField = e.target;
    for (const input of [f.title, f.endDate, f.endTime]) input.setCustomValidity('');
  });
  const id = event?.id || globalThis.crypto?.randomUUID?.() || 'local-' + Date.now() + '-' + Math.random().toString(36).slice(2);
  form.addEventListener('submit', submit => {
    submit.preventDefault();
    if (body.inert || !confirmation.hidden) return;
    const title = f.title.value.trim();
    if (!title) f.title.setCustomValidity('일정 이름을 입력해 주세요.');
    const start = startValue();
    const end = endValue();
    if (end <= start) {
      const control = f.allDay.checked || f.endDate.value < f.startDate.value ? f.endDate : f.endTime;
      control.setCustomValidity(f.allDay.checked ? '종료 날짜를 시작 날짜 이후로 선택해 주세요.' : '종료 시각을 시작 시각보다 늦게 선택해 주세요.');
    }
    if (!form.reportValidity()) return;
    commit({action: 'save', event: {
      id, title, category: categoryValue(),
      start, end, allDay: f.allDay.checked,
      location: f.location.value.trim(), notes: f.notes.value.trim(), source: 'local'
    }});
  });
  return f.title;
}

/** Keep the editor open when onCommit returns a problem the user can act on. */
export function editEvent(options) {
  if (document.querySelector('.event-dialog[open]')) return null;
  const {event, isExample} = options;
  const dialog = document.createElement('dialog');
  dialog.className = 'event-dialog';
  dialog.setAttribute('aria-labelledby', 'event-dialog-title');
  dialog.innerHTML = `
    <form>
      <div class="ed-header">
        <div><h2 id="event-dialog-title"></h2></div>
        <button type="button" class="ed-close" aria-label="창 닫기">
          <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="m6 6 12 12M18 6 6 18"/></svg>
        </button>
      </div>
      <div class="ed-body"></div>
      <p class="ed-feedback" role="status" aria-atomic="true"></p>
      <div class="ed-footer"></div>
    </form>`;
  dialog.addEventListener('close', () => dialog.remove(), {once: true});
  if (event?.source === 'google') {
    dialog.querySelector('.ed-close').addEventListener('click', () => dialog.close());
    showGoogleDetails(dialog, event);
  } else showEditor(dialog, options).autofocus = true;
  if (isExample) {
    const sample = document.createElement('p');
    sample.className = 'ed-source';
    sample.textContent = '예시 캘린더';
    dialog.querySelector('h2').before(sample);
  }
  document.body.append(dialog);
  dialog.showModal();
  return dialog;
}
