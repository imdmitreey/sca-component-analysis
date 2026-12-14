# CI always analyses the current pom.xml. Teaching variants are not substitutes.
$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$Output = Join-Path $Root 'ci-results'
$ExitCode = 3
$Summary = $null
$OutputCreated = $false
try {
    if (Test-Path $Output) { throw 'ci-results уже существует. Нужна чистая рабочая копия для нового CI-запуска.' }
    New-Item -ItemType Directory $Output | Out-Null
    $OutputCreated = $true
    & git -C $Root rev-parse --verify HEAD | Set-Content (Join-Path $Output 'commit.txt')
    if ($LASTEXITCODE -ne 0) { throw 'CI должен выполняться из Git-репозитория.' }
    $Changes = @(& git -C $Root status --porcelain --untracked-files=no)
    $GitCode = $LASTEXITCODE
    ($Changes -join "`n") | Set-Content (Join-Path $Output 'working-tree.txt')
    if ($GitCode -ne 0 -or $Changes.Count -gt 0) { throw 'Отслеживаемые файлы изменены после checkout.' }
    $Runs = Join-Path $Root 'student-results/06'
    $Before = @(if (Test-Path $Runs) { Get-ChildItem $Runs -Directory | Select-Object -ExpandProperty Name })
    $Pwsh = Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
    & $Pwsh -NoProfile -File (Join-Path $Root 'course/scripts/Invoke-ScaPipeline.ps1') -Pom pom.xml -Threshold critical -Package
    $PipelineCode = $LASTEXITCODE
    $New = @(Get-ChildItem $Runs -Directory -ErrorAction SilentlyContinue | Where-Object Name -NotIn $Before)
    if ($New.Count -ne 1) { throw 'Не удалось однозначно определить новый запуск.' }
    Copy-Item (Join-Path $New[0].FullName '*') $Output -Recurse
    $Summary = Get-Content (Join-Path $Output 'summary.json') -Raw | ConvertFrom-Json
    $Expected = @{ passed=0; blocked=2; incomplete=3 }
    if (-not $Expected.ContainsKey([string]$Summary.status) -or $Expected[[string]$Summary.status] -ne $PipelineCode) {
        throw 'Код процесса не согласован с итогом анализа.'
    }
    if ($Summary.status -eq 'passed') {
        foreach ($Required in @('application.jar','bom.cdx.json','grype.json','hashes.csv','input-pom.xml')) {
            if (-not (Test-Path (Join-Path $Output $Required))) { throw "Нет обязательного результата: $Required" }
        }
        $Tests = @(Get-ChildItem (Join-Path $Output 'tests') -Filter 'TEST-*.xml')
        $Total = 0
        foreach ($File in $Tests) {
            [xml]$Xml = Get-Content $File.FullName -Raw
            $Suite = $Xml.testsuite
            $Total += [int]$Suite.tests
            if ([int]$Suite.failures -gt 0 -or [int]$Suite.errors -gt 0 -or [int]$Suite.skipped -gt 0) { throw 'Тесты содержат ошибки или пропуски.' }
        }
        if ($Total -lt 2) { throw 'Не подтверждены обязательные тесты приложения.' }
    }
    $ExitCode = $PipelineCode
} catch {
    Write-Error -ErrorAction Continue $_
    if ($OutputCreated) { $_.Exception.Message | Set-Content (Join-Path $Output 'ci-error.txt') }
} finally {
    if ($OutputCreated) {
        [ordered]@{
            status = $(if ($ExitCode -eq 0) { 'passed' } elseif ($ExitCode -eq 2) { 'blocked' } else { 'incomplete' })
            exitCode = $ExitCode
            runId = $env:GITHUB_RUN_ID
            attempt = $env:GITHUB_RUN_ATTEMPT
            event = $env:GITHUB_EVENT_NAME
            sha = $env:GITHUB_SHA
            completedUtc = [DateTime]::UtcNow.ToString('o')
            policy = 'critical; no automatic exceptions'
        } | ConvertTo-Json | Set-Content (Join-Path $Output 'ci-summary.json')
    }
    if ($env:GITHUB_STEP_SUMMARY) {
        "## SCA Quality Gate`n`nExit code: $ExitCode (0 = passed, 2 = blocked, 3 = incomplete).`n`nSee the sca-evidence artifact. A passed threshold does not mean zero vulnerabilities." | Add-Content $env:GITHUB_STEP_SUMMARY
    }
}
exit $ExitCode
