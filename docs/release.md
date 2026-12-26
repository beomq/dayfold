# Dayfold를 App Store에 올리기

GitHub Actions에서 직접 실행할 때만 움직인다. 코드를 푸시하거나 태그를 만드는 것만으로는 시작하지 않는다.

1. `main`에 있는 커밋에 `v1.0.1+17`처럼 버전과 빌드 번호를 적은 태그를 만든다. 빌드 번호는 이미 올린 번호보다 커야 한다. 프로젝트 파일의 버전은 고치지 않는다.
2. **Actions → Release → Run workflow**에서 그 태그를 골라 실행한다. 단위 검사를 통과하면 서명해서 TestFlight에 올린다.
3. TestFlight에서 확인한 뒤 심사에 넣으려면 **Review**를 `main`에서 실행하고 버전, 빌드 번호, 달라진 점을 한국어와 영어로 적는다. 영어 글은 스토어에 한국어 말고 다른 언어가 있을 때 쓴다. 첫 버전에는 달라진 점을 적을 수 없어서 건너뛰고, 스토어 페이지에 빈 곳이 있으면 무엇이 비었는지 알려 주고 멈춘다. 다른 버전이 심사 중이면 건드리지 않는다.
4. 승인되면 App Store Connect에서 직접 출시한다. 승인만으로 공개되지 않는다.

## 처음 한 번 넣을 비밀 값

저장소의 **Settings → Secrets and variables → Actions → Repository secrets**에 넣는다. 파일이나 이슈, 실행 입력에는 적지 않는다.

| 이름 | 어디서 얻나 |
| --- | --- |
| `ASC_KEY_ID` | [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api)의 사용자 및 액세스 → 통합 → App Store Connect API → 팀 키에서 만든 키의 ID |
| `ASC_ISSUER_ID` | 같은 화면 위쪽의 Issuer ID |
| `ASC_KEY_P8` | 같은 키를 만들 때 한 번만 받을 수 있는 `.p8` 파일의 내용 전체 |
| `APPLE_TEAM_ID` | [Apple Developer](https://developer.apple.com/account)의 멤버십 세부사항에 있는 팀 ID |

키의 역할은 **관리자**여야 한다. 배포 인증서를 저장하지 않고 이 키로 Apple의 클라우드 서명을 받기 때문이다. 팀 키는 같은 팀의 모든 앱에 쓸 수 있다.

## 첫 실행 전에 준비할 것

- App Store Connect에 번들 ID `com.dayfold.personal`로 앱을 만든다. 번들 ID는 첫 빌드를 올린 뒤에는 바꿀 수 없다.
- Apple Developer의 Identifiers에서 앱에는 HealthKit과 App Groups를, 위젯 `com.dayfold.personal.AgendaWidget`에는 App Groups를 켜고 두 곳에 `group.com.dayfold.personal`을 연결한다.
- 스토어 소개, 스크린샷, 개인정보처리방침 주소, 지원 주소, App Privacy 답변, 연령 등급, 심사 연락처를 채운다.

## 키 없이 확인하기

```sh
VERSION=1.0.1 BUILD=17 scripts/archive.sh /tmp/Dayfold.xcarchive
```

서명과 업로드 전까지를 Mac에서 확인한다. 작업과 같은 Xcode 27.3을 쓴다.
