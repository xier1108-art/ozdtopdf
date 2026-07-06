<#
.SYNOPSIS
    OZD 파일 -> PDF 변환 핵심 로직 (SendKeys 자동화)

.DESCRIPTION
    OZ 뷰어(ozcviewer.exe)에서 확인된 키 입력 순서 (사용자 지정):
        1. .ozd 파일을 뷰어로 연다
        2. Alt+F        (파일 메뉴 열기)
        3. Ctrl+A       (저장)
        4. 아래 화살표   (형식 목록에서 이동)
        5. Tab, Tab
        6. 저장할 전체 경로(파일명 포함) 입력
        7. Tab, Tab, Tab
        8. Enter         (저장)

    -Step 옵션을 주면 각 단계마다 멈춰서 콘솔에서 Enter를 눌러야 다음 키를 보낸다.
    화면에 어떤 대화상자가 떠 있는지 직접 확인하면서 진행할 수 있어서,
    어느 단계에서 어긋나는지 눈으로 잡을 때 사용한다.

    이 파일은 GUI(Ozd-To-Pdf-Gui.ps1)에서 dot-source 해서 사용하거나,
    단독으로 -InputFolder 옵션을 줘서 폴더 전체를 일괄 변환할 때 사용합니다.
#>

param(
    [string[]]$Files,
    [string]$InputFolder,
    [string]$OutputFolder,
    [switch]$TestOne,
    [switch]$Step,
    [int]$DelayMs = 1200
)

$Script:ViewerExe = "C:\Program Files (x86)\LEF\ozviewer\ozcviewer.exe"

Add-Type @"
using System;
using System.Runtime.InteropServices;
public class OzdWin32 {
    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
}
"@

function Test-ForegroundIsProcess {
    # 지금 실제로 전경(foreground)에 있는 창이 우리가 띄운 뷰어 프로세스인지 확인.
    # 이 확인을 통과하지 못하면 절대 SendKeys를 호출하지 않는다 -
    # 엉뚱한 창(바탕화면/작업표시줄 등)에 키가 새어나가 계산기/미디어 플레이어가
    # 열리거나 NumLock이 토글되는 사고를 막기 위함.
    param([Parameter(Mandatory)] [int]$ProcessId)
    $hwnd = [OzdWin32]::GetForegroundWindow()
    if ($hwnd -eq [IntPtr]::Zero) { return $false }
    $fgProcId = 0
    [OzdWin32]::GetWindowThreadProcessId($hwnd, [ref]$fgProcId) | Out-Null
    return ($fgProcId -eq $ProcessId)
}

function Send-KeysSafely {
    # 전경 창이 대상 프로세스가 맞는지 재확인한 뒤에만 SendKeys를 보낸다.
    # -Step 모드에서는 콘솔에 설명을 띄우고 Enter를 누를 때까지 기다린 다음,
    # 뷰어 창을 다시 활성화하고 나서 키를 보낸다 (Enter를 누르는 순간 콘솔 창이
    # 전경이 되므로, 그 상태 그대로 SendKeys를 보내면 콘솔로 키가 들어간다).
    param(
        [Parameter(Mandatory)] $Shell,
        [Parameter(Mandatory)] [int]$ProcessId,
        [Parameter(Mandatory)] [string]$Keys,
        [string]$Description = "",
        [switch]$Step
    )

    if ($Step) {
        Write-Host ""
        Write-Host ">> 다음 동작: $Description" -ForegroundColor Yellow
        Write-Host "   보낼 키: $Keys" -ForegroundColor DarkGray
        Write-Host "   화면 상태를 확인한 뒤 Enter를 누르면 진행합니다. (중단하려면 Ctrl+C)"
        Read-Host | Out-Null

        $reactivated = $false
        for ($i = 0; $i -lt 10; $i++) {
            if ($Shell.AppActivate($ProcessId) -and (Test-ForegroundIsProcess -ProcessId $ProcessId)) {
                $reactivated = $true
                break
            }
            Start-Sleep -Milliseconds 300
        }
        if (-not $reactivated) {
            throw "뷰어 창을 다시 활성화하지 못했습니다 - 키 입력을 보내지 않고 중단합니다."
        }
    }

    if (-not (Test-ForegroundIsProcess -ProcessId $ProcessId)) {
        throw "전경 창이 대상 뷰어가 아닙니다 - 키 입력을 보내지 않고 중단합니다."
    }
    $Shell.SendKeys($Keys)
}

