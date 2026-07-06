<#
.SYNOPSIS
    OZD -> PDF 일괄 변환 GUI (독립 실행형, exe로 컴파일 가능)

.DESCRIPTION
    여러 개의 .ozd 파일을 골라서 한 번에 PDF로 변환하는 창.
    OZ 뷰어(ozcviewer.exe)에서 확인된 키 순서를 SendKeys로 자동화한다:
        1. .ozd 파일을 뷰어로 연다
        2. Alt+F        (파일 메뉴 열기)
        3. Ctrl+A       (저장)
        4. 아래 화살표   (형식 목록에서 이동)
        5. Tab, Tab
        6. 저장 경로 붙여넣기 (Ctrl+V - 한글 경로를 SendKeys로 직접 타이핑하면
           엉뚱한 가상키코드로 변환돼 계산기/미디어 플레이어가 열리는 등 오작동하므로
           반드시 클립보드 붙여넣기를 사용한다)
        7. Tab, Tab, Tab
        8. Enter        (저장)

    매 키 입력 직전에 실제 전경(foreground) 창이 방금 띄운 뷰어 프로세스가 맞는지
    확인하고, 아니면 키를 아예 보내지 않고 중단한다 (엉뚱한 창에 키가 새어나가는
    사고 방지).
#>

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ---------------------------------------------------------------------------
# 변환 핵심 로직
# ---------------------------------------------------------------------------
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
    # 지금 전경(foreground)에 있는 창이 우리가 띄운 뷰어 프로세스인지 확인.
    # 통과하지 못하면 절대 SendKeys를 호출하지 않는다 - 엉뚱한 창(바탕화면/작업표시줄
    # 등)에 키가 새어나가 계산기/미디어 플레이어가 열리거나 NumLock이 토글되는
    # 사고를 막기 위함.
    param([Parameter(Mandatory)] [int]$ProcessId)
    $hwnd = [OzdWin32]::GetForegroundWindow()
    if ($hwnd -eq [IntPtr]::Zero) { return $false }
    $fgProcId = 0
    [OzdWin32]::GetWindowThreadProcessId($hwnd, [ref]$fgProcId) | Out-Null
    return ($fgProcId -eq $ProcessId)
}

function Send-KeysSafely {
    param(
        [Parameter(Mandatory)] $Shell,
        [Parameter(Mandatory)] [int]$ProcessId,
        [Parameter(Mandatory)] [string]$Keys
    )
    if (-not (Test-ForegroundIsProcess -ProcessId $ProcessId)) {
        throw "전경 창이 대상 뷰어가 아닙니다 - 키 입력을 보내지 않고 중단합니다."
    }
    $Shell.SendKeys($Keys)
}

