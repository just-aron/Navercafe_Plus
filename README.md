# NaverCafe Tweaks

네이버 카페 iOS 앱(`com.nhncorp.navercafe`)용 독립 dylib 트윅 모음입니다.
Substrate/Theos 없이 순수 Objective-C 런타임만 사용하며, GitHub Actions(`macos-latest`)에서 바로 `.dylib`로 빌드할 수 있습니다.

## 포함된 트윅

| 파일 | 버전 | 설명 |
|------|------|------|
| `CafeTweakSettings.dylib` | `0.2.0` | 메인 탭바의 **카페홈** 탭을 0.7초 길게 누르면 트윅 설정 화면을 엽니다. (탭바 구성 편집 화면 포함) |
| `CafeNoAds.dylib` | `0.9.0` | 배너, 목록 사이 광고, 빈 공간, 카페홈 프로모션 배너 및 글 화면 웹뷰 광고를 숨기고 접습니다. |
| `CafeLinkExternal.dylib` | `0.2.0` | 외부 링크(`*.naver.com` 제외)를 앱 내 웹뷰 대신 기본 브라우저로 엽니다. |
| `CafeTabBar.dylib` | `0.1.0` | 하단 탭을 숨기거나 순서를 바꿉니다. **카페홈**(원본 0번 탭)은 항상 첫 번째 자리에 고정되며 숨길 수 없습니다. |

## GitHub Actions로 빌드하기

1. 이 폴더의 내용을 GitHub 저장소에 푸시합니다.
2. **자동 빌드**: `main` 브랜치에 push하거나 PR을 올리면 `.github/workflows/build.yml`이 실행됩니다.
3. **수동 빌드**: GitHub 저장소 **Actions** → **Build NaverCafe Tweaks** → **Run workflow**에서 실행할 수 있습니다. (`diag` 옵션으로 `CafeNoAds` 진단 빌드 가능)
4. 빌드가 끝나면 **Artifacts**에서 `NaverCafeTweaks`(`.dylib` 4개 + `NaverCafeTweaks.zip`)를 다운로드합니다.
5. `v1.0.0` 같은 태그를 푸시하면 GitHub **Releases**에 파일이 자동 첨부됩니다.

## IPA 주입 방법

복호화된 네이버 카페 IPA(`com.nhncorp.navercafe-26.1214.0-decrypted.ipa` 등)에 빌드된 4개의 `.dylib` 파일을 주입합니다.

- **Sideloadly**: Advanced Options → Inject dylibs/frameworks에서 4개 `.dylib` 추가
- **ESign / Feather / Azule**: 앱 서명/패치 시 4개 `.dylib` 주입

## 사용 방법

- 앱 하단 가장 왼쪽 **카페홈** 탭을 약 `0.7초` 길게 누르면 **트윅 설정** 화면이 열립니다.
- 기능 스위치를 바꾼 뒤에는 **앱 종료** 후 직접 다시 실행해야 적용됩니다.
- **탭바 → 탭바 구성 편집**에서 각 탭의 표시 여부(스위치)와 순서(오른쪽 손잡이 드래그)를 바꿀 수 있으며, 변경 사항은 **즉시 반영**됩니다. **카페홈** 탭은 항상 첫 번째 자리에 고정됩니다.
