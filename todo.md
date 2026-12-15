# PairCompass 작업 목록

## 다음에 (사용자가 기다릴 만한 것)
원본은 `PairCompass/PairCompassSpec.swift` 의 `roadmap` 이다 (그룹 탭 ▸ 앞으로 만들 기능). 새로 생기면 거기에 더한다.
- 프로필 사진을 넣을 때 사람이 할 일: CloudKit Production 에 사진 칸 열기, 스토어 개인정보 라벨에 사진 더하기
- 아직 로드맵에 올리지 않은 것: 커플 선물형 1회 구매 (한 명이 사면 둘 다 열림)

## 그룹원 이름이 뒤바뀌는 문제 (2026-12-15)
원인: 자리 하나 = 레코드 하나인데, 공유를 끄면 레코드를 지우고 15분 조용하면 빈 자리로 쳐서 새로 온 사람이 같은 자리에 앉음. 그 뒤로 둘이 한 레코드를 번갈아 덮어써 이름이 바뀜 (지난 멤버 목록도 자리 번호로 갈아 끼움)
- [x] 자리는 마지막 기록 뒤 7일 동안 그 사람 것 (SeatClaim), 공유를 끄면 위치 없는 자리 유지 레코드
- [x] 남이 잡고 있는 자리 레코드는 절대 덮어쓰지 않음 (서버 사본 확인 + ifServerRecordUnchanged), 빼앗겼으면 빈 자리로 이동
- [x] 내보낸 멤버 자리는 바로 비움
- [x] SeatClaimTests 10개
- [x] 안내 장치: 기록에 빌드 번호(appBuild)를 남겨, 같은 그룹에 예전 버전 사용자가 있으면 알림창 1회 + 그룹 탭에 업데이트 링크 보내기. 내 자리를 빼앗겨 옮기면 알림창
- [x] CloudKit Development 에 Beacon.appBuild (INT64) 추가 (cktool)
- [ ] CloudKit Console 에서 스키마를 Production 으로 배포 (appBuild) — 새 빌드 출시 전에. 안 해도 앱은 동작하지만 예전 버전 안내가 안 뜬다
- [ ] 실기기 확인: 한 명이 공유 끈 상태에서 새 사람 참가 → 이름 그대로, 다른 자리
- [ ] 업데이트 제출 (2026.50.9 이하 구 빌드는 위치 없는 레코드를 빈 자리로 봄: 구 빌드끼리는 여전히 겹칠 수 있음)

## 개발 안쪽
- [ ] 핵심 기능 체크리스트 `docs/core-features.json` 과 그 테스트 (테스트 타겟이 아직 없다)
- [ ] 사용 통계 · 크래시 진단은 꺼 둠 (개인정보처리방침이 분석 도구를 쓰지 않는다고 약속). 켜려면 방침과 스토어 라벨을 먼저 바꾼다
- [ ] `Geo` · `FacingHistory` 단위 테스트 타겟 추가 (지금 predeploy 는 빌드만 본다)

## 심사 (2026-12-02 리젝 2.1 Information Needed)
- [x] 답변 문구 작성 (APP_REVIEW_REPLY.md), APPSTORE.md 심사 메모 갱신
- [x] 화면 녹화: 시뮬레이터 + -AutoDemo (실기기 녹화는 다음에 다시 요구되면)
- [x] App Store Connect 심사 메모(Notes) 칸 갱신
- [x] CloudKit 스키마 Production 확인 (Development와 차이 0건, 배포할 것 없음)
- [x] Resolution Center 답장 + 녹화 첨부
- [x] 심사 재제출 (빌드 2026.49.1 (2) 그대로, 2026-12-02)