function Write-OzdLog {
    param([string]$Message, [string]$LogFile)
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
    Write-Host $line
    if ($LogFile) { Add-Content -Path $LogFile -Value $line }
}

function Wait-OzdViewerWindow {
    param([int]$TimeoutSec = 15)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $proc = Get-Process -Name "ozcviewer" -ErrorAction SilentlyContinue |
                Where-Object { $_.MainWindowHandle -ne 0 } |
                Select-Object -First 1
        if ($proc) { return $proc }
        Start-Sleep -Milliseconds 300
    }
    return $null
}

function Close-OzdViewer {
    Get-Process -Name "ozcviewer" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
}

function Convert-OzdFile {
    param(
        [Parameter(Mandatory)] [string]$OzdPath,
        [Parameter(Mandatory)] [string]$PdfPath,
        [int]$DelayMs = 1200,
        [string]$LogFile,
        [scriptblock]$OnStatus,   # 진행상황 콜백 (GUI 갱신용)
        [switch]$Step
    )

    $shell = New-Object -ComObject WScript.Shell

    function Status([string]$msg) {
        Write-OzdLog -Message $msg -LogFile $LogFile
        if ($OnStatus) { & $OnStatus $msg }
    }

    Close-OzdViewer

    if (Test-Path $PdfPath) { Remove-Item $PdfPath -Force -ErrorAction SilentlyContinue }

    Status "열기: $(Split-Path $OzdPath -Leaf)"
    Start-Process -FilePath $Script:ViewerExe -ArgumentList "`"$OzdPath`""

    $proc = Wait-OzdViewerWindow -TimeoutSec 15
    if (-not $proc) {
        Status "  실패: 뷰어 창이 열리지 않음"
        return $false
    }

    Start-Sleep -Milliseconds $DelayMs   # 문서 렌더링 대기

    $activated = $false
    for ($i = 0; $i -lt 10; $i++) {
        if ($shell.AppActivate($proc.Id) -and (Test-ForegroundIsProcess -ProcessId $proc.Id)) {
            $activated = $true
            break
        }
        Start-Sleep -Milliseconds 300
    }
    if (-not $activated) {
        Status "  실패: 뷰어 창을 활성화하지 못함 (키 입력 없이 중단)"
        Close-OzdViewer
        return $false
    }

    try {
        # 1) 파일 메뉴 열기
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "%f" -Step:$Step `
            -Description "Alt+F (파일 메뉴 열기) - 파일 메뉴가 펼쳐져야 함"
        Start-Sleep -Milliseconds 500

        # 2) 저장 (Ctrl+A)
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "^a" -Step:$Step `
            -Description "Ctrl+A (저장) - 저장 관련 대화상자가 떠야 함"
        Start-Sleep -Milliseconds $DelayMs

        # 3) 형식 목록에서 아래 화살표
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "{DOWN}" -Step:$Step `
            -Description "아래 화살표 (형식 목록에서 이동)"
        Start-Sleep -Milliseconds 300

        # 4) Tab x2 -> 파일 경로 입력 칸으로 이동
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "{TAB}{TAB}" -Step:$Step `
            -Description "Tab x2 (파일 경로 입력 칸으로 이동)"
        Start-Sleep -Milliseconds 300

        # 5) 저장할 전체 경로 입력
        #    한글이 섞인 경로를 SendKeys로 직접 타이핑하면 가상키코드로 잘못 변환되어
        #    계산기/미디어 플레이어 실행, NumLock 토글 같은 사고가 난다.
        #    그래서 클립보드에 넣고 Ctrl+V로 붙여넣는다.
        Set-Clipboard -Value $PdfPath
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "^v" -Step:$Step `
            -Description "Ctrl+V (경로 붙여넣기): $PdfPath"
        Start-Sleep -Milliseconds 500

        # 6) Tab x3 -> 저장 버튼으로 이동
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "{TAB}{TAB}{TAB}" -Step:$Step `
            -Description "Tab x3 (저장 버튼으로 이동)"
        Start-Sleep -Milliseconds 300

        # 7) 저장 실행
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "{ENTER}" -Step:$Step `
            -Description "Enter (저장 실행)"

        # 8) 파일 생성 대기 (동일 파일명 덮어쓰기 확인창 대비 Enter 반복.
        #    단, 매번 전경 창 확인 후에만 Enter를 보낸다. Step 모드에서는 자동으로
        #    Enter를 누르지 않고 사용자가 직접 확인하게 둔다)
        if (-not $Step) {
            $deadline = (Get-Date).AddSeconds(20)
            while ((Get-Date) -lt $deadline) {
                if (Test-Path $PdfPath) {
                    Start-Sleep -Milliseconds 500
                    break
                }
                if (Test-ForegroundIsProcess -ProcessId $proc.Id) {
                    $shell.SendKeys("{ENTER}")
                }
                Start-Sleep -Milliseconds 500
            }
        } else {
            Write-Host ""
            Write-Host "Step 모드: 파일이 저장됐는지 직접 확인하세요: $PdfPath" -ForegroundColor Yellow
            Read-Host "확인했으면 Enter" | Out-Null
        }
    } catch {
        Status "  실패: $($_.Exception.Message)"
        Close-OzdViewer
        return $false
    }

    Close-OzdViewer

    if (Test-Path $PdfPath) {
        Status "  완료: $(Split-Path $PdfPath -Leaf)"
        return $true
    } else {
        Status "  실패: PDF가 생성되지 않음"
        return $false
    }
}

