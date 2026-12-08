# PairCompass 작업 목록

## 다음에 (사용자가 기다릴 만한 것)
원본은 `PairCompass/PairCompassSpec.swift` 의 `roadmap` 이다 (그룹 탭 ▸ 앞으로 만들 기능). 새로 생기면 거기에 더한다.
- 프로필 사진을 넣을 때 사람이 할 일: CloudKit Production 에 사진 칸 열기, 스토어 개인정보 라벨에 사진 더하기
- 아직 로드맵에 올리지 않은 것: 커플 선물형 1회 구매 (한 명이 사면 둘 다 열림)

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
