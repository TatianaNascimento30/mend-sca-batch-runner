param(
  [Parameter(Mandatory=$false)]
  [string]$OutFile = ".\repo_list.csv",

  # Opcional: se você quiser forçar outro projeto sem depender do "az devops configure --defaults"
  [Parameter(Mandatory=$false)]
  [string]$Project = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Info($msg) { Write-Host $msg }
function Write-Warn($msg) { Write-Host $msg -ForegroundColor Yellow }
function Write-Err ($msg) { Write-Host $msg -ForegroundColor Red }

function Test-Cmd([string]$cmd) {
  $null -ne (Get-Command $cmd -ErrorAction SilentlyContinue)
}

function Ensure-AzDevopsReady {
  if (-not (Test-Cmd "az")) {
    throw "Azure CLI (az) não encontrado. Instale o Azure CLI antes de continuar."
  }

  # Confere extensão
  $ext = az extension show --name azure-devops 2>$null
  if (-not $ext) {
    throw "Extensão 'azure-devops' não encontrada. Rode: az extension add --name azure-devops"
  }

  # Confere login
  # Se não estiver logado, alguns comandos falham. Aqui fazemos um comando leve.
  try {
    az devops project list --top 1 --output none | Out-Null
  } catch {
    throw "Você não está autenticada no Azure DevOps via Azure CLI. Rode: az devops login"
  }
}

function Get-RepoUrlPortable([string]$url) {
  if (-not $url) { return $url }

  # Ex.: https://labnova8@dev.azure.com/labnova8/nova8/_git/pygoat
  # vira: https://dev.azure.com/labnova8/nova8/_git/pygoat
  return ($url -replace "^https://[^@]+@dev\.azure\.com/", "https://dev.azure.com/")
}

function Get-DefaultBranchName([string]$defaultBranchRef) {
  # defaultBranch vem como "refs/heads/main" (ou vazio)
  if (-not $defaultBranchRef) { return "" }
  return ($defaultBranchRef -replace "^refs/heads/", "")
}

# --------------- MAIN ---------------
Ensure-AzDevopsReady

Write-Info "Buscando repositórios via Azure CLI..."

# Se o usuário passou -Project, vamos usar isso no comando.
# Se não passou, depende do az devops configure --defaults project=...
$reposJson = $null
try {
  if ($Project -and $Project.Trim().Length -gt 0) {
    $reposJson = az repos list --project $Project --output json 2>$null
  } else {
    $reposJson = az repos list --output json 2>$null
  }
} catch {
  throw "Falha ao listar repositórios. Confirme se você setou defaults: az devops configure --defaults organization=... project=..."
}

if (-not $reposJson) {
  throw "Não consegui obter a lista de repositórios (resposta vazia)."
}

$repos = $reposJson | ConvertFrom-Json
if (-not $repos -or $repos.Count -eq 0) {
  throw "Nenhum repositório encontrado. Verifique organization/project no Azure DevOps."
}

# Monta linhas do CSV
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("repo_url,branch,project_name")

foreach ($r in $repos) {
  # Campos típicos do az repos list:
  # - name
  # - remoteUrl
  # - defaultBranch (refs/heads/xxx) (pode vir vazio)
  $name = "$($r.name)".Trim()
  $remoteUrl = Get-RepoUrlPortable "$($r.remoteUrl)"
  $branch = Get-DefaultBranchName "$($r.defaultBranch)"

  # Se vier "null", deixa vazio
  if ($branch -eq "null") { $branch = "" }
  if ($remoteUrl -eq "null") { $remoteUrl = "" }

  # Algumas URLs podem conter espaços já escapados; isso é OK.
  # O clone via git funciona com URL com %20.
  $lines.Add("$remoteUrl,$branch,$name")
}

# Salva CSV
$lines | Out-File -FilePath $OutFile -Encoding utf8 -Force

Write-Info "OK — repo_list.csv gerado com $($repos.Count) repositórios:"
Write-Info "Arquivo: $OutFile"