function Write-OzdLog {
    param([string]$Message, [string]$LogFile)
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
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
        [scriptblock]$OnStatus   # 진행상황 콜백 (GUI 갱신용)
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
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "%f"
        Start-Sleep -Milliseconds 500

        # 2) 저장 (Ctrl+A)
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "^a"
        Start-Sleep -Milliseconds $DelayMs

        # 3) 형식 목록에서 아래 화살표
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "{DOWN}"
        Start-Sleep -Milliseconds 300

        # 4) Tab x2 -> 파일 경로 입력 칸으로 이동
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "{TAB}{TAB}"
        Start-Sleep -Milliseconds 300

        # 5) 저장할 전체 경로 붙여넣기 (한글 경로를 SendKeys로 직접 타이핑하면
        #    가상키코드로 잘못 변환되어 계산기/미디어 플레이어 실행, NumLock 토글
        #    같은 사고가 난다. 그래서 클립보드에 넣고 Ctrl+V로 붙여넣는다)
        Set-Clipboard -Value $PdfPath
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "^v"
        Start-Sleep -Milliseconds 500

        # 6) Tab x3 -> 저장 버튼으로 이동
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "{TAB}{TAB}{TAB}"
        Start-Sleep -Milliseconds 300

        # 7) 저장 실행
        Send-KeysSafely -Shell $shell -ProcessId $proc.Id -Keys "{ENTER}"

        # 8) 파일 생성 대기 (동일 파일명 덮어쓰기 확인창 대비 Enter 반복.
        #    단, 매번 전경 창 확인 후에만 Enter를 보낸다)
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
# 창 구성
# ---------------------------------------------------------------------------
$form                    = New-Object System.Windows.Forms.Form
$form.Text               = "OZD → PDF 일괄 변환"
$form.Size               = New-Object System.Drawing.Size(640, 560)
$form.StartPosition      = "CenterScreen"
$form.MinimumSize        = New-Object System.Drawing.Size(500, 400)

$lblFiles = New-Object System.Windows.Forms.Label
$lblFiles.Text = "변환할 OZD 파일 목록"
$lblFiles.Location = New-Object System.Drawing.Point(10, 10)
$lblFiles.AutoSize = $true
$form.Controls.Add($lblFiles)

$listBox = New-Object System.Windows.Forms.CheckedListBox
$listBox.Location = New-Object System.Drawing.Point(10, 32)
$listBox.Size = New-Object System.Drawing.Size(600, 260)
$listBox.Anchor = "Top,Bottom,Left,Right"
$listBox.CheckOnClick = $true
$form.Controls.Add($listBox)

$btnAddFiles = New-Object System.Windows.Forms.Button
$btnAddFiles.Text = "파일 추가..."
$btnAddFiles.Location = New-Object System.Drawing.Point(10, 300)
$btnAddFiles.Size = New-Object System.Drawing.Size(100, 28)
$btnAddFiles.Anchor = "Bottom,Left"
$form.Controls.Add($btnAddFiles)

$btnAddFolder = New-Object System.Windows.Forms.Button
$btnAddFolder.Text = "폴더 추가..."
$btnAddFolder.Location = New-Object System.Drawing.Point(118, 300)
$btnAddFolder.Size = New-Object System.Drawing.Size(100, 28)
$btnAddFolder.Anchor = "Bottom,Left"
$form.Controls.Add($btnAddFolder)

$btnSelectAll = New-Object System.Windows.Forms.Button
$btnSelectAll.Text = "전체 선택"
$btnSelectAll.Location = New-Object System.Drawing.Point(226, 300)
$btnSelectAll.Size = New-Object System.Drawing.Size(80, 28)
$btnSelectAll.Anchor = "Bottom,Left"
$form.Controls.Add($btnSelectAll)

$btnRemove = New-Object System.Windows.Forms.Button
$btnRemove.Text = "선택 제거"
$btnRemove.Location = New-Object System.Drawing.Point(310, 300)
$btnRemove.Size = New-Object System.Drawing.Size(80, 28)
$btnRemove.Anchor = "Bottom,Left"
$form.Controls.Add($btnRemove)

$btnClear = New-Object System.Windows.Forms.Button
$btnClear.Text = "목록 비우기"
$btnClear.Location = New-Object System.Drawing.Point(394, 300)
$btnClear.Size = New-Object System.Drawing.Size(90, 28)
$btnClear.Anchor = "Bottom,Left"
$form.Controls.Add($btnClear)

$lblOut = New-Object System.Windows.Forms.Label
$lblOut.Text = "출력 폴더"
$lblOut.Location = New-Object System.Drawing.Point(10, 340)
$lblOut.AutoSize = $true
$lblOut.Anchor = "Bottom,Left"
$form.Controls.Add($lblOut)

$txtOut = New-Object System.Windows.Forms.TextBox
$txtOut.Location = New-Object System.Drawing.Point(10, 360)
$txtOut.Size = New-Object System.Drawing.Size(500, 24)
$txtOut.Anchor = "Bottom,Left,Right"
$form.Controls.Add($txtOut)

$btnBrowseOut = New-Object System.Windows.Forms.Button
$btnBrowseOut.Text = "찾아보기..."
$btnBrowseOut.Location = New-Object System.Drawing.Point(516, 358)
$btnBrowseOut.Size = New-Object System.Drawing.Size(94, 26)
$btnBrowseOut.Anchor = "Bottom,Right"
$form.Controls.Add($btnBrowseOut)

$lblDelay = New-Object System.Windows.Forms.Label
$lblDelay.Text = "지연시간(ms)"
$lblDelay.Location = New-Object System.Drawing.Point(10, 396)
$lblDelay.AutoSize = $true
$lblDelay.Anchor = "Bottom,Left"
$form.Controls.Add($lblDelay)

$numDelay = New-Object System.Windows.Forms.NumericUpDown
$numDelay.Location = New-Object System.Drawing.Point(100, 393)
$numDelay.Size = New-Object System.Drawing.Size(80, 24)
$numDelay.Minimum = 300
$numDelay.Maximum = 10000
$numDelay.Increment = 100
$numDelay.Value = 1200
$numDelay.Anchor = "Bottom,Left"
$form.Controls.Add($numDelay)

$btnStart = New-Object System.Windows.Forms.Button
$btnStart.Text = "변환 시작"
$btnStart.Location = New-Object System.Drawing.Point(516, 392)
$btnStart.Size = New-Object System.Drawing.Size(94, 30)
$btnStart.Anchor = "Bottom,Right"
$btnStart.Font = New-Object System.Drawing.Font($btnStart.Font, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($btnStart)

$progress = New-Object System.Windows.Forms.ProgressBar
$progress.Location = New-Object System.Drawing.Point(10, 430)
$progress.Size = New-Object System.Drawing.Size(600, 20)
$progress.Anchor = "Bottom,Left,Right"
$form.Controls.Add($progress)

$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Location = New-Object System.Drawing.Point(10, 456)
$txtLog.Size = New-Object System.Drawing.Size(600, 60)
$txtLog.Anchor = "Bottom,Left,Right"
$txtLog.Multiline = $true
$txtLog.ScrollBars = "Vertical"
$txtLog.ReadOnly = $true
$form.Controls.Add($txtLog)

function Append-Log([string]$msg) {
    $txtLog.AppendText("$msg`r`n")
    $txtLog.SelectionStart = $txtLog.Text.Length
    $txtLog.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}

# ---------------------------------------------------------------------------
# 이벤트
# ---------------------------------------------------------------------------
$btnAddFiles.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "OZD 파일 (*.ozd)|*.ozd|모든 파일 (*.*)|*.*"
    $dlg.Multiselect = $true
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        foreach ($f in $dlg.FileNames) {
            if (-not ($listBox.Items -contains $f)) {
                $listBox.Items.Add($f, $true) | Out-Null
            }
        }
        if (-not $txtOut.Text -and $dlg.FileNames.Count -gt 0) {
            $txtOut.Text = Join-Path (Split-Path $dlg.FileNames[0] -Parent) "pdf"
        }
    }
})

