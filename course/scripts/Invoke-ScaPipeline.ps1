param(
    [ValidateSet('pom.xml','pom-replace.xml','pom-exclude.xml')]
    [string]$Pom = 'pom.xml',
    [ValidateSet('critical','high','medium','low','negligible')]
    [string]$Threshold = 'critical',
    [ValidateSet('None','MissingSbom','EmptyRuntime')]
    [string]$Fault = 'None',
    [switch]$Package
)
$ErrorActionPreference = 'Stop'
$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$RunId = (Get-Date -Format 'yyyyMMdd-HHmmssfff') + '-' + [guid]::NewGuid().ToString('N').Substring(0,6)
$RunDir = Join-Path $ProjectRoot "student-results/06/$RunId"
$ContainerRun = "/work/student-results/06/$RunId"
New-Item -ItemType Directory -Path $RunDir -Force | Out-Null
$MavenImage = 'maven@sha256:f58d59b6273e785ac0a4477f6e9b5ba1d7731c75b906c0f7b34076f1851318cc'
$SyftImage = 'anchore/syft@sha256:697ae864af1299cfa43c54b161cea3dd65c6d54de82e3dba66ea3dccb3acc313'
$GrypeImage = 'anchore/grype@sha256:6b06708b036f74b2cd70e94b706b4586af96d1932e6ac46255940b2e39dd44a9'
$Summary = [ordered]@{ pom=$Pom; threshold=$Threshold; fault=$Fault; status='running'; stage='prepare'; report=$null; matched=0; message=''; directory=$RunDir }
function Invoke-DockerStep {
    param([string]$Name, [string[]]$DockerArgs)
    $SavedPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & docker @DockerArgs 2>&1 | Tee-Object -FilePath (Join-Path $RunDir "$Name.log") | Out-Host
        $Code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $SavedPreference }
    if ($Code -ne 0) { throw "Этап $Name завершился с кодом $Code; см. $Name.log" }
}
$ExitCode = 3
try {
    Copy-Item (Join-Path $ProjectRoot $Pom) (Join-Path $RunDir 'input-pom.xml')
    $Summary.stage = 'tests'
    $BuildGoal = if ($Package) { 'package' } else { 'test' }
    Invoke-DockerStep -Name 'build' -DockerArgs @('run','--rm','-v',"${ProjectRoot}:/work",'-v','sca-course-maven:/root/.m2','-w','/work',$MavenImage,'mvn','-B','-ntp','-f',$Pom,'clean',$BuildGoal)
    Copy-Item (Join-Path $ProjectRoot 'target/surefire-reports') (Join-Path $RunDir 'tests') -Recurse
    if ($Package) {
        $ApplicationJars = @(Get-ChildItem (Join-Path $ProjectRoot 'target') -Filter '*.jar' -File)
        if ($ApplicationJars.Count -ne 1) { throw 'Ожидался один JAR приложения для передачи.' }
        Copy-Item $ApplicationJars[0].FullName (Join-Path $RunDir 'application.jar')
    }
    $Summary.stage = 'runtime'
    if ($Fault -eq 'EmptyRuntime') {
        New-Item -ItemType Directory (Join-Path $RunDir 'runtime') | Out-Null
    } else {
        Invoke-DockerStep -Name 'runtime' -DockerArgs @('run','--rm','-v',"${ProjectRoot}:/work",'-v','sca-course-maven:/root/.m2','-w','/work',$MavenImage,'mvn','-B','-ntp','-f',$Pom,'dependency:copy-dependencies','-DincludeScope=runtime',"-DoutputDirectory=$ContainerRun/runtime")
    }
    $Jars = @(Get-ChildItem (Join-Path $RunDir 'runtime') -Filter '*.jar')
    if ($Jars.Count -eq 0) { throw 'Runtime-набор пуст; создание допуска остановлено.' }
    $Jars | Get-FileHash -Algorithm SHA256 | Export-Csv (Join-Path $RunDir 'hashes.csv') -NoTypeInformation -Encoding utf8
    $Summary.stage = 'sbom'
    Invoke-DockerStep -Name 'sbom' -DockerArgs @('run','--rm','-v',"${ProjectRoot}:/work",$SyftImage,"dir:$ContainerRun/runtime",'-o',"cyclonedx-json=$ContainerRun/bom.cdx.json")
    $Sbom = Join-Path $RunDir 'bom.cdx.json'
    $ContainerSbom = "$ContainerRun/bom.cdx.json"
    if ($Fault -eq 'MissingSbom') { $Sbom = Join-Path $RunDir 'missing.cdx.json' }
    if (-not (Test-Path -LiteralPath $Sbom)) { throw 'SBOM отсутствует; сканирование не выполнялось.' }
    $Bom = Get-Content -Raw -LiteralPath $Sbom | ConvertFrom-Json
    if ($Bom.bomFormat -ne 'CycloneDX' -or @($Bom.components | Where-Object { $_.purl -like 'pkg:maven/*' }).Count -eq 0) {
        throw 'SBOM не содержит ожидаемых Maven-компонентов.'
    }
    $Summary.stage = 'scan'
    Invoke-DockerStep -Name 'scan' -DockerArgs @('run','--rm','-v',"${ProjectRoot}:/work",'-v','sca-course-grype:/cache','-e','GRYPE_DB_CACHE_DIR=/cache',$GrypeImage,"sbom:$ContainerSbom",'-o','json','--file',"$ContainerRun/grype.json")
    $ReportPath = Join-Path $RunDir 'grype.json'
    $Report = Get-Content -Raw -LiteralPath $ReportPath | ConvertFrom-Json
    if (-not ($Report.PSObject.Properties.Name -contains 'matches') -or $Report.matches -isnot [array] -or $Report.descriptor.name -ne 'grype') { throw 'Неожиданная структура отчёта Grype.' }
    $Summary.report = $ReportPath
    $Summary.stage = 'policy'
    $Ranks = @{ negligible=0; low=1; medium=2; high=3; critical=4 }
    $Blocking = @()
    foreach ($Finding in @($Report.matches)) {
        if (-not $Finding.artifact.name -or -not $Finding.artifact.version -or -not $Finding.vulnerability.id) { throw 'Находка не идентифицирует компонент или уязвимость.' }
        $Severity = [string]$Finding.vulnerability.severity
        $Key = $Severity.ToLowerInvariant()
        if (-not $Ranks.ContainsKey($Key)) { throw "Неизвестная тяжесть '$Severity'; требуется разбор перед допуском." }
        if ($Ranks[$Key] -ge $Ranks[$Threshold]) { $Blocking += $Finding }
    }
    $Summary.matched = $Blocking.Count
    if ($Blocking.Count -gt 0) {
        $Summary.status = 'blocked'
        $Summary.message = "Найдено $($Blocking.Count) записей не ниже порога $Threshold."
        $ExitCode = 2
    } else {
        $Summary.status = 'passed'
        $Summary.message = "Сборка прошла порог $Threshold; прочитайте остальные находки в отчёте."
        $ExitCode = 0
    }
} catch {
    $Summary.status = 'incomplete'
    $Summary.message = $_.Exception.Message
    $ExitCode = 3
} finally {
    $Summary | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 (Join-Path $RunDir 'summary.json')
    [pscustomobject]$Summary | Format-List | Out-Host
}
exit $ExitCode
