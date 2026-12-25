const SCOPE = 'https://www.googleapis.com/auth/calendar.events.owned.readonly';
const ENDPOINT = 'https://www.googleapis.com/calendar/v3/calendars/primary/events';
const RECONNECT = 'Google 캘린더를 다시 연결해 주세요.';
const GIS_URL = 'https://accounts.google.com/gsi/client';
let loadingLibrary;

function oauth() {
  return globalThis.google?.accounts?.oauth2;
}

function loadLibrary() {
  if (oauth()) return Promise.resolve(oauth());
  if (loadingLibrary) return loadingLibrary;
  loadingLibrary = new Promise((resolve, reject) => {
    const script = document.createElement('script');
    let timer;
    function finish() {
      clearTimeout(timer);
      script.onload = script.onerror = null;
      if (oauth()) {
        resolve(oauth());
      } else {
        script.remove();
        reject(new Error('Google 로그인 모듈을 불러오지 못했어요. 네트워크 연결을 확인해 주세요.'));
      }
    }
    script.src = GIS_URL;
    script.async = true;
    script.onload = script.onerror = finish;
    timer = setTimeout(finish, 12000);
    document.head.append(script);
  }).finally(() => { loadingLibrary = null; });
  return loadingLibrary;
}

function authorizationError(type) {
  const messages = {
    access_denied: 'Google 캘린더 읽기 권한을 허용해야 일정을 볼 수 있어요.',
    popup_closed: 'Google 연결 창을 닫았어요. 연결하려면 다시 눌러 주세요.',
    popup_failed_to_open: 'Google 연결 팝업을 열 수 없어요. 팝업을 허용한 뒤 다시 눌러 주세요.',
    invalid_client: 'OAuth 클라이언트 ID와 승인된 자바스크립트 원본을 확인해 주세요.',
    origin_mismatch: 'Google Cloud의 승인된 자바스크립트 원본에 현재 주소를 등록해 주세요.',
  };
  return new Error(messages[type] || 'Google 계정을 연결하지 못했어요. 클라이언트 ID와 네트워크를 확인해 주세요.');
}

const pad = number => String(number).padStart(2, '0');

function localDateTime(value) {
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) return '';
  const day = [date.getFullYear(), pad(date.getMonth() + 1), pad(date.getDate())].join('-');
  return day + 'T' + pad(date.getHours()) + ':' + pad(date.getMinutes());
}

function normalizeEvent(item) {
  if (!item?.id || item.status === 'cancelled') return null;
  const allDay = Boolean(item.start?.date);
  let start;
  let end;
  if (allDay) {
    if (!item.end?.date) return null;
    start = item.start.date + 'T00:00';
    end = item.end.date + 'T00:00';
  } else {
    if (!item.start?.dateTime || !item.end?.dateTime) return null;
    start = localDateTime(item.start.dateTime);
    end = localDateTime(item.end.dateTime);
    if (!start || !end) return null;
  }
  return {
    id: 'google:' + item.id,
    title: item.summary || '(제목 없음)',
    category: 'personal',
    source: 'google',
    start, end, allDay,
    location: item.location || '',
    notes: item.description || '',
  };
}

function boundary(value) {
  if (typeof value === 'string' && /^\d{4}-\d\d-\d\d$/.test(value)) {
    return new Date(value + 'T00:00');
  }
  return new Date(value);
}

export class GoogleCalendar {
  #clientId;
  #token = '';
  #expiresAt = 0;
  #generation = 0;
  #pending;
  #cancelAuthorization;

  constructor(clientId = '') {
    this.#clientId = clientId.trim();
  }

