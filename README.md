Mend SCA – Batch Runner (Azure DevOps)

Este projeto automatiza a execução de scans SCA (Software Composition Analysis) da Mend em múltiplos repositórios hospedados no Azure DevOps, utilizando o Mend CLI localmente.

O objetivo é permitir que equipes executem scans em massa (dezenas ou centenas de repositórios) sem depender de pipelines CI/CD, com envio automático dos resultados para a Mend UI.

🎯 O que este projeto faz

✔ Lista automaticamente os repositórios do Azure DevOps
✔ Detecta automaticamente a branch padrão real de cada repositório
✔ Clona os repositórios localmente de forma segura
✔ Executa scan SCA via Mend CLI
✔ Envia os resultados para a Mend UI
✔ Organiza os resultados por Application / Project
✔ Gera logs e relatório CSV de execução

# Fluxo de funcionamento

Azure DevOps Repos
        ↓
generate-repo-list-azure.ps1
        ↓
repo_list.csv
        ↓
run-mend.ps1
        ↓
Mend Application
        ↓
Projects + Reports

## Pré-requisitos

Antes de começar, certifique-se de ter:

# Git

git --version

# Azure CLI

az --version

Instalação:
https://learn.microsoft.com/cli/azure/install-azure-cli-windows

# Azure DevOps CLI Extension

az extension add --name azure-devops

# Mend CLI instalado e autenticado

mend version
mend auth login

# Autenticação no Azure DevOps

O acesso aos repositórios é feito via Azure CLI, utilizando Personal Access Token

az devops login

O token não aparece no terminal e não é salvo em arquivos.

Permissões mínimas recomendadas para o PAT

Code: Read

Project & Team: Read

# Estrutura do projeto

mend-sca-batch-runner/
│
├── scripts/
│   ├── generate-repo-list-azure.ps1   # Gera a lista de repositórios
│   └── run-mend.ps1                   # Clona repos e executa scans Mend
│
├── repo_list.csv                      # Lista de repositórios (gerada)
├── repo_list.example.csv              # Exemplo de CSV
├── README.md
└── .gitignore

## Como usar

# 1️ Gerar a lista de repositórios do Azure DevOps:

.\scripts\generate-repo-list-azure.ps1 `
  -OutFile ".\repo_list.csv"


# Opcionalmente, você pode forçar um projeto específico:

.\scripts\generate-repo-list-azure.ps1 `
  -Project "NOME_DO_PROJETO" `
  -OutFile ".\repo_list.csv"

# Formato do arquivo repo_list.csv

repo_url,branch,project_name
https://dev.azure.com/org/projeto/_git/repo1,,repo1
https://dev.azure.com/org/projeto/_git/repo2,,repo2

 branch vazia é o padrão recomendado
 O script run-mend.ps1 detecta automaticamente a branch correta
 Repositórios vazios são pulados automaticamente

 # 2️ Executar scans SCA em massa

 .\scripts\run-mend.ps1 `
  -RepoListCsv ".\repo_list.csv" `
  -WorkspaceRoot "C:\Scans\MendWorkspace" `
  -LogsRoot "C:\Scans\MendLogs" `
  -ScopePrefix "NOME-DA-APPLICATION"

# Comportamentos esperados

| Situação             | Resultado                 |
| -------------------- | ------------------------- |
| Repo com código      | Scan executado            |
| Repo sem commits     | SKIP                      |
| Branch não informada | Detectada automaticamente |
| Repo já clonado      | Reutilizado e limpo       |
| Erro de scan         | Registrado no CSV         |








