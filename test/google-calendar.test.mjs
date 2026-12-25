import assert from 'node:assert/strict';
import test from 'node:test';
import { GoogleCalendar } from '../web/google-calendar.js';

const scope = 'https://www.googleapis.com/auth/calendar.events.owned.readonly';

function installGoogle(t, authorize, revoke = (_, callback) => callback({ successful: true })) {
  const oldGoogle = globalThis.google;
  globalThis.google = { accounts: { oauth2: {
    initTokenClient(config) {
      assert.equal(config.scope, scope);
      assert.equal(config.include_granted_scopes, false);
      return { requestAccessToken: () => authorize(config) };
    },
    hasGrantedAllScopes: (response, required) => response.scope.split(' ').includes(required),
    revoke,
  } } };
  t.after(() => { globalThis.google = oldGoogle; });
}

function grant(config, expiresIn = 3600) {
  config.callback({ access_token: 'token-A', expires_in: expiresIn, scope });
}

function mockFetch(t, handler) {
  t.mock.method(globalThis, 'fetch', handler);
}

const from = new Date(2026, 11, 1);
const until = new Date(2026, 11, 8);

test('기본 캘린더의 반복 일정과 종일 일정을 끝 페이지까지 날짜 범위로 조회한다', async (t) => {
  installGoogle(t, grant);
  const calendar = new GoogleCalendar('sample.apps.googleusercontent.com');
  await calendar.prepare();
  await calendar.connect();
  const pages = [];
  mockFetch(t, async (input, options) => {
    const url = new URL(input);
    assert.equal(url.pathname, '/calendar/v3/calendars/primary/events');
    assert.equal(url.searchParams.get('singleEvents'), 'true');
    assert.equal(url.searchParams.get('timeMin'), from.toISOString());
    assert.equal(url.searchParams.get('timeMax'), until.toISOString());
    assert.equal(options.headers.Authorization, 'Bearer token-A');
    pages.push(url.searchParams.get('pageToken'));
    if (pages.length === 1) {
      return Response.json({ nextPageToken: 'next', items: [
        { id: 'holiday', summary: '제주 여행', start: { date: '2026-12-01' }, end: { date: '2026-12-03' } },
        { status: 'cancelled', id: 'removed' },
      ] });
    }
    return Response.json({ items: [{
      id: 'meeting', location: '강남', description: '디자인 리뷰',
      start: { dateTime: '2026-12-03T09:00:00+09:00' }, end: { dateTime: '2026-12-03T10:00:00+09:00' },
    }] });
  });
  const [holiday, meeting] = await calendar.list(from, until);
  assert.deepEqual(pages, [null, 'next']);
  assert.deepEqual(holiday, {
    id: 'google:holiday', title: '제주 여행', source: 'google', category: 'personal',
    start: '2026-12-01T00:00', end: '2026-12-03T00:00', allDay: true, location: '', notes: '',
  });
  assert.equal(meeting.location, '강남');
  assert.equal(meeting.notes, '디자인 리뷰');
  assert.ok(meeting.title);
  assert.equal(new Date(meeting.start).getTime(), Date.parse('2026-12-03T00:00:00Z'));
});

test('권한 거부와 팝업 닫힘 뒤 사용자가 연결을 재시도할 수 있다', async (t) => {
  let attempt = 0;
  installGoogle(t, config => {
    if (++attempt === 1) config.callback({ error: 'access_denied' });
    else if (attempt === 2) config.error_callback({ type: 'popup_closed' });
    else grant(config);
  });
  const calendar = new GoogleCalendar('sample.apps.googleusercontent.com');
  await assert.rejects(calendar.connect(), /권한/);
  await assert.rejects(calendar.connect(), /닫/);
  assert.equal(calendar.connected, false);
  await calendar.connect();
  assert.equal(calendar.connected, true);
});

test('만료되거나 Google이 401로 거부한 토큰은 다시 쓰지 않는다', async (t) => {
  let duration = 3600;
  installGoogle(t, config => grant(config, duration));
  const calendar = new GoogleCalendar('sample.apps.googleusercontent.com');
  await calendar.connect();
  let requests = 0;
  mockFetch(t, async () => { requests++; return new Response(null, { status: 401 }); });
  await assert.rejects(calendar.list(from, until), /연결/);
  await assert.rejects(calendar.list(from, until), /연결/);
  assert.equal(requests, 1);
  assert.equal(calendar.connected, false);
  duration = 1;
  await calendar.connect();
  t.mock.method(Date, 'now', () => new Date().getTime() + 2000);
  assert.equal(calendar.connected, false);
  await assert.rejects(calendar.list(from, until), /연결/);
});

test('연결 해제 중 끝난 이전 조회가 화면에 전달되지 않는다', async (t) => {
  let revoked;
  installGoogle(t, grant, (token, callback) => { revoked = token; callback({ successful: true }); });
  const calendar = new GoogleCalendar('sample.apps.googleusercontent.com');
  await calendar.connect();
  let finish;
  mockFetch(t, () => new Promise(resolve => { finish = resolve; }));
  const query = calendar.list(from, until);
  await calendar.disconnect();
  assert.equal(revoked, 'token-A');
  assert.equal(calendar.connected, false);
  finish(Response.json({ items: [] }));
  await assert.rejects(query, /연결/);
});

test('이전 토큰의 지연된 401 응답이 재연결한 계정을 끊지 않는다', async (t) => {
  let now = Date.now();
  t.mock.method(Date, 'now', () => now);
  installGoogle(t, config => grant(config, 1));
  const calendar = new GoogleCalendar('sample.apps.googleusercontent.com');
  await calendar.connect();
  let finish;
  mockFetch(t, () => new Promise(resolve => { finish = resolve; }));
  const staleQuery = calendar.list(from, until);
  now += 2000;
  await calendar.connect();
  finish(new Response(null, { status: 401 }));
  await assert.rejects(staleQuery, /연결/);
  assert.equal(calendar.connected, true);
});
