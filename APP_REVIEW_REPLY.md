# App Review 답변 — Guideline 2.1 Information Needed (2026-12-02)

아래 "답변 본문"을 Resolution Center 답장과 App Review Information > Notes 에 같이 넣는다.
화면 녹화 파일은 답장에 첨부한다.

## 답변 본문

Hello App Review team, thank you for reviewing PairCompass. Here is the requested information. The same text has been added to the Notes field of App Review Information.

1. Screen recording
The attached screen recording was made on the iPhone 17 Pro Max simulator running iOS 27.2, with a debug copy of the submitted build that plays the typical flow by itself. Turning toward the arrow means physically rotating the phone, so in the recording the app turns the compass the way a finger dragging the dial would. The submitted build itself was installed and run on a physical iPhone 16 Plus. The recording starts by launching the app and shows: the welcome screen, "Try It on Your Own" (demo mode), "Ask Alex to face you", the partner turning toward me, turning toward the arrow until both sides face each other ("You're facing each other"), the Group tab, and ending the demo, which returns to the group start screen (Create a New Group, Join with a Code).
Account: the app has no account registration or login, so there is no account to delete. Leaving a group immediately deletes the user's location record from CloudKit.
User-generated content: the only user-entered content is a display name (shown next to the arrow) inside a private group of at most 4 people who joined with an 8-character code the user shared personally. There is no public feed, search, chat, or free-text messaging; the notification text is fixed by the app. A user who no longer wants contact with someone can tap "Leave Group", or tap "Make a New Code", which removes everyone else's access to the old code. Contact for reports: leeo@kakao.com (also on the support page).
Paid content: none. The app is free with no In-App Purchases, ads, or subscriptions.

2. Purpose and target audience
PairCompass is for people who are far apart from someone they love: long-distance couples, families and friends separated by study or work abroad, and people waiting for someone in military service. The app shows an arrow pointing to the direction of the other person (great-circle bearing, so it works even between Seoul and New York). When both people turn toward each other at the same time, both phones light up and vibrate softly. It gives distant people a small shared moment of "facing each other" without needing a call or chat.

3. How to review (no login or credentials needed)
Single device (recommended): launch the app and tap "Try It on Your Own" (Korean: 혼자 먼저 체험해 보기). Allow location access. A simulated partner about 1,150 km away appears. Turn the phone toward the arrow; the partner faces back for about 22 seconds every 30 seconds, and the screen shows "You're facing each other" with a soft heartbeat vibration. The Group tab shows the group screen; tap "End Demo" to finish.
Two devices: both must be signed in to iCloud. On device A, tap "Start Something New" (or "Create a New Group" on the Group tab) and share the 8-character code. On device B, tap "Enter a Code", type the code, and tap "Join". Each phone now shows an arrow to the other. Tap "Ask [name] to face you" to send a push notification that arrives even when the other app is closed. Note: directions are hidden when the two devices are within about 1.5 km of each other, so two devices in the same room will show "You're close by" instead of an arrow. The demo mode is the best way to see the full flow.

4. External services
Apple CloudKit (public database of the app's own iCloud container) stores each member's blurred location (about 500 m grid), display name, and who they are facing. Apple Push Notification service (via CloudKit subscriptions) delivers the "Face each other?" notification. Apple Core Location and Core Motion provide location and compass heading on the device. No third-party SDKs, analytics, advertising, authentication, payment, or AI services are used. There is no developer-operated server.

5. Regional differences
The app works the same in all regions. The only requirement is an iCloud account for group features. The UI is available in Korean and English.

6. Regulated industry or third-party material
Not applicable. The app does not operate in a regulated industry and contains no protected third-party content.

## 녹화 순서 (실기기, 최신 iOS)

1. 앱을 완전히 종료한 상태에서 제어 센터 > 화면 기록 시작
2. 홈 화면에서 서로나침반 아이콘을 눌러 실행 (녹화가 반드시 앱 실행으로 시작해야 함)
3. 첫 화면에서 혼자 먼저 체험해 보기 → 위치 권한 허용
4. 폰을 들고 화살표 쪽으로 천천히 돌아서기 → "지금 서로 마주보고 있어요" 화면이 나올 때까지 기다리기 (최대 30초)
5. 마주보자고 하기 버튼 한 번 누르기 (알림 권한 뜨면 허용)
6. 그룹 탭 → 이름 칸 보여 주기 → 체험 끝내기
7. 그룹 탭에서 새 그룹 만들기 → 코드와 공유 버튼, 코드 새로 만들기, 그룹 나가기 → 나가기 확인까지 보여 주기
8. 녹화 종료. 영어 심사자를 위해 기기 언어를 영어로 바꾸고 찍으면 더 좋음
