#!/usr/bin/env bash
# Coleta a configuração da máquina-modelo de um laboratório (Linux) para o painel.
# Gera <lab>.json com hardware, disco e programas instalados (com tamanho).
# Depois suba o arquivo para a pasta maquinas/ do repositório.
#
# Uso:  sudo bash coletar-config.sh lab4 [arquivo-saida.json]
# Requer: python3 (já vem no Ubuntu). dpkg-query, snap e flatpak são usados se existirem.
set -euo pipefail

LAB="${1:-}"
[[ "$LAB" =~ ^lab[0-9]+$ ]] || { echo "uso: $0 labN [saida.json]" >&2; exit 1; }
SAIDA="${2:-$PWD/$LAB.json}"

echo "Coletando configuração para $LAB ..."

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# Programas = o que tem atalho no menu (.desktop), não as milhares de bibliotecas do dpkg.
# Para cada .desktop de /usr/share/applications descobre o pacote dono e o tamanho dele.
if command -v dpkg-query >/dev/null; then
  for f in /usr/share/applications/*.desktop; do
    grep -qi '^NoDisplay=true' "$f" && continue
    pkg=$(dpkg -S "$f" 2>/dev/null | head -1 | cut -d: -f1) || true
    [[ -n "$pkg" ]] || continue
    nome=$(grep -m1 '^Name=' "$f" | cut -d= -f2-)
    printf '%s\t%s\n' "$pkg" "$nome"
  done | sort -u -t$'\t' -k1,1 > "$TMP/desktop.tsv"
  cut -f1 "$TMP/desktop.tsv" | xargs -r dpkg-query -W -f='${Package}\t${Version}\t${Installed-Size}\n' \
    > "$TMP/dpkg.tsv" 2>/dev/null || true
fi
command -v snap    >/dev/null && snap list 2>/dev/null | tail -n +2 > "$TMP/snap.txt" || true
command -v flatpak >/dev/null && flatpak list --app --columns=name,version,size 2>/dev/null > "$TMP/flatpak.txt" || true

PERFIS_KB=$(du -sk /home 2>/dev/null | cut -f1 || echo 0)

python3 - "$LAB" "$SAIDA" "$TMP" "$PERFIS_KB" <<'PY'
import json, os, platform, re, shutil, subprocess, sys, datetime as dt
lab, saida, tmp, perfis_kb = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4] or 0)
GB = 1024 ** 3

def ler(p):
    try:
        return open(p, encoding="utf-8", errors="replace").read()
    except OSError:
        return ""

def sh(*cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True).stdout.strip()
    except OSError:
        return ""

osr = dict(re.findall(r'^(\w+)="?([^"\n]*)"?', ler("/etc/os-release"), re.M))
cpuinfo = ler("/proc/cpuinfo")
cpu = (re.search(r"model name\s*:\s*(.+)", cpuinfo) or [None, ""])[1]
threads = len(re.findall(r"^processor", cpuinfo, re.M))
nucleos = len(set(re.findall(r"^core id\s*:\s*(\d+)", cpuinfo, re.M))) or threads
mem_kb = int((re.search(r"MemTotal:\s*(\d+)", ler("/proc/meminfo")) or [0, 0])[1])
dmi = lambda k: ler(f"/sys/class/dmi/id/{k}").strip()

total, usado, livre = shutil.disk_usage("/")
# disco físico da raiz
fisico = None
fonte = sh("findmnt", "-no", "SOURCE", "/")
pk = sh("lsblk", "-no", "PKNAME", fonte) if fonte else ""
if pk:
    info = sh("lsblk", "-dbno", "MODEL,ROTA,TRAN,SIZE", f"/dev/{pk.splitlines()[0]}").split()
    if len(info) >= 3:
        tam, tran, rota = info[-1], info[-2], info[-3]
        fisico = {"modelo": " ".join(info[:-3]), "tipo": "HDD" if rota == "1" else "SSD",
                  "barramento": tran.upper(), "total_gb": round(int(tam) / GB, 1)}

programas = []
nomes = dict(l.split("\t", 1) for l in ler(f"{tmp}/desktop.tsv").splitlines() if "\t" in l)
for l in ler(f"{tmp}/dpkg.tsv").splitlines():
    pkg, ver, kb = (l.split("\t") + ["", "", ""])[:3]
    programas.append({"nome": nomes.get(pkg, pkg), "pacote": pkg, "versao": ver, "fabricante": "apt",
                      "tamanho_mb": round(int(kb or 0) / 1024) or None})
for l in ler(f"{tmp}/snap.txt").splitlines():
    c = l.split()
    if len(c) >= 2 and not re.match(r"^(core\d*|snapd|bare|gtk-common-themes|gnome-|kde-frameworks|mesa-)", c[0]):
        d = f"/var/lib/snapd/snaps"
        tam = sum(os.path.getsize(os.path.join(d, f)) for f in os.listdir(d)
                  if f.startswith(c[0] + "_")) if os.path.isdir(d) else 0
        programas.append({"nome": c[0], "pacote": c[0], "versao": c[1], "fabricante": "snap",
                          "tamanho_mb": round(tam / 1024 ** 2) or None})
for l in ler(f"{tmp}/flatpak.txt").splitlines():
    c = l.split("\t")
    if c and c[0]:
        m = re.match(r"([\d.,]+)\s*(\w+)", c[2] if len(c) > 2 else "")
        mb = None
        if m:
            v = float(m[1].replace(",", "."))
            mb = round(v * {"GB": 1024, "MB": 1, "kB": 1 / 1024}.get(m[2], 1))
        programas.append({"nome": c[0], "versao": c[1] if len(c) > 1 else "", "fabricante": "flatpak",
                          "tamanho_mb": mb})
programas.sort(key=lambda p: p["nome"].lower())

dados = {
    "lab": lab,
    "coletado_em": dt.datetime.now().strftime("%Y-%m-%d %H:%M"),
    "hostname": platform.node(),
    "so": {"tipo": "linux", "descricao": osr.get("PRETTY_NAME", "Linux"),
           "versao": osr.get("VERSION_ID", ""), "build": platform.release()},
    "hardware": {"fabricante": dmi("sys_vendor"), "modelo": dmi("product_name"),
                 "serie": dmi("product_serial"), "cpu": re.sub(r"\s+", " ", cpu).strip(),
                 "nucleos": nucleos, "threads": threads, "ram_gb": round(mem_kb / 1024 ** 2)},
    "disco": {"total_gb": round(total / GB, 1), "usado_gb": round(usado / GB, 1),
              "livre_gb": round(livre / GB, 1), "perfis_gb": round(perfis_kb / 1024 ** 2, 1),
              "fisico": fisico},
    "programas": programas,
}
with open(saida, "w", encoding="utf-8") as f:
    json.dump(dados, f, ensure_ascii=False, indent=2)
h, d = dados["hardware"], dados["disco"]
print(f"\n  {h['modelo']}  |  {h['cpu']}  |  {h['ram_gb']} GB RAM")
print(f"  /: {d['total_gb']} GB  usado {d['usado_gb']} GB  livre {d['livre_gb']} GB  |  {len(programas)} programas\n")
print(f"Arquivo gerado: {saida}")
print("Suba para a pasta maquinas/ do repositório (GitHub: Add file -> Upload files).")
PY