  get connected() {
    return Boolean(this.#token) && Date.now() < this.#expiresAt;
  }

  prepare() {
    return loadLibrary().then(() => undefined);
  }

  connect() {
    if (!this.#clientId) return Promise.reject(new Error('웹 애플리케이션용 OAuth 클라이언트 ID를 입력해 주세요.'));
    if (this.connected) return Promise.resolve();
    if (this.#pending) return this.#pending;
    const generation = ++this.#generation;
    const request = (sdk) => {
      if (generation !== this.#generation) throw new Error(RECONNECT);
      return new Promise((resolve, reject) => {
        this.#cancelAuthorization = () => reject(new Error(RECONNECT));
        const client = sdk.initTokenClient({
          client_id: this.#clientId,
          scope: SCOPE,
          include_granted_scopes: false,
          callback: response => {
            if (generation !== this.#generation) return reject(new Error(RECONNECT));
            if (response.error) return reject(authorizationError(response.error));
            if (!response.access_token || !sdk.hasGrantedAllScopes(response, SCOPE)) {
              return reject(authorizationError('access_denied'));
            }
            const lifetime = Number(response.expires_in);
            if (!(lifetime > 0)) return reject(new Error(RECONNECT));
            this.#token = response.access_token;
            this.#expiresAt = Date.now() + lifetime * 1000;
            resolve();
          },
          error_callback: error => reject(authorizationError(error.type)),
        });
        client.requestAccessToken({ prompt: 'select_account' });
      });
    };
    // If the dialog preloaded GIS, open the popup within the original click.
    const connection = oauth() ? request(oauth()) : loadLibrary().then(request);
    this.#pending = connection.finally(() => {
      if (generation === this.#generation) {
        this.#pending = null;
        this.#cancelAuthorization = null;
      }
    });
    return this.#pending;
  }

  async list(startDate, endDate) {
    if (!this.connected) throw new Error(RECONNECT);
    const start = boundary(startDate);
    const end = boundary(endDate);
    if (!(start < end)) throw new Error('일정을 조회할 날짜 범위를 확인해 주세요.');
    const generation = this.#generation;
    const url = new URL(ENDPOINT);
    url.search = new URLSearchParams({
      timeMin: start.toISOString(), timeMax: end.toISOString(),
      timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      singleEvents: 'true', orderBy: 'startTime', maxResults: '2500',
      fields: 'nextPageToken,items(id,status,summary,start,end,location,description)',
    });
    const events = [];
    let nextPage;
    do {
      if (generation !== this.#generation || !this.connected) throw new Error(RECONNECT);
      if (nextPage) url.searchParams.set('pageToken', nextPage);
      let response;
      try {
        response = await fetch(url, {
          headers: { Authorization: 'Bearer ' + this.#token },
          cache: 'no-store', credentials: 'omit',
        });
      } catch {
        throw new Error('Google 캘린더에 접속할 수 없어요. 네트워크 연결을 확인해 주세요.');
      }
      if (generation !== this.#generation) throw new Error(RECONNECT);
      if (response.status === 401) {
        this.#token = '';
        this.#generation++;
        throw new Error(RECONNECT);
      }
      if (response.status === 403) {
        throw new Error('Google 캘린더 조회가 거부됐어요. Calendar API 사용 설정, 읽기 권한과 할당량을 확인해 주세요.');
      }
      if (!response.ok) throw new Error('Google 캘린더를 조회하지 못했어요. 잠시 후 다시 시도해 주세요.');
      const page = await response.json();
      for (const item of page.items || []) {
        const event = normalizeEvent(item);
        if (event) events.push(event);
      }
      nextPage = page.nextPageToken;
    } while (nextPage);
    if (generation !== this.#generation || !this.connected) throw new Error(RECONNECT);
    return events;
  }

  async disconnect() {
    const token = this.connected ? this.#token : '';
    this.#generation++;
    this.#token = '';
    this.#expiresAt = 0;
    this.#cancelAuthorization?.();
    this.#cancelAuthorization = null;
    this.#pending = null;
    if (!token) return;
    const failure = '이 기기의 연결을 해제했어요. Google 계정의 연결된 앱에서 접근 권한 해제를 확인해 주세요.';
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(failure)), 10000);
      oauth().revoke(token, response => {
        clearTimeout(timer);
        if (response?.successful) resolve();
        else reject(new Error(failure));
      });
    });
  }
}
