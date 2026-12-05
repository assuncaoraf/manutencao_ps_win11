# Manutencao Avancada Profissional (Windows 11)

Script manual em PowerShell para manutencao preventiva, limpeza de arquivos temporarios, verificacao de integridade do sistema, otimizacao de unidade e consulta de saude fisica de discos no Windows 11.

## Preparacao e Como Usar

1. Crie a pasta `C:\Manutencao` na unidade do sistema.
2. Copie o arquivo `src\manutencao_avancada.ps1` deste repositorio (ou salve-o diretamente) dentro de `C:\Manutencao\manutencao_avancada.ps1`.
3. Abra o **PowerShell** em sessao de usuario comum, acesse a pasta `C:\Manutencao` e execute o script manualmente:

    cd C:\Manutencao
    .\manutencao_avancada.ps1

4. Para forcar a execucao das etapas mensais antes de completar 30 dias:

    .\manutencao_avancada.ps1 -ForceMonthly

## Estrutura Gerada na Primeira Execucao

Ao ser executado pela primeira vez em um computador, o script cria automaticamente dentro de `C:\Manutencao\`:

- `Logs\`: logs detalhados de cada execucao (`manutencao_dd-MM-yyyy_HH-mm-ss.log`).
- `last_winget_run.txt`: controle mensal (30 dias) de atualizacoes via Winget.
- `last_cleanmgr_run.txt`: controle mensal (30 dias) da limpeza de caches, logs e dumps.
- `last_dism_run.txt`: controle mensal (30 dias) da limpeza de componentes do Windows (WinSxS).
- `last_sfc_run.txt`: controle mensal (30 dias) da verificacao de integridade de arquivos do sistema (`sfc /scannow`).
