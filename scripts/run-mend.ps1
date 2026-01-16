param(
  [Parameter(Mandatory=$false)]
  [string]$RepoListCsv = ".\repo_list.csv",

  [Parameter(Mandatory=$false)]
  [string]$WorkspaceRoot = "C:\Scans\MendWorkspace",

  [Parameter(Mandatory=$false)]
  [string]$LogsRoot = "C:\Scans\MendLogs",

  [Parameter(Mandatory=$false)]
  [string]$MendExe = (Join-Path $env:USERPROFILE ".mend\bin\mend\mend.exe"),

  # Scope no formato: "APP//PROJECT"
  # Ex: "LAB-MEND//repo1"
  [Parameter(Mandatory=$false)]
  [string]$ScopePrefix = "LAB-MEND",

  [Parameter(Mandatory=$false)]
  [ValidateSet("info","debug")]
  [string]$LogLevel = "info"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Info($msg) { Write-Host $msg }
function Write-Warn($msg) { Write-Host $msg -ForegroundColor Yellow }
function Write-Err ($msg) { Write-Host $msg -ForegroundColor Red }

function Ensure-Dir([string]$Path) {
  if (-not (Test-Path $Path)) {
    New-Item -ItemType Directory -Force -Path $Path | Out-Null
  }
}

function Test-Cmd([string]$cmd) {
  $null -ne (Get-Command $cmd -ErrorAction SilentlyContinue)
}

function Escape-Arg([string]$s) {
  if ($null -eq $s) { return "" }
  # Se tiver espaço/aspas, envolve em aspas e escapa aspas internas
  if ($s -match '[\s"]') {
    return '"' + ($s -replace '"','\"') + '"'
  }
  return $s
}

# Executa comando nativo (git/mend/etc), captura saída, e só falha se exit code != 0
function Invoke-Native {
  param(
    [Parameter(Mandatory=$true)][string]$FilePath,
    [Parameter(Mandatory=$false)][string[]]$Args = @(),
    [Parameter(Mandatory=$false)][string]$WorkingDirectory = (Get-Location).Path,
    [Parameter(Mandatory=$false)][string]$LogFile = $null,
    [Parameter(Mandatory=$false)][switch]$AllowNonZero
  )

  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $FilePath
  $psi.WorkingDirectory = $WorkingDirectory
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError  = $true
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true

  # PowerShell 5.1: NÃO usar ArgumentList (não existe). Usar Arguments (string).
  $psi.Arguments = ($Args | ForEach-Object { Escape-Arg $_ }) -join " "

  $p = New-Object System.Diagnostics.Process
  $p.StartInfo = $psi

  [void]$p.Start()
  $stdout = $p.StandardOutput.ReadToEnd()
  $stderr = $p.StandardError.ReadToEnd()
  $p.WaitForExit()

  $code = $p.ExitCode

  if ($LogFile) {
    Add-Content -Path $LogFile -Encoding UTF8 -Value ("`n> {0} {1}" -f $FilePath, ($psi.Arguments))
    if ($stdout) { Add-Content -Path $LogFile -Encoding UTF8 -Value $stdout.TrimEnd() }
    if ($stderr) { Add-Content -Path $LogFile -Encoding UTF8 -Value $stderr.TrimEnd() }
    Add-Content -Path $LogFile -Encoding UTF8 -Value ("[exitcode={0}]" -f $code)
  }

  if (-not $AllowNonZero -and $code -ne 0) {
    $msg = (($stderr.Trim() + " " + $stdout.Trim()).Trim())
    if (-not $msg) { $msg = "Command failed with exit code ${code}: $FilePath $($psi.Arguments)" }
    throw $msg
  }

  return [pscustomobject]@{
    ExitCode = $code
    StdOut   = $stdout
    StdErr   = $stderr
  }
}

function Get-RepoFolderName([string]$repoUrl, [string]$projectName) {
  if ($projectName -and $projectName.Trim().Length -gt 0) { return $projectName.Trim() }
  $last = ($repoUrl.TrimEnd('/') -split '/')[-1]
  return $last
}

function Is-GitRepo([string]$path) {
  return (Test-Path (Join-Path $path ".git"))
}

function Quarantine-Folder([string]$path) {
  if (-not (Test-Path $path)) { return $null }
  $ts = Get-Date -Format "yyyyMMdd_HHmmss"
  $new = "${path}__OLD__${ts}"
  try {
    Rename-Item -Path $path -NewName (Split-Path $new -Leaf) -ErrorAction Stop
    return $new
  } catch {
    for ($i=1; $i -le 3; $i++) {
      try {
        Remove-Item -Recurse -Force $path -ErrorAction Stop
        return $null
      } catch {
        Start-Sleep -Seconds 2
      }
    }
    throw "Não consegui renomear/remover a pasta antiga: $path. Feche Explorer/VSCode/IntelliJ que possam estar usando arquivos dentro dela e tente novamente."
  }
}

function Ensure-RepoPresent([string]$repoUrl, [string]$clonePath, [string]$repoLog) {
  if (Test-Path $clonePath) {
    if (-not (Is-GitRepo $clonePath)) {
      Write-Warn "Pasta existe mas não é repo git. Movendo para quarentena e clonando de novo: $clonePath"
      Quarantine-Folder -path $clonePath | Out-Null
    }
  }

  if (-not (Test-Path $clonePath)) {
    Write-Info "Cloning into '$clonePath'..."
    Invoke-Native -FilePath "git" -Args @("clone",$repoUrl,$clonePath) -WorkingDirectory (Get-Location).Path -LogFile $repoLog | Out-Null
  }
}

function Get-DefaultBranchFromRemote([string]$repoPath, [string]$repoLog) {
  $r = Invoke-Native -FilePath "git" -Args @("symbolic-ref","refs/remotes/origin/HEAD") -WorkingDirectory $repoPath -LogFile $repoLog -AllowNonZero
  if ($r.ExitCode -eq 0 -and $r.StdOut) {
    return ($r.StdOut.Trim() -replace '^refs/remotes/origin/', '')
  }

  $rs = Invoke-Native -FilePath "git" -Args @("remote","show","origin") -WorkingDirectory $repoPath -LogFile $repoLog -AllowNonZero
  if ($rs.ExitCode -eq 0 -and $rs.StdOut) {
    foreach ($line in ($rs.StdOut -split "`r?`n")) {
      if ($line -match 'HEAD branch:\s*(.+)$') { return $Matches[1].Trim() }
    }
  }

  $br = Invoke-Native -FilePath "git" -Args @("branch","-r") -WorkingDirectory $repoPath -LogFile $repoLog -AllowNonZero
  if ($br.ExitCode -eq 0 -and $br.StdOut) {
    $b = ($br.StdOut -split "`r?`n") | ForEach-Object { $_.Trim() }
    if ($b -contains "origin/main")   { return "main" }
    if ($b -contains "origin/master") { return "master" }
  }

  return $null
}

function Repo-Has-Commits([string]$repoPath, [string]$repoLog) {
  $r = Invoke-Native -FilePath "git" -Args @("rev-parse","--verify","HEAD") -WorkingDirectory $repoPath -LogFile $repoLog -AllowNonZero
  return ($r.ExitCode -eq 0)
}

function Checkout-Branch([string]$repoPath, [string]$branchFromCsv, [string]$repoLog) {
  Invoke-Native -FilePath "git" -Args @("fetch","--all","--prune") -WorkingDirectory $repoPath -LogFile $repoLog | Out-Null

  $b = $null
  if ($branchFromCsv -and $branchFromCsv.Trim().Length -gt 0) {
    $b = $branchFromCsv.Trim()
  } else {
    $b = Get-DefaultBranchFromRemote -repoPath $repoPath -repoLog $repoLog
  }

  if (-not $b) { return $null }

  # checkout: se já estiver na branch, git retorna 0 e mensagem "Already on ..."
  $co = Invoke-Native -FilePath "git" -Args @("checkout",$b) -WorkingDirectory $repoPath -LogFile $repoLog -AllowNonZero
  if ($co.ExitCode -ne 0) {
    Invoke-Native -FilePath "git" -Args @("checkout","-B",$b,"origin/$b") -WorkingDirectory $repoPath -LogFile $repoLog | Out-Null
  }

  return $b
}

function Reset-And-Clean([string]$repoPath, [string]$branch, [string]$repoLog) {
  if (-not $branch) { return }
  Invoke-Native -FilePath "git" -Args @("reset","--hard","origin/$branch") -WorkingDirectory $repoPath -LogFile $repoLog -AllowNonZero | Out-Null
  Invoke-Native -FilePath "git" -Args @("clean","-fdx") -WorkingDirectory $repoPath -LogFile $repoLog -AllowNonZero | Out-Null
}

# ---------- validações ----------
if (-not (Test-Path $RepoListCsv)) { throw "Arquivo não encontrado: $RepoListCsv" }
if (-not (Test-Path $MendExe))     { throw "Mend CLI não encontrado em: $MendExe" }
if (-not (Test-Cmd "git"))         { throw "git não encontrado. Instale o Git antes de rodar." }

Ensure-Dir $WorkspaceRoot
Ensure-Dir $LogsRoot

$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$summaryPath = Join-Path $LogsRoot "summary_$timestamp.csv"

"repo_url,project_name,requested_branch,used_branch,clone_path,scan_status,notes,repo_log" | Set-Content -Path $summaryPath -Encoding UTF8

$rows = Import-Csv -Path $RepoListCsv

foreach ($r in $rows) {
  $repoUrl = ("$($r.repo_url)".Trim())
  $branch  = ("$($r.branch)".Trim())
  $proj    = ("$($r.project_name)".Trim())

  if (-not $repoUrl) { continue }

  $repoName = Get-RepoFolderName -repoUrl $repoUrl -projectName $proj
  $clonePath = Join-Path $WorkspaceRoot $repoName

  $repoLog = Join-Path $LogsRoot ("repo_{0}_{1}.log" -f ($repoName -replace '[\\/:*?"<>|]','_'), $timestamp)

  Write-Info ""
  Write-Info "=== Repo: $repoName | RequestedBranch: $branch ==="

  $notes = ""
  $scanStatus = "OK"
  $usedBranch = ""

  try {
    Ensure-RepoPresent -repoUrl $repoUrl -clonePath $clonePath -repoLog $repoLog

    if (-not (Is-GitRepo $clonePath)) {
      throw "Após clone, não encontrei .git em $clonePath (clone incompleto?)."
    }

    if (-not (Repo-Has-Commits -repoPath $clonePath -repoLog $repoLog)) {
      $scanStatus = "SKIP"
      $notes = "Repo vazio (sem commits / HEAD inexistente)."
      Write-Warn "SKIP -> $notes"
      "$repoUrl,$repoName,$branch,,$clonePath,$scanStatus,$notes,$repoLog" | Add-Content -Path $summaryPath -Encoding UTF8
      continue
    }

    $usedBranch = Checkout-Branch -repoPath $clonePath -branchFromCsv $branch -repoLog $repoLog
    if (-not $usedBranch) {
      $scanStatus = "SKIP"
      $notes = "Não consegui identificar default branch (origin/HEAD inexistente)."
      Write-Warn "SKIP -> $notes"
      "$repoUrl,$repoName,$branch,,$clonePath,$scanStatus,$notes,$repoLog" | Add-Content -Path $summaryPath -Encoding UTF8
      continue
    }

    Write-Info "Using branch: $usedBranch"
    Reset-And-Clean -repoPath $clonePath -branch $usedBranch -repoLog $repoLog

    $scope = "$ScopePrefix//$repoName"

    $args = @(
      "dependencies",
      "--dir", ".",
      "--update",
      "--scope", $scope
    )
    if ($LogLevel -eq "debug") {
      $args += @("--log-level","debug")
    }

    Invoke-Native -FilePath $MendExe -Args $args -WorkingDirectory $clonePath -LogFile $repoLog | Out-Null

    Write-Info "OK -> Published to Mend UI (scope: $scope)"
  }
  catch {
    $scanStatus = "FAIL"
    $notes = ($_.Exception.Message -replace "`r`n"," " -replace ",",";").Trim()
    Write-Err "FAIL -> $notes"
  }

  "$repoUrl,$repoName,$branch,$usedBranch,$clonePath,$scanStatus,$notes,$repoLog" | Add-Content -Path $summaryPath -Encoding UTF8
}

Write-Info ""
Write-Info "Done. Summary: $summaryPath"
