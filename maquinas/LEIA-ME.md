# Configuração medida dos laboratórios

Um arquivo por laboratório (`lab1.json`, `lab2.json`, ...), gerado na **máquina-modelo**:

- Windows (PowerShell como Administrador):
  `powershell -ExecutionPolicy Bypass -File coletar-config.ps1 -Lab lab1`
- Linux: `sudo bash coletar-config.sh lab4`

Os scripts estão em `ferramentas/`. Suba o JSON para esta pasta
(*Add file → Upload files*, substituindo o anterior) e rode *Actions → Atualizar painel → Run workflow*:
disco total e ocupação passam a vir da máquina real, e os programas do catálogo
encontrados nela aparecem como instalados.

Número de série e nome da máquina ficam no JSON (útil para inventário), mas **não**
aparecem no painel público. Se preferir que nem fiquem no repositório, apague
`hostname` e `serie` do arquivo antes de subir.