# ---------------------------------------------------------------------------
# 단독 실행 (커맨드라인에서 폴더 일괄 변환)
# ---------------------------------------------------------------------------
if ($MyInvocation.InvocationName -ne '.') {

    if ($Files) {
        $targets = $Files | ForEach-Object { Get-Item $_ }
    } elseif ($InputFolder) {
        $targets = Get-ChildItem -Path $InputFolder -Filter *.ozd -File | Sort-Object Name
    } else {
        Write-Error "-Files 또는 -InputFolder 중 하나를 지정하세요."
        exit 1
    }

    if ($TestOne) { $targets = $targets | Select-Object -First 1 }

    if (-not $targets) {
        Write-Host "변환할 .ozd 파일이 없습니다."
        exit 0
    }

    if (-not $OutputFolder) {
        $base = if ($InputFolder) { $InputFolder } else { Split-Path $targets[0].FullName -Parent }
        $OutputFolder = Join-Path $base "pdf"
    }
    if (-not (Test-Path $OutputFolder)) { New-Item -ItemType Directory -Path $OutputFolder | Out-Null }

    $LogFile = Join-Path $PSScriptRoot "ozd-to-pdf.log"
    Write-OzdLog -Message "대상 파일 수: $($targets.Count)" -LogFile $LogFile
    Write-OzdLog -Message "출력 폴더: $OutputFolder" -LogFile $LogFile

    $success = 0; $fail = 0
    foreach ($f in $targets) {
        $pdfName = [System.IO.Path]::GetFileNameWithoutExtension($f.Name) + ".pdf"
        $pdfPath = Join-Path $OutputFolder $pdfName
        $ok = Convert-OzdFile -OzdPath $f.FullName -PdfPath $pdfPath -DelayMs $DelayMs -LogFile $LogFile -Step:$Step
        if ($ok) { $success++ } else { $fail++ }
    }

    Write-OzdLog -Message "완료: 성공 $success / 실패 $fail (총 $($targets.Count))" -LogFile $LogFile
}