$btnAddFolder.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $found = Get-ChildItem -Path $dlg.SelectedPath -Filter *.ozd -File | Sort-Object Name
        foreach ($f in $found) {
            if (-not ($listBox.Items -contains $f.FullName)) {
                $listBox.Items.Add($f.FullName, $true) | Out-Null
            }
        }
        if (-not $txtOut.Text) {
            $txtOut.Text = Join-Path $dlg.SelectedPath "pdf"
        }
    }
})

$btnSelectAll.Add_Click({
    for ($i = 0; $i -lt $listBox.Items.Count; $i++) { $listBox.SetItemChecked($i, $true) }
})

$btnRemove.Add_Click({
    for ($i = $listBox.CheckedIndices.Count - 1; $i -ge 0; $i--) {
        $listBox.Items.RemoveAt($listBox.CheckedIndices[$i])
    }
})

$btnClear.Add_Click({ $listBox.Items.Clear() })

$btnBrowseOut.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtOut.Text = $dlg.SelectedPath
    }
})

$btnStart.Add_Click({
    if (-not (Test-Path $Script:ViewerExe)) {
        [System.Windows.Forms.MessageBox]::Show("OZ 뷰어(ozcviewer.exe)를 찾을 수 없습니다:`n$Script:ViewerExe", "오류") | Out-Null
        return
    }

    $targets = @()
    for ($i = 0; $i -lt $listBox.Items.Count; $i++) {
        if ($listBox.GetItemChecked($i)) { $targets += $listBox.Items[$i] }
    }

    if ($targets.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("변환할 파일을 선택하세요.", "알림") | Out-Null
        return
    }
    if (-not $txtOut.Text) {
        [System.Windows.Forms.MessageBox]::Show("출력 폴더를 지정하세요.", "알림") | Out-Null
        return
    }
    if (-not (Test-Path $txtOut.Text)) {
        New-Item -ItemType Directory -Path $txtOut.Text | Out-Null
    }

    $btnStart.Enabled = $false
    $progress.Maximum = $targets.Count
    $progress.Value = 0

    $logFile = Join-Path ([System.IO.Path]::GetTempPath()) "ozd-to-pdf.log"
    $success = 0; $fail = 0

    foreach ($f in $targets) {
        $pdfName = [System.IO.Path]::GetFileNameWithoutExtension($f) + ".pdf"
        $pdfPath = Join-Path $txtOut.Text $pdfName

        $ok = Convert-OzdFile -OzdPath $f -PdfPath $pdfPath -DelayMs $numDelay.Value -LogFile $logFile -OnStatus { param($m) Append-Log $m }
        if ($ok) { $success++ } else { $fail++ }

        $progress.Value++
        [System.Windows.Forms.Application]::DoEvents()
    }

    Append-Log "완료: 성공 $success / 실패 $fail (총 $($targets.Count))"
    $btnStart.Enabled = $true
    [System.Windows.Forms.MessageBox]::Show("변환 완료`n성공 $success / 실패 $fail", "완료") | Out-Null
})

[void]$form.ShowDialog()
