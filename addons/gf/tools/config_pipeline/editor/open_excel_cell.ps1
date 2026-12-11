param([string]$Workbook, [string]$Sheet, [string]$Cell)
$ErrorActionPreference = 'Stop'
$item = Get-Item -LiteralPath $Workbook
if ($item.Extension -ine '.xlsx' -or $Cell -notmatch '^[A-Za-z]{1,3}[1-9][0-9]{0,6}$') { exit 2 }
try {
    $excel = New-Object -ComObject Excel.Application
} catch {
    Start-Process -FilePath $item.FullName
    exit 0
}
try {
    $excel.AutomationSecurity = 3
    $book = $excel.Workbooks.Open($item.FullName, 0, $true)
    $tab = $book.Worksheets.Item($Sheet)
    $excel.Visible = $true
    $excel.Goto($tab.Range($Cell), $true)
} catch {
    $excel.Quit()
    exit 1
}
