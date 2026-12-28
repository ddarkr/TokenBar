<p align="center"><img src="docs/screenshots/icon.png" width="92" alt=""></p>
<h1 align="center">TokenBar</h1>
<p align="center">
  <strong>macOS 메뉴 막대에서 AI 코딩 도구의 사용량을 확인하는 오픈 소스 앱입니다.</strong><br>
  <sub>macOS 14 이상 &nbsp;·&nbsp; Apple Silicon &nbsp;·&nbsp; MIT</sub>
</p>
<p align="center"><a href="README.md">English</a> · <b>한국어</b> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <img src="docs/screenshots/dashboard.png" width="100%" alt="30일간의 예시 데이터로 본 9개 모델의 예상 비용, 모델별 일일 토큰 사용량과 3D 활동 그래프">
</p>

TokenBar는 **Claude Code**, **Codex**, **Cursor**, **OpenCode**, **Gemini CLI** 같은 도구가 Mac에 저장한 세션 로그를 읽습니다. 메뉴 막대에는 오늘 사용한 토큰 수, 예상 비용, 분당 토큰 수, 남은 구독 한도 중 원하는 항목을 표시할 수 있습니다. 분당 토큰 수가 늘면 미터 아이콘의 막대도 올라갑니다.

## 대시보드

메뉴 막대에서 TokenBar 아이콘을 클릭하면 모든 도구의 사용량을 한눈에 볼 수 있습니다. 특정 도구만 보려면 오른쪽 위의 **All clients**에서 해당 도구를 선택하세요.

- **사용량** — 추세선, 누적 막대그래프, 히트맵, 3D 활동 그래프 중에서 고르세요. **Bars**에서는 최근 7일·14일·30일 동안의 토큰 수와 예상 비용을 모델별 또는 에이전트별로 비교할 수 있습니다. 막대에 마우스를 올리면 그날 사용량이 많은 항목이 표시되고, 클릭하면 전체 내역이 열립니다.
- **구독 한도** — 한도가 언제 초기화되는지 확인하세요. 지원하는 구독 상품에서는 지금과 이전 세션의 한도 소진 속도를 비교할 수 있습니다.
- **비용** — 예상 비용이 큰 순서로 모델과 에이전트를 살펴보고, 입력·출력·캐시에 쓰인 토큰 수를 확인하세요.

<details>
<summary><strong>스크린샷 보기</strong> · 개요, 구독 한도, 시간대별 사용량, 에이전트, 설정</summary>

<p align="center"><sub>모든 스크린샷은 예시 데이터로 촬영했습니다.</sub></p>
<table>
  <tr>
    <td align="center" width="50%"><b>개요</b><br>오늘의 사용량과 한도에 가장 가까운 도구<br><br><img src="docs/screenshots/overview.png" width="340" alt="토큰 사용량 추이와 도구별 남은 한도"></td>
    <td align="center" width="50%"><b>구독 한도</b><br>세션별·주간 한도 초기화 시점<br><br><img src="docs/screenshots/quota.png" width="340" alt="시간에 따른 Claude Code 세션의 잔여 한도 변화"></td>
  </tr>
  <tr>
    <td align="center"><b>시간대별 사용량</b><br>시간대별 토큰 수와 예상 비용<br><br><img src="docs/screenshots/hourly.png" width="340" alt="한 시간 단위로 나눈 토큰 사용량과 비용"></td>
    <td align="center"><b>에이전트</b><br>에이전트별 메시지 수, 토큰 수, 예상 비용<br><br><img src="docs/screenshots/agents.png" width="340" alt="예상 비용순으로 정렬한 에이전트 목록"></td>
  </tr>
  <tr><td colspan="2" align="center"><b>설정</b><br>메뉴 막대에 표시할 항목과 아이콘, 애니메이션 속도 선택<br><br><img src="docs/screenshots/settings.png" width="760" alt="미터 아이콘을 선택한 메뉴 막대 설정 화면"></td></tr>
</table>
</details>

대시보드에서 <kbd>⌘</kbd> + <kbd>1</kbd>을 누르면 전체 도구를, <kbd>⌘</kbd> + <kbd>2</kbd>~<kbd>9</kbd>를 누르면 개별 도구를 볼 수 있습니다. 개요 화면에서는 <kbd>⌘</kbd> + <kbd>G</kbd>를 누를 때마다 그래프가 바뀝니다.

## 설치 및 업데이트

**처음 설치할 때:** [최신 릴리스](https://github.com/ddarkr/TokenBar/releases/latest)에서 DMG를 내려받으세요. 실행 중인 구버전을 종료한 뒤 DMG를 열고 `TokenBar.app`을 응용 프로그램 폴더로 드래그하세요. 2.5.0 이전 버전은 한 번 직접 업데이트해야 합니다. 임시 서명(ad-hoc) 버전은 Apple 공증을 받지 않아 Gatekeeper가 처음 실행을 차단할 수 있습니다. 다운로드 출처를 신뢰할 수 있을 때만 **시스템 설정 → 개인정보 보호 및 보안 → 그래도 열기**를 선택하세요.

**업데이트:** 기본적으로 Sparkle이 매일 GitHub Releases에서 새 정식 버전을 확인하고 내려받아 TokenBar를 종료할 때 설치합니다. **설정 → 정보**에서 자동 설치나 자동 확인을 끄거나 바로 업데이트를 확인할 수 있습니다. 기존 설정과 Mac에 저장된 사용 기록은 그대로 유지됩니다.

**소스에서 직접 빌드:** Xcode 27과 Rust를 설치한 뒤 저장소 최상위 디렉터리에서 다음 명령을 실행하세요.

```sh
make bundle
```

TokenBar를 종료한 뒤 `dist/TokenBar.app`을 응용 프로그램 폴더에 복사하세요. [업데이트 피드와 공개 키](docs/knowledge/release.md#sparkle-setup)를 지정하지 않고 빌드한 앱은 직접 업데이트해야 합니다.

## 데이터 저장 및 네트워크 사용

TokenBar는 Mac에서 로그를 분석하고 사용 기록을 저장합니다. 모델별 가격 정보를 업데이트할 때는 인터넷에 연결할 수 있습니다. 실시간 구독 한도는 이미 로그인한 계정으로 해당 서비스에 조회합니다. 예상 비용은 실제 청구 금액과 다를 수 있습니다.

## 라이선스 및 크레딧

[MIT 라이선스](LICENSE) · [기여 가이드](CONTRIBUTING.md) · [개발자 문서](docs/knowledge/README.md)

TokenBar의 기반은 Nanako가 handlecusion의 tokcat을 포크한 뒤 macOS 네이티브 앱으로 다시 작성한 버전입니다. Rust 엔진은 Junho Yeo의 tokscale과 이를 포크한 Nanako의 tokscale-core를 바탕으로 합니다. 메뉴 막대의 고양이 애니메이션은 Takuto Nakamura의 RunCat을, 구독 한도 소진 예측은 Peter Steinberger의 CodexBar를 참고했습니다.
