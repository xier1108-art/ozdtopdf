# OZD to PDF 변환기

OZD(온나라/K-에듀파인 등에서 쓰이는 LEF OZ 뷰어 전용 암호화 문서 포맷) 파일을 PDF로
일괄 변환하는 Windows용 프로그램입니다.

OZD는 전용 뷰어(`ozcviewer.exe`, LEF OZ Viewer)로만 열리는 포맷이라 내용을 직접
파싱해서 PDF로 만들 수 없습니다. 대신 실제 뷰어 프로그램을 띄우고, 뷰어의 저장
기능을 SendKeys로 자동화해서 PDF를 생성합니다.

## 요구 사항

- Windows
- LEF OZ 뷰어(`ozcviewer.exe`)가 `C:\Program Files (x86)\LEF\ozviewer\ozcviewer.exe`
  경로에 설치되어 있어야 합니다. (설치 경로가 다르면 스크립트 상단의
  `$Script:ViewerExe` 값을 수정하세요.)

## 사용 방법

### GUI (권장)

`OzdToPdf.exe`를 더블클릭해서 실행합니다.

1. "파일 추가" 또는 "폴더 추가"로 변환할 .ozd 파일을 목록에 올립니다.
   ("폴더 추가"는 폴더 안의 .ozd 파일을 전부 자동으로 목록에 추가합니다.)
2. 체크박스로 변환할 파일을 선택합니다.
3. 출력 폴더를 지정합니다.
4. "변환 시작"을 누르면 순서대로 하나씩 자동 변환됩니다.

변환이 진행되는 동안에는 마우스/키보드를 건드리지 마세요. 뷰어 창에 자동으로
키 입력을 보내는 방식이라, 다른 작업을 하면 키 입력이 엉뚱한 곳으로 들어갈 수
있습니다.

### 커맨드라인 / 디버깅용

```powershell
# 폴더 안 파일 전체 변환
powershell -ExecutionPolicy Bypass -File Convert-Ozd.ps1 -InputFolder "C:\경로\ozd폴더"

# 파일 1개만 테스트
powershell -ExecutionPolicy Bypass -File Convert-Ozd.ps1 -InputFolder "C:\경로\ozd폴더" -TestOne

# 한 단계씩 멈춰서 화면을 확인하며 진행 (문제 진단용)
powershell -ExecutionPolicy Bypass -File Convert-Ozd.ps1 -InputFolder "C:\경로\ozd폴더" -TestOne -Step
```

## 동작 방식

1. `.ozd` 파일을 뷰어로 연다
2. `Alt+F` (파일 메뉴 열기)
3. `Ctrl+A` (저장)
4. 아래 화살표 (형식 목록에서 이동)
5. `Tab` × 2
6. 저장할 전체 경로를 클립보드에 넣고 `Ctrl+V`로 붙여넣기
   (한글이 섞인 경로를 SendKeys로 직접 타이핑하면 가상키코드로 잘못 변환되어
   계산기/미디어 플레이어가 열리는 등 오작동하므로, 반드시 클립보드 붙여넣기를
   사용합니다.)
7. `Tab` × 3
8. `Enter` (저장)

매 키 입력 직전에 실제 전경(foreground) 창이 방금 띄운 뷰어 프로세스가 맞는지
확인하고, 아니면 키를 아예 보내지 않고 중단합니다. (엉뚱한 창에 키 입력이
새어나가는 사고 방지)

## 빌드 (exe 다시 만들기)

```powershell
Install-Module ps2exe -Scope CurrentUser
Import-Module ps2exe
ps2exe -inputFile OzdToPdfGui.ps1 -outputFile OzdToPdf.exe -noConsole -title "OZD to PDF 변환기"
```
