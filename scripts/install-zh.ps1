$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$logPath = 'C:\Windows\Temp\zh-install.log'
$donePath = 'C:\Windows\Temp\zh-install.done'
$errorPath = 'C:\Windows\Temp\zh-install.error'

Remove-Item -LiteralPath $donePath,$errorPath -Force -ErrorAction SilentlyContinue
Start-Transcript -Path $logPath -Force | Out-Null

try {
    Write-Host 'Installing zh-CN language features...'
    Install-Language -Language zh-CN -CopyToSettings -ErrorAction Stop

    Write-Host 'Setting system and user language...'
    Set-SystemPreferredUILanguage -Language zh-CN
    Set-WinUILanguageOverride -Language zh-CN
    Set-Culture -CultureInfo zh-CN
    Set-WinHomeLocation -GeoId 45

    $list = Get-WinUserLanguageList
    if ($list.LanguageTag -notcontains 'zh-CN') {
        $zhLanguage = New-Object Microsoft.InternationalSettings.Commands.WinUserLanguage('zh-CN')
        $list.Add($zhLanguage)
    }

    $zh = $list | Where-Object { $_.LanguageTag -eq 'zh-CN' } | Select-Object -First 1
    if ($zh) {
        $zh.InputMethodTips.Clear()
        $zh.InputMethodTips.Add('0804:{81D4E9C9-1D3B-41BC-9E6C-4B40BF79E35E}{FA550B04-5AD7-411F-A5AC-CA038EC515D7}')
    }

    $list | Set-WinUserLanguageList -Force

    Write-Host 'Language configuration completed.'
    'DONE' | Set-Content -LiteralPath $donePath -Encoding ASCII
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)"
    $_.Exception.ToString() | Set-Content -LiteralPath $errorPath -Encoding UTF8
    throw
}
finally {
    Stop-Transcript | Out-Null
}
