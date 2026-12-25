---
artifactId: dayfold-navigation
kind: project-map
revision: 1
---

# Dayfold 화면 이동 · 메뉴 개편 전

2026년 12월 4일 개편 전 화면을 보관한 구조도입니다. 아래 그림과 코드 위치는 당시 버전 기준입니다. 현재 앱에서는 홈 상단에서 활동·지출 캘린더도 선택할 수 있고, 결제 내역과 가고 싶은 곳은 기록 목록에서 엽니다. [현재 메뉴 구성](./index.md#현재-아이폰-앱)

![메뉴 개편 전 Dayfold 화면 이동](./dayfold-navigation.svg)

[Excalidraw 원본](./dayfold-navigation.excalidraw.md) · [검증 스펙](./specs/dayfold-navigation.json)

- Source: `/Users/beomseok/Desktop/프로젝트/Flutter_앱/token`
- Commit: `uncommitted`

## Evidence status

- `role-all` **fact** — 캘린더 선택 · 전체 캘린더 — `ios/App/DayfoldApp.swift:415#private func roleHeader`, `ios/App/DayfoldApp.swift:25#enum CalendarRole`, `ios/App/AgendaView.swift:3#enum AgendaMode`, `ios/App/AgendaView.swift:93#struct AgendaView`
- `all-views` **fact** — 일간 · 주간 · 월간 · 목록 · 일정과 생활 기록 — `ios/App/DayfoldApp.swift:415#private func roleHeader`, `ios/App/DayfoldApp.swift:25#enum CalendarRole`, `ios/App/AgendaView.swift:3#enum AgendaMode`, `ios/App/AgendaView.swift:93#struct AgendaView`
- `role-workout` **fact** — 캘린더 선택 · 운동 캘린더 — `ios/App/DayfoldApp.swift:415#private func roleHeader`, `ios/App/DayfoldApp.swift:25#enum CalendarRole`, `ios/App/DayfoldApp.swift:515#private func roleCalendar`, `ios/App/WorkoutCalendarView.swift:3#struct WorkoutCalendarView`, `ios/App/WorkoutCalendarDetail.swift:143#WorkoutWeekReport`
- `workout-review` **fact** — 월간 운동 · 주간 결산 · 운동 상세 · 건강 가져오기 — `ios/App/DayfoldApp.swift:415#private func roleHeader`, `ios/App/DayfoldApp.swift:25#enum CalendarRole`, `ios/App/DayfoldApp.swift:515#private func roleCalendar`, `ios/App/WorkoutCalendarView.swift:3#struct WorkoutCalendarView`, `ios/App/WorkoutCalendarDetail.swift:143#WorkoutWeekReport`
- `role-reading` **fact** — 캘린더 선택 · 독서 캘린더 — `ios/App/DayfoldApp.swift:415#private func roleHeader`, `ios/App/DayfoldApp.swift:25#enum CalendarRole`, `ios/App/DayfoldApp.swift:515#private func roleCalendar`, `ios/App/ReadingCalendarView.swift:3#struct ReadingCalendarView`
- `reading-check` **fact** — 월간 독서 · 오늘 읽음 · 책과 메모 남기기 — `ios/App/DayfoldApp.swift:415#private func roleHeader`, `ios/App/DayfoldApp.swift:25#enum CalendarRole`, `ios/App/DayfoldApp.swift:515#private func roleCalendar`, `ios/App/ReadingCalendarView.swift:3#struct ReadingCalendarView`
- `record-index` **fact** — 기록 목록 — `ios/App/JournalDaySection.swift:162#enum RecordLibrary`, `ios/App/DayfoldApp.swift:769#private func libraryDetail`
- `libraries` **fact** — 운동 · 활동 · 레슨 · 독서 · 면접 · 지출 · 메모 · 전체 — `ios/App/JournalDaySection.swift:162#enum RecordLibrary`, `ios/App/DayfoldApp.swift:769#private func libraryDetail`
- `quick-add` **fact** — ＋ 일정과 기록 — `ios/App/AgendaView.swift:837#struct QuickAddMenu`, `ios/App/DayfoldApp.swift:697#private func agenda(`, `ios/App/JournalEntry.swift:3#enum JournalKind`
- `new-entry` **fact** — 일정 잡기 · 방금 한 일 · 루틴 · 생활 기록 · 결제 내역 · 가고 싶은 곳 — `ios/App/AgendaView.swift:837#struct QuickAddMenu`, `ios/App/DayfoldApp.swift:697#private func agenda(`, `ios/App/JournalEntry.swift:3#enum JournalKind`
- `home-tools` **fact** — 검색 · 설정 — `ios/App/DayfoldApp.swift:559#private var sideActionButtons`, `ios/App/DayfoldSettings.swift:5#struct DayfoldSettings`, `ios/App/DayfoldApp.swift:248#EventSearch(events:`
- `utilities` **fact** — 일정·기록 검색 · 캘린더 연결 · 위젯 · 결제 문자와 단축어 — `ios/App/DayfoldApp.swift:559#private var sideActionButtons`, `ios/App/DayfoldSettings.swift:5#struct DayfoldSettings`, `ios/App/DayfoldApp.swift:248#EventSearch(events:`
- `role-all-route` **fact** — 보기 전환 — `ios/App/DayfoldApp.swift:415#private func roleHeader`, `ios/App/DayfoldApp.swift:25#enum CalendarRole`, `ios/App/AgendaView.swift:3#enum AgendaMode`, `ios/App/AgendaView.swift:93#struct AgendaView`
- `role-workout-route` **fact** — 운동 보기 — `ios/App/DayfoldApp.swift:415#private func roleHeader`, `ios/App/DayfoldApp.swift:25#enum CalendarRole`, `ios/App/DayfoldApp.swift:515#private func roleCalendar`, `ios/App/WorkoutCalendarView.swift:3#struct WorkoutCalendarView`, `ios/App/WorkoutCalendarDetail.swift:143#WorkoutWeekReport`
- `role-reading-route` **fact** — 독서 보기 — `ios/App/DayfoldApp.swift:415#private func roleHeader`, `ios/App/DayfoldApp.swift:25#enum CalendarRole`, `ios/App/DayfoldApp.swift:515#private func roleCalendar`, `ios/App/ReadingCalendarView.swift:3#struct ReadingCalendarView`
- `record-index-route` **fact** — 분류 선택 — `ios/App/JournalDaySection.swift:162#enum RecordLibrary`, `ios/App/DayfoldApp.swift:769#private func libraryDetail`
- `quick-add-route` **fact** — 메뉴 선택 — `ios/App/AgendaView.swift:837#struct QuickAddMenu`, `ios/App/DayfoldApp.swift:697#private func agenda(`, `ios/App/JournalEntry.swift:3#enum JournalKind`
- `home-tools-route` **fact** — 도구 선택 — `ios/App/DayfoldApp.swift:559#private var sideActionButtons`, `ios/App/DayfoldSettings.swift:5#struct DayfoldSettings`, `ios/App/DayfoldApp.swift:248#EventSearch(events:`
