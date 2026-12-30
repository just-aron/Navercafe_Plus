# NaverCafe Tweaks

네이버 카페 iOS 앱(`com.nhncorp.navercafe`)용 통합 트윅입니다.
4개 모듈을 하나의 `NaverCafeTweaks.dylib`로 합쳐 빌드하고, `xz` 압축 방식의 `.deb` 패키지(Rootless / Rootful)도 함께 생성합니다.

## 포함된 기능

| 모듈 | 버전 | 설명 |
|------|------|------|
| `CafeTweakSettings` | `0.2.0` | 메인 탭바의 **카페홈** 탭을 0.7초 길게 누르면 트윅 설정 화면을 엽니다. (탭바 구성 편집 화면 포함) |
| `CafeNoAds` | `0.9.0` | 배너, 목록 사이 광고, 빈 공간, 카페홈 프로모션 배너 및 글 화면 웹뷰 광고를 숨기고 접습니다. |
| `CafeLinkExternal` | `0.2.0` | 외부 링크(`*.naver.com` 제외)를 앱 내 웹뷰 대신 기본 브라우저로 엽니다. |
| `CafeTabBar` | `0.1.0` | 하단 탭을 숨기거나 순서를 바꿉니다. **카페홈**(원본 0번 탭)은 항상 첫 번째 자리에 고정되며 숨길 수 없습니다. |

## 빌드 결과물

- `NaverCafeTweaks.dylib` — 사이드로딩 주입용 단일 통합 dylib
- `NaverCafeTweaks_1.0.0_iphoneos-arm64.deb` — Rootless 탈옥용 (`xz` 압축, `/var/jb/Library/MobileSubstrate/DynamicLibraries/`)
- `NaverCafeTweaks_1.0.0_iphoneos-arm.deb` — Rootful 탈옥용 (`xz` 압축, `/Library/MobileSubstrate/DynamicLibraries/`)

## GitHub Actions로 빌드하기

1. 이 폴더의 내용을 GitHub 저장소에 푸시합니다.
2. **자동 빌드**: `main` 브랜치에 push하거나 PR을 올리면 `.github/workflows/build.yml`이 실행됩니다.
3. **수동 빌드**: GitHub 저장소 **Actions** → **Build NaverCafe Tweaks** → **Run workflow**에서 실행할 수 있습니다. (`diag` 옵션으로 `CafeNoAds` 진단 빌드 가능)
4. 빌드가 끝나면 **Artifacts**에서 `NaverCafeTweaks`(`NaverCafeTweaks.dylib` + `.deb` 2개)를 다운로드합니다.
5. `v1.0.0` 같은 태그를 푸시하면 GitHub **Releases**에 파일이 자동 첨부됩니다.

## 설치 및 주입 방법

- **사이드로딩(IPA 주입)**: Sideloadly / ESign / Feather / Azule 등으로 복호화된 IPA에 `NaverCafeTweaks.dylib` 1개만 주입합니다.
- **탈옥 기기**: 기기 환경에 맞는 `.deb` 파일(`iphoneos-arm64` Rootless 또는 `iphoneos-arm` Rootful)을 Sileo / Zebra 등으로 설치합니다.

## 사용 방법

- 앱 하단 가장 왼쪽 **카페홈** 탭을 약 `0.7초` 길게 누르면 **트윅 설정** 화면이 열립니다.
- 기능 스위치를 바꾼 뒤에는 **앱 종료** 후 직접 다시 실행해야 적용됩니다.
- **탭바 → 탭바 구성 편집**에서 각 탭의 표시 여부(스위치)와 순서(오른쪽 손잡이 드래그)를 바꿀 수 있으며, 변경 사항은 **즉시 반영**됩니다. **카페홈** 탭은 항상 첫 번째 자리에 고정됩니다.
